import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'logger_service.dart';

/// Name-only friend balances that older versions kept only on this device.
///
/// Nothing writes here any more: new expenses and settlements with name-only
/// friends are stored online, and [LocalFriendDataUpload] moves any data left
/// here into the database. The readers stay so balances remain correct on a
/// device that has not finished that upload yet (offline, for example).
class CustomFriendBalanceService {
  static const String _balanceKeyPrefix = 'custom_friend_balance_';
  static const String _expensesKeyPrefix = 'custom_friend_expenses_';
  static const String _backupPrefix = 'uploaded_';

  /// Ids of name-only friends with data still stored on this device.
  static Future<Set<String>> friendIdsWithLocalData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return {
        for (final k in prefs.getKeys())
          if (k.startsWith(_expensesKeyPrefix))
            k.substring(_expensesKeyPrefix.length)
          else if (k.startsWith(_balanceKeyPrefix))
            k.substring(_balanceKeyPrefix.length),
      };
    } catch (_) {
      return {};
    }
  }

  /// Get pairwise balance for an unlinked custom friend
  static Future<Map<String, double>> getBalance(String customFriendId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_balanceKeyPrefix$customFriendId');
      if (raw == null || raw.isEmpty) {
        return {'youOwe': 0.0, 'youAreOwed': 0.0};
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return {
        'youOwe': (map['youOwe'] as num?)?.toDouble() ?? 0.0,
        'youAreOwed': (map['youAreOwed'] as num?)?.toDouble() ?? 0.0,
      };
    } catch (e) {
      LoggerService.warning('Failed to load custom friend balance: $e');
      return {'youOwe': 0.0, 'youAreOwed': 0.0};
    }
  }

  /// Used only to reverse a deleted local record.
  /// Positive deltaAmount means friend owes you more (or you owe them less).
  /// Negative deltaAmount means you owe friend more (or they owe you less).
  static Future<void> _adjustBalance({
    required String customFriendId,
    required double deltaAmount,
  }) async {
    try {
      final current = await getBalance(customFriendId);
      double youOwe = current['youOwe'] ?? 0.0;
      double youAreOwed = current['youAreOwed'] ?? 0.0;

      // Net balance from current user's perspective: net = youAreOwed - youOwe
      double net = youAreOwed - youOwe + deltaAmount;

      if (net >= 0) {
        youAreOwed = net;
        youOwe = 0.0;
      } else {
        youAreOwed = 0.0;
        youOwe = -net;
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_balanceKeyPrefix$customFriendId',
        jsonEncode({'youOwe': youOwe, 'youAreOwed': youAreOwed}),
      );
    } catch (e) {
      LoggerService.error('Failed to adjust custom friend balance', e);
    }
  }

  /// Get recorded expenses for an unlinked custom friend
  static Future<List<Map<String, dynamic>>> getExpenses(
      String customFriendId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_expensesKeyPrefix$customFriendId');
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (e) {
      return [];
    }
  }

  /// Removes a local custom-friend settlement by its [dateIso] and [amount],
  /// reversing its balance impact.
  static Future<bool> removeSettlement({
    required String customFriendId,
    required String dateIso,
    required double amount,
    required bool paidByYou,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_expensesKeyPrefix$customFriendId';
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return false;
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      bool removed = false;
      final remaining = <Map<String, dynamic>>[];
      for (final item in list) {
        if (!removed &&
            item['is_settlement'] == true &&
            item['date']?.toString() == dateIso &&
            ((item['total_amount'] as num?)?.toDouble() ?? 0.0) == amount) {
          removed = true;
          continue;
        }
        remaining.add(item);
      }

      if (removed) {
        await prefs.setString(key, jsonEncode(remaining));
        await _adjustBalance(
          customFriendId: customFriendId,
          deltaAmount: paidByYou ? -amount : amount,
        );
      }
      return removed;
    } catch (e) {
      LoggerService.warning('Failed to remove custom settlement: $e');
      return false;
    }
  }

  /// Removes deleted expense IDs from all local custom-friend histories and
  /// reverses their balance impact so name-only friend deletes stay accurate.
  static Future<void> removeExpensesByIds(Set<int> expenseIds) async {
    if (expenseIds.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs
          .getKeys()
          .where((k) => k.startsWith(_expensesKeyPrefix))
          .toList();
      for (final key in keys) {
        final raw = prefs.getString(key);
        if (raw == null || raw.isEmpty) continue;
        final customFriendId = key.substring(_expensesKeyPrefix.length);
        final list = (jsonDecode(raw) as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();

        double reverseDelta = 0.0;
        final remaining = <Map<String, dynamic>>[];
        bool changed = false;

        for (final item in list) {
          final eid = (item['expense_id'] as num?)?.toInt();
          if (eid != null && eid > 0 && expenseIds.contains(eid)) {
            changed = true;
            if (item['is_settlement'] != true) {
              final paidByYou = item['paid_by_you'] == true;
              final friendShare =
                  (item['friend_share'] as num?)?.toDouble() ?? 0.0;
              final yourShare =
                  (item['your_share'] as num?)?.toDouble() ?? 0.0;
              reverseDelta += paidByYou ? -friendShare : yourShare;
            }
          } else {
            remaining.add(item);
          }
        }

        if (changed) {
          await prefs.setString(key, jsonEncode(remaining));
          if (reverseDelta.abs() > 0.001) {
            await _adjustBalance(
              customFriendId: customFriendId,
              deltaAmount: reverseDelta,
            );
          }
        }
      }
    } catch (e) {
      LoggerService.warning(
          'Failed to remove expenses from custom friend cache: $e');
    }
  }

  /// Sets a friend's local data aside once it has been uploaded. It no longer
  /// counts towards balances, but a copy stays on the device in case anything
  /// in it could not be read or uploaded.
  static Future<void> archiveFriendData(String customFriendId) async {
    final prefs = await SharedPreferences.getInstance();
    for (final prefix in [_balanceKeyPrefix, _expensesKeyPrefix]) {
      final key = '$prefix$customFriendId';
      final raw = prefs.getString(key);
      if (raw == null) continue;
      if (await prefs.setString('$_backupPrefix$key', raw)) {
        await prefs.remove(key);
      }
    }
  }

  /// Permanently clears a friend's local data. Only for when the user removes
  /// the friend or resets the account.
  static Future<void> clearFriendData(String customFriendId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_balanceKeyPrefix$customFriendId');
      await prefs.remove('$_expensesKeyPrefix$customFriendId');
      await prefs.remove('$_backupPrefix$_balanceKeyPrefix$customFriendId');
      await prefs.remove('$_backupPrefix$_expensesKeyPrefix$customFriendId');
      LoggerService.info(
          'Cleared local data for custom friend $customFriendId');
    } catch (e) {
      LoggerService.warning('Failed to clear custom friend data: $e');
    }
  }
}
