import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../providers/currency_provider.dart';
import '../database/notifications.dart';
import 'balance_service.dart';
import 'custom_friend_identity.dart';
import 'data_cache.dart';
import 'expense_write_service.dart';
import 'logger_service.dart';
import 'money.dart';
import 'split_calculator.dart';

class QuickExpenseService {
  static final SupabaseClient _supabase = Supabase.instance.client;

  /// Get current user display name for notifications
  static String _getCurrentUserName() {
    final user = _supabase.auth.currentUser;
    final metaName = user?.userMetadata?['full_name'] as String? ??
        user?.userMetadata?['name'] as String?;
    if (metaName != null && metaName.trim().isNotEmpty) {
      return metaName.trim();
    }
    if (user?.email != null && user!.email!.isNotEmpty) {
      return user.email!.split('@').first;
    }
    return 'Your friend';
  }

  /// Creates a quick expense between current user and friend.
  ///
  /// [paidByYou]: true if you paid the full [amount], false if friend paid.
  /// [splitEqually]: when false (default), the non-payer owes 100% of [amount];
  /// when true, the expense is split 50/50 to the exact cent.
  static Future<bool> createQuickExpense({
    required dynamic friendId,
    required String friendName,
    required bool isCustom,
    required String? linkedUserId,
    required double amount,
    required String description,
    required bool paidByYou,
    required String currencyCode,
    required String currencySymbol,
    bool splitEqually = false,
    int categoryId = 7,
    int? eventId,
    int? groupId,
    DateTime? date,
  }) async {
    final user = _supabase.auth.currentUser;
    if (user == null) throw Exception("User not authenticated");

    final effectiveDate = date ?? DateTime.now();
    final effectiveDesc =
        description.trim().isNotEmpty ? description.trim() : 'Expense';

    // 1. Determine actual participant target ID
    final bool isUnlinkedCustom =
        isCustom && (linkedUserId == null || linkedUserId.isEmpty);
    final String friendIdStr = friendId.toString();
    final String targetUserId =
        (isCustom && linkedUserId != null && linkedUserId.isNotEmpty)
            ? linkedUserId
            : friendIdStr;

    final Map<String, dynamic> friendRef = isUnlinkedCustom
        ? await CustomFriendIdentity.participantRef(friendIdStr, friendName)
        : {'user_id': targetUserId};

    final totalCents = Money.toCents(amount);
    final double yourShare;
    final double friendShare;
    if (splitEqually) {
      final shares =
          SplitCalculator.equalShares(totalCents, const ['you', 'friend']);
      yourShare = Money.fromCents(shares['you'] ?? 0);
      friendShare = Money.fromCents(shares['friend'] ?? 0);
    } else {
      yourShare = paidByYou ? 0.0 : amount;
      friendShare = paidByYou ? amount : 0.0;
    }

    final expensePayload = {
      'description': effectiveDesc,
      'total_amount': Money.fromCents(totalCents),
      'currency': currencyCode,
      'date': effectiveDate.toUtc().toIso8601String(),
      'split_type': splitEqually ? 'equal' : 'exact',
      'category_id': categoryId,
      if (eventId != null) 'event_id': eventId,
      if (groupId != null) 'group_id': groupId,
    };

    // 2. Save the expense and both participant rows in one transaction.
    final int expenseId = await ExpenseWriteService.save(
      expense: expensePayload,
      participants: [
        {
          'user_id': user.id,
          'share_amount': yourShare,
          'paid_amount': paidByYou ? amount : 0.0,
        },
        {
          ...friendRef,
          'share_amount': friendShare,
          'paid_amount': paidByYou ? 0.0 : amount,
        },
      ],
      clientId: const Uuid().v4(),
    );

    // 3. Tell the friend (name-only friends have no account to notify).
    if (!isUnlinkedCustom) {
      try {
        final currentUserName = _getCurrentUserName();
        final formattedAmt =
            CurrencyProvider.formatAmountIn(amount, currencyCode);
        final formattedFriendShare =
            CurrencyProvider.formatAmountIn(friendShare, currencyCode);
        final notifContent = splitEqually
            ? (paidByYou
                ? '$currentUserName paid $formattedAmt for "$effectiveDesc" (split 50/50 — your share: $formattedFriendShare)'
                : '$currentUserName recorded $formattedAmt paid by you for "$effectiveDesc" (split 50/50)')
            : (paidByYou
                ? '$currentUserName paid $formattedAmt for "$effectiveDesc" (you owe $formattedAmt)'
                : '$currentUserName recorded that you paid $formattedAmt for "$effectiveDesc"');

        final notif = Notification(
          id: 0,
          userId: targetUserId,
          type: 'expense_added',
          content: notifContent,
          relatedEntityId: expenseId,
          relatedEntityType: 'expense',
          isRead: false,
          createdAt: DateTime.now(),
        );
        await NotificationService().createNotification(notif);
      } catch (e) {
        LoggerService.warning("Failed to create friend notification: $e");
      }
    }

    DataCache.instance.invalidate('expenses');
    DataCache.instance.invalidate('overall_balances');
    DataCache.instance.invalidate(BalanceService.cacheKey);
    DataCache.instance.invalidate('friends_and_requests');
    if (eventId != null) {
      DataCache.instance.invalidate('event_details_$eventId');
      if (groupId != null) {
        DataCache.instance.invalidate('group_events_$groupId');
      }
      DataCache.instance.invalidate('my_group_events');
    }
    LoggerService.info(
        'Quick expense $expenseId created with $friendName ($amount, splitEqually=$splitEqually, eventId=$eventId)');
    return true;
  }

  /// Creates a solo personal expense (no friends/groups, 100% paid and shared
  /// by the signed-in user).
  static Future<int> createPersonalExpense({
    required double amount,
    required String description,
    required String currencyCode,
    int categoryId = 7,
    int? eventId,
    int? groupId,
    DateTime? date,
    String? clientId,
  }) async {
    final user = _supabase.auth.currentUser;
    if (user == null) throw Exception("User not authenticated");

    final effectiveDate = date ?? DateTime.now();
    final effectiveDesc =
        description.trim().isNotEmpty ? description.trim() : 'Personal expense';
    final totalCents = Money.toCents(amount);
    final roundedAmount = Money.fromCents(totalCents);

    final expensePayload = {
      'description': effectiveDesc,
      'total_amount': roundedAmount,
      'currency': currencyCode,
      'date': effectiveDate.toUtc().toIso8601String(),
      'split_type': 'exact',
      'kind': 'expense',
      'category_id': categoryId,
      if (eventId != null) 'event_id': eventId,
      if (groupId != null) 'group_id': groupId,
    };

    final int expenseId = await ExpenseWriteService.save(
      expense: expensePayload,
      participants: [
        {
          'user_id': user.id,
          'share_amount': roundedAmount,
          'paid_amount': roundedAmount,
          'settled': true,
        },
      ],
      clientId: clientId ?? const Uuid().v4(),
    );

    DataCache.instance.invalidate('expenses');
    if (eventId != null) {
      DataCache.instance.invalidate('event_details_$eventId');
      if (groupId != null) {
        DataCache.instance.invalidate('group_events_$groupId');
      }
      DataCache.instance.invalidate('my_group_events');
    }
    LoggerService.info(
        'Personal quick expense $expenseId created ($roundedAmount $currencyCode, eventId=$eventId)');
    return expenseId;
  }
}
