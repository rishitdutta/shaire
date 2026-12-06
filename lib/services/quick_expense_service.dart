import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../providers/currency_provider.dart';
import 'expense_write_service.dart';
import '../database/notifications.dart';
import 'balance_service.dart';
import 'custom_friend_identity.dart';
import 'data_cache.dart';
import 'logger_service.dart';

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

  /// Creates a quick direct-owe expense between current user and friend.
  /// [paidByYou]:
  ///   - true: You paid full amount => Friend owes you [amount]
  ///   - false: Friend paid full amount => You owe friend [amount]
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
  }) async {
    final user = _supabase.auth.currentUser;
    if (user == null) throw Exception("User not authenticated");

    final now = DateTime.now();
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

    // Name-only friends use a placeholder profile when possible, otherwise
    // the custom_friend_id column; either way the rows are stored online.
    final Map<String, dynamic> friendRef = isUnlinkedCustom
        ? await CustomFriendIdentity.participantRef(friendIdStr, friendName)
        : {'user_id': targetUserId};

    final expensePayload = {
      'description': effectiveDesc,
      'total_amount': amount,
      'currency': currencyCode,
      'date': now.toIso8601String(),
      'split_type': 'exact',
      'category_id': 7, // Other
    };

    // 2. Save the expense and both participant rows in one transaction.
    final int expenseId = await ExpenseWriteService.save(
      expense: expensePayload,
      participants: [
        {
          'user_id': user.id,
          'share_amount': paidByYou ? 0.0 : amount,
          'paid_amount': paidByYou ? amount : 0.0,
        },
        {
          ...friendRef,
          'share_amount': paidByYou ? amount : 0.0,
          'paid_amount': paidByYou ? 0.0 : amount,
        },
      ],
      clientId: const Uuid().v4(),
    );

    // 3. Tell the friend (name-only friends have no account to notify).
    if (!isUnlinkedCustom) {
      try {
        final currentUserName = _getCurrentUserName();
        final formattedAmt = CurrencyProvider.formatAmountIn(amount, currencyCode);
        final notifContent = paidByYou
            ? '$currentUserName paid $formattedAmt for "$effectiveDesc" (you owe $formattedAmt)'
            : '$currentUserName recorded that you paid $formattedAmt for "$effectiveDesc"';

        final notif = Notification(
          id: 0,
          userId: targetUserId,
          type: 'expense_added',
          content: notifContent,
          relatedEntityId: expenseId,
          relatedEntityType: 'expense',
          isRead: false,
          createdAt: now,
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
    LoggerService.info(
        'Quick expense $expenseId created with $friendName ($amount)');
    return true;
  }
}
