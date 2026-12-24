import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../database/expense.dart';
import '../providers/currency_provider.dart';
import 'balance_service.dart';
import 'custom_friend_balance_service.dart';
import 'custom_friend_identity.dart';
import 'data_cache.dart';
import 'expense_write_service.dart';
import 'logger_service.dart';
import 'money.dart';

/// Moves name-only friend balances that older versions kept only on this
/// device into the database, then sets the local copy aside.
///
/// Each local record becomes a normal two-person expense (or settlement), so
/// it syncs, survives a reinstall and is counted by the same balance code as
/// everything else. Retrying is safe: records already online are skipped and
/// new rows carry a client id derived from the record, so a retry after a
/// lost response finds the row instead of adding a copy.
class LocalFriendDataUpload {
  LocalFriendDataUpload._();

  static bool _running = false;

  /// Uploads local data for every name-only friend of the signed-in user.
  /// Friends that belong to another account on this device are left alone.
  static Future<void> uploadAll() async {
    if (_running) return;
    final supabase = Supabase.instance.client;
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;
    _running = true;
    try {
      final ids = await CustomFriendBalanceService.friendIdsWithLocalData();
      if (ids.isEmpty) return;
      final mine = await supabase
          .from('custom_friends')
          .select('id, name')
          .eq('user_id', uid)
          .inFilter('id', ids.toList());
      var uploaded = 0;
      for (final row in mine) {
        final ok = await uploadFriend(row['id'].toString(),
            name: (row['name'] ?? 'Friend').toString());
        if (ok) uploaded++;
      }
      if (uploaded > 0) {
        LoggerService.info('Moved $uploaded name-only friends online.');
        DataCache.instance.invalidate();
        BalanceService.instance.reset();
      }
    } catch (e) {
      LoggerService.warning('Name-only friend upload postponed: $e');
    } finally {
      _running = false;
    }
  }

  /// Uploads one friend's local records. Returns true when nothing local is
  /// left (uploaded now, or there was nothing to upload).
  static Future<bool> uploadFriend(String friendId, {String? name}) async {
    final supabase = Supabase.instance.client;
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return false;

    final records = await CustomFriendBalanceService.getExpenses(friendId);
    final stored = await CustomFriendBalanceService.getBalance(friendId);
    final storedNet = (stored['youAreOwed'] ?? 0.0) - (stored['youOwe'] ?? 0.0);
    if (records.isEmpty && storedNet.abs() < CurrencyBalances.epsilon) {
      await CustomFriendBalanceService.archiveFriendData(friendId);
      return true;
    }

    try {
      final friendName = name ??
          ((await supabase
                      .from('custom_friends')
                      .select('name')
                      .eq('id', friendId)
                      .maybeSingle())?['name'] ??
                  'Friend')
              .toString();
      final friendRef =
          await CustomFriendIdentity.participantRef(friendId, friendName);
      final me = {'user_id': uid};

      // Expenses this friend already has online rows for.
      final onlineRows = await supabase
          .from('expense_participants')
          .select('expense_id')
          .or('user_id.eq.$friendId,custom_friend_id.eq.$friendId');
      final seen = {
        for (final r in onlineRows) (r['expense_id'] as num).toInt(),
      };

      // The expense rows older versions created as anchors for local records.
      final anchorIds = <int>{
        for (final r in records)
          if (((r['expense_id'] as num?)?.toInt() ?? 0) > 0 &&
              !seen.contains((r['expense_id'] as num).toInt()))
            (r['expense_id'] as num).toInt(),
      }.toList();
      final anchors = <int, Map<String, dynamic>>{};
      final anchorsWithRows = <int>{};
      if (anchorIds.isNotEmpty) {
        for (final a in await supabase
            .from('expenses')
            .select('*')
            .inFilter('id', anchorIds)) {
          anchors[(a['id'] as num).toInt()] = Map<String, dynamic>.from(a);
        }
        for (final p in await supabase
            .from('expense_participants')
            .select('expense_id')
            .inFilter('expense_id', anchorIds)) {
          anchorsWithRows.add((p['expense_id'] as num).toInt());
        }
      }

      final home = CurrencyProvider.homeCode;
      double onlineImpact = 0.0;
      for (var i = 0; i < records.length; i++) {
        final r = records[i];
        final eid = (r['expense_id'] as num?)?.toInt() ?? 0;
        final isSettlement = r['is_settlement'] == true;
        final paidByYou = r['paid_by_you'] == true;
        final totalCents = Money.toCents(_d(r['total_amount']));
        final friendShareCents = Money.toCents(_d(r['friend_share']));
        final impact = isSettlement
            ? (paidByYou ? 1 : -1) * Money.fromCents(totalCents)
            : (paidByYou
                ? Money.fromCents(friendShareCents)
                : -Money.fromCents(totalCents - friendShareCents));

        if (eid > 0 && seen.contains(eid)) {
          onlineImpact += impact;
          continue;
        }
        if (totalCents <= 0 ||
            (!isSettlement &&
                (friendShareCents < 0 || friendShareCents > totalCents))) {
          continue; // Unusable record: covered by the carried-over balance.
        }

        final friendShare = isSettlement
            ? (paidByYou ? totalCents : 0)
            : friendShareCents;
        final yourShare = totalCents - friendShare;
        final total = Money.fromCents(totalCents);
        final anchor = anchors[eid];
        final reuseAnchor = anchor != null &&
            anchor['created_by']?.toString() == uid &&
            !anchorsWithRows.contains(eid);

        await ExpenseWriteService.save(
          expense: {
            'description': (r['description'] ?? anchor?['description'] ??
                    'Expense')
                .toString(),
            'total_amount': total,
            'currency': (anchor?['currency']?.toString().isNotEmpty ?? false)
                ? anchor!['currency']
                : home,
            'date': (r['date'] ?? anchor?['date'] ??
                    DateTime.now().toIso8601String())
                .toString(),
            'group_id': reuseAnchor ? anchor['group_id'] : null,
            'category_id': (reuseAnchor ? anchor['category_id'] : null) ?? 7,
            'split_type': 'exact',
            'kind': isSettlement ? Expense.kindSettlement : Expense.kindExpense,
          },
          participants: [
            {
              ...me,
              'share_amount': Money.fromCents(yourShare),
              'paid_amount': paidByYou ? total : 0.0,
              'settled': isSettlement,
            },
            {
              ...friendRef,
              'share_amount': Money.fromCents(friendShare),
              'paid_amount': paidByYou ? 0.0 : total,
              'settled': isSettlement,
            },
          ],
          expenseId: reuseAnchor ? eid : null,
          clientId: reuseAnchor
              ? null
              : _clientId(friendId, 'record:$i:${r['date']}:$totalCents'),
        );
        onlineImpact += impact;
      }

      // Older versions trimmed history to 50 entries, so the stored balance
      // can hold more than the records explain. When nothing was online yet
      // the stored balance is what the app showed: carry the difference over.
      if (seen.isEmpty) {
        final residualCents = Money.toCents(storedNet - onlineImpact);
        if (residualCents.abs() >= 1) {
          final amount = Money.fromCents(residualCents.abs());
          final friendOwes = residualCents > 0;
          await ExpenseWriteService.save(
            expense: {
              'description': 'Earlier balance with $friendName',
              'total_amount': amount,
              'currency': home,
              'date': DateTime.now().toIso8601String(),
              'category_id': 7,
              'split_type': 'exact',
              'kind': Expense.kindExpense,
            },
            participants: [
              {
                ...me,
                'share_amount': friendOwes ? 0.0 : amount,
                'paid_amount': friendOwes ? amount : 0.0,
              },
              {
                ...friendRef,
                'share_amount': friendOwes ? amount : 0.0,
                'paid_amount': friendOwes ? 0.0 : amount,
              },
            ],
            clientId: _clientId(friendId, 'residual:$residualCents'),
          );
        }
      }

      await CustomFriendBalanceService.archiveFriendData(friendId);
      return true;
    } catch (e) {
      LoggerService.warning('Could not move local data for $friendId online: $e');
      return false;
    }
  }

  static String _clientId(String friendId, String key) =>
      const Uuid().v5(Namespace.url.value, 'shaire:local-friend:$friendId:$key');

  static double _d(dynamic v) =>
      v is num ? v.toDouble() : double.tryParse('$v') ?? 0.0;
}
