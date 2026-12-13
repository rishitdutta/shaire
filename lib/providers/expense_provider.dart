import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/expense.dart';
import '../database/notifications.dart' as app_notif;
import '../providers/currency_provider.dart';
import '../services/activity_log_service.dart';
import '../services/balance_service.dart';
import '../services/custom_friend_balance_service.dart';
import '../services/expense_write_service.dart';
import '../services/offline_queue_service.dart';
import '../services/data_cache.dart';
import '../services/logger_service.dart';
import '../services/realtime_service.dart';
import '../services/session_service.dart';
import '../services/supabase_batch.dart';
import '../services/friendly_error.dart';
import '../services/widget_sync_service.dart';

class ExpenseProvider with ChangeNotifier {
  final SupabaseClient supabase = Supabase.instance.client;

  List<Expense> _expenses = [];
  bool _isLoading = false;
  int _lastInsertedId = 0; // Changed from final to allow modification
  double _youGet = 0.0;
  double _youOwe = 0.0;
  final Map<int, bool> _didUserPayByExpenseId = {};
  final Map<int, Set<String>> _participantIdsByExpenseId = {};
  final Map<int, int> _participantCountByExpenseId = {};
  final Map<int, double> _myShareByExpenseId = {};
  final Set<int> _hasParticipantRows = {};
  final Set<int> _hasOtherActiveParticipant = {};

  /// Whether [expense] is a solo personal expense (only the signed-in user
  /// participated or old non-group row with no participants, not a settlement).
  bool isPersonalExpense(Expense expense) {
    if (expense.isSettlement || expense.groupId != null) return false;
    if (!_hasParticipantRows.contains(expense.id)) {
      return true;
    }
    final count = _participantCountByExpenseId[expense.id];
    if (count == 1 && _myShareByExpenseId.containsKey(expense.id)) {
      return true;
    }
    return _myShareByExpenseId.containsKey(expense.id) &&
        !_hasOtherActiveParticipant.contains(expense.id);
  }

  /// Total personal spending in the user's home currency for the current month.
  double personalSpendThisMonth({DateTime? now}) {
    final ref = now ?? DateTime.now();
    final home = CurrencyProvider.homeCode;
    double total = 0.0;
    for (final e in _expenses) {
      if (isPersonalExpense(e) &&
          e.currency == home &&
          e.date.year == ref.year &&
          e.date.month == ref.month) {
        total += myShareOf(e);
      }
    }
    return total;
  }

  /// The signed-in user's own share of [expense], which is what spending
  /// charts should count (not the whole bill). 0 when they are not part of
  /// the split; the full total only for old rows with no participants.
  double myShareOf(Expense expense) {
    final share = _myShareByExpenseId[expense.id];
    if (share != null) return share;
    return _hasParticipantRows.contains(expense.id) ? 0.0 : expense.totalAmount;
  }

  /// What the user spent: their share of each non-settlement expense in
  /// their own currency, as Expense objects whose total is that share (for
  /// charts and spending predictions).
  List<Expense> mySpending() {
    final home = CurrencyProvider.homeCode;
    return [
      for (final e in _expenses)
        if (!e.isSettlement && e.currency == home && myShareOf(e) > 0)
          Expense.fromJson({...e.toJson(), 'total_amount': myShareOf(e)}),
    ];
  }
  final Map<int, String> _payerLabelByExpenseId = {};
  String? _lastDeleteError;

  List<Expense> get expenses => _expenses;
  bool get isLoading => _isLoading;
  int get lastInsertedId => _lastInsertedId;
  /// Headline totals, in [balanceCurrency].
  double get youGet => _youGet;
  double get youOwe => _youOwe;

  /// Currency of [youGet]/[youOwe]: the user's own when they have balances
  /// in it, otherwise the currency with the most outstanding.
  String get balanceCurrency => _balanceCurrency;
  String _balanceCurrency = CurrencyProvider.homeCode;

  /// Every currency's totals; balances in different currencies are never
  /// added together.
  Map<String, ({double youGet, double youOwe})> get totalsByCurrency =>
      _totalsByCurrency;
  Map<String, ({double youGet, double youOwe})> _totalsByCurrency = {};
  String? get currentUserId => supabase.auth.currentUser?.id;
  String? get lastDeleteError => _lastDeleteError;

  bool didCurrentUserPay(Expense expense) =>
      _didUserPayByExpenseId[expense.id] ??
      (expense.createdBy == currentUserId);

  String payerLabelFor(Expense expense) =>
      _payerLabelByExpenseId[expense.id] ??
      (didCurrentUserPay(expense) ? 'You paid' : 'Someone paid');

  Map<int, Set<String>> get participantIdsByExpense =>
      _participantIdsByExpenseId;


  static const String _cacheKey = 'expenses';
  static const Duration _cacheTtl = Duration(seconds: 30);

  /// Fetch all expenses involving the current user.
  ///
  /// Served from the in-memory [DataCache] when fresh (< 30 s) so switching
  /// tabs never blocks on the network; pass `force: true` after a mutation or
  /// an explicit pull-to-refresh.
  Future<void> fetchExpenses({bool force = false}) async {
    await DataCache.instance.fetch(
      _cacheKey,
      ttl: _cacheTtl,
      force: force,
      fetch: _fetchExpensesFromNetwork,
    ).catchError((Object _) => false);
  }

  Future<void> _fetchExpensesFromNetwork() async {
    _isLoading = true;
    notifyListeners();

    try {
      final user = supabase.auth.currentUser;
      if (user == null) {
        LoggerService.error('Cannot fetch expenses: No user is logged in');
        return;
      }

      LoggerService.info('Fetching expenses for user: ${user.id}');

      // Expenses the user created…
      final createdRes = await supabase
          .from('expenses')
          .select('*')
          .eq('created_by', user.id)
          .order('date', ascending: false);

      // …plus expenses someone else created and included them in (previously
      // missing entirely from this list!).
      final myIds =
          createdRes.map<int>((json) => (json['id'] as num).toInt()).toSet();

      List<Map<String, dynamic>> sharedRows = [];
      try {
        final participantRows = await supabase
            .from('expense_participants')
            .select('expense_id')
            .eq('user_id', user.id);
        final sharedIds = participantRows
            .map<int>((row) => (row['expense_id'] as num).toInt())
            .where((id) => !myIds.contains(id))
            .toList();
        if (sharedIds.isNotEmpty) {
          sharedRows = await SupabaseBatch.inChunks(
              sharedIds,
              (c) => supabase.from('expenses').select('*').inFilter('id', c));
        }
      } catch (e) {
        // Union failed (e.g. permissions on expense_participants) — the old
        // created-only list is still better than nothing.
        LoggerService.warning('Participant-expense union skipped: $e');
      }

      final combined = [...createdRes, ...sharedRows]
        ..sort((a, b) => (b['date'] as String).compareTo(a['date'] as String));

      LoggerService.debug('Fetched ${combined.length} expenses');

      _expenses =
          combined.map<Expense>((json) => Expense.fromJson(json)).toList();

      _didUserPayByExpenseId.clear();
      _participantIdsByExpenseId.clear();
      _participantCountByExpenseId.clear();
      _payerLabelByExpenseId.clear();
      _myShareByExpenseId.clear();
      _hasParticipantRows.clear();
      _hasOtherActiveParticipant.clear();
      if (_expenses.isNotEmpty) {
        try {
          final expIds = _expenses.map((e) => e.id).toList();
          final payerRows = await SupabaseBatch.inChunks(
              expIds,
              (c) => supabase
                  .from('expense_participants')
                  .select(
                      'expense_id, user_id, custom_friend_id, share_amount, paid_amount')
                  .inFilter('expense_id', c));

          final Map<int, List<Map<String, dynamic>>> payersByExp = {};
          final Set<String> otherUserIds = {};
          final Set<String> otherCustomIds = {};

          for (final r in payerRows) {
            final eid = r['expense_id'] as int;
            _participantCountByExpenseId[eid] =
                (_participantCountByExpenseId[eid] ?? 0) + 1;
            final uid = r['user_id']?.toString();
            final cfId = r['custom_friend_id']?.toString();
            if (uid != null && uid.isNotEmpty) {
              (_participantIdsByExpenseId[eid] ??= {}).add(uid);
            }
            final shareVal = r['share_amount'] is num
                ? (r['share_amount'] as num).toDouble()
                : (double.tryParse('${r['share_amount']}') ?? 0.0);
            if (uid == user.id) {
              _myShareByExpenseId[eid] = shareVal;
            }
            _hasParticipantRows.add(eid);
            final paid = r['paid_amount'] is num
                ? (r['paid_amount'] as num).toDouble()
                : (double.tryParse(r['paid_amount'].toString()) ?? 0.0);
            final isOther =
                uid != user.id || (cfId != null && cfId.isNotEmpty);
            if (isOther && (shareVal.abs() > 0.005 || paid.abs() > 0.005)) {
              _hasOtherActiveParticipant.add(eid);
            }
            if (paid <= 0) continue;
            if (uid == user.id) {
              _didUserPayByExpenseId[eid] = true;
            } else {
              _didUserPayByExpenseId.putIfAbsent(eid, () => false);
              if (uid != null && uid.isNotEmpty) {
                otherUserIds.add(uid);
              } else if (cfId != null && cfId.isNotEmpty) {
                otherCustomIds.add(cfId);
              }
            }
            (payersByExp[eid] ??= []).add({
              'uid': uid,
              'cfId': cfId,
              'isYou': uid == user.id,
            });
          }

          final Map<String, String> names = {};
          if (otherUserIds.isNotEmpty) {
            try {
              final profs = await supabase
                  .from('profiles')
                  .select('id, full_name, username')
                  .inFilter('id', otherUserIds.toList());
              for (final p in profs) {
                final fn = (p['full_name'] as String?)?.trim();
                final un = (p['username'] as String?)?.trim();
                names[p['id'].toString()] = (fn != null && fn.isNotEmpty)
                    ? fn
                    : (un != null && un.isNotEmpty ? un : 'Someone');
              }
            } catch (_) {}
          }
          if (otherCustomIds.isNotEmpty) {
            try {
              final cfs = await supabase
                  .from('custom_friends')
                  .select('id, name')
                  .inFilter('id', otherCustomIds.toList());
              for (final c in cfs) {
                names['cf:${c['id']}'] =
                    (c['name'] ?? 'Someone').toString().trim();
              }
            } catch (_) {}
          }

          for (final entry in payersByExp.entries) {
            final labels = <String>[];
            for (final p in entry.value) {
              if (p['isYou'] == true) {
                labels.add('You');
              } else {
                final uid = p['uid']?.toString();
                final cfId = p['cfId']?.toString();
                final n = uid != null && uid.isNotEmpty
                    ? (names[uid] ?? 'Someone')
                    : (cfId != null && cfId.isNotEmpty
                        ? (names['cf:$cfId'] ?? 'Someone')
                        : 'Someone');
                if (!labels.contains(n)) labels.add(n);
              }
            }
            if (labels.length == 1) {
              _payerLabelByExpenseId[entry.key] = '${labels.first} paid';
            } else if (labels.length == 2) {
              _payerLabelByExpenseId[entry.key] =
                  '${labels[0]} & ${labels[1]} paid';
            } else if (labels.length > 2) {
              _payerLabelByExpenseId[entry.key] =
                  '${labels.length} people paid';
            }
          }
        } catch (e) {
          LoggerService.warning('Could not resolve expense payers: $e');
        }
      }
      unawaited(WidgetSyncService.instance.syncPersonalSpend(
        monthTotal: personalSpendThisMonth(),
        currencyCode: CurrencyProvider.homeCode,
      ));
    } catch (error) {
      // Keep showing the last good list (offline, for example) and leave the
      // cache stale so the next visit retries.
      LoggerService.error('Error fetching expenses', error);
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Fetch expenses by group ID (cached per group; `force` to bypass).
  Future<List<Expense>> fetchGroupExpenses(int groupId,
      {bool force = false}) async {
    final key = 'group_expenses_$groupId';
    await DataCache.instance.fetch(
      key,
      ttl: _cacheTtl,
      force: force,
      fetch: () async {
        _groupExpenseCache[key] = await _fetchGroupExpensesFromNetwork(groupId);
      },
    ).catchError((Object e) {
      LoggerService.error('Error fetching group expenses', e);
      return false;
    });
    return _groupExpenseCache[key] ?? const [];
  }

  final Map<String, List<Expense>> _groupExpenseCache = {};

  /// Errors propagate: [fetchGroupExpenses] keeps the last good list.
  Future<List<Expense>> _fetchGroupExpensesFromNetwork(int groupId) async {
    LoggerService.info('Fetching expenses for group: $groupId');
    final response = await supabase
        .from('expenses')
        .select('*')
        .eq('group_id', groupId)
        .order('date', ascending: false);
    return response.map<Expense>((json) => Expense.fromJson(json)).toList();
  }

  /// Fetch a single expense by ID
  Future<Expense?> fetchExpenseById(int id) async {
    try {
      LoggerService.info('Fetching expense by ID: $id');

      final response = await supabase
          .from('expenses')
          .select('*')
          .eq('id', id)
          .maybeSingle();

      if (response == null) {
        LoggerService.warning('Expense not found with ID: $id');
        return null;
      }

      return Expense.fromJson(response);
    } catch (error) {
      LoggerService.error('Error fetching expense by ID', error);
      return null;
    }
  }

  /// Create a new expense
  Future<bool> createExpense(Expense expense) async {
    try {
      _isLoading = true;
      notifyListeners();

      // Create a copy of expense.toJson() without the id field
      final Map<String, dynamic> expenseData = Map.from(expense.toJson())
        ..remove('id');

      LoggerService.info('Creating expense: ${expense.description}');
      LoggerService.debug('Expense data: $expenseData');

      final response =
          await supabase.from('expenses').insert(expenseData).select().single();

      _lastInsertedId = response['id'];
      LoggerService.info('Expense created with ID: $_lastInsertedId');

      await fetchExpenses(force: true); // Refresh the list after creation
      return true;
    } catch (error) {
      LoggerService.error('Error creating expense', error);
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Update an existing expense
  Future<bool> updateExpense(Expense expense) async {
    try {
      _isLoading = true;
      notifyListeners();

      LoggerService.info('Updating expense ID: ${expense.id}');

      await supabase
          .from('expenses')
          .update(expense.toJson())
          .eq('id', expense.id);

      LoggerService.info('Expense updated successfully');

      await fetchExpenses(force: true); // Refresh the list after update
      return true;
    } catch (error) {
      LoggerService.error('Error updating expense', error);
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Delete an expense by ID
  Future<bool> deleteExpense(int id) async {
    final deletedCount = await deleteExpenses([id]);
    return deletedCount > 0;
  }

  /// Batch-delete expenses by IDs, returning how many were actually deleted.
  Future<int> deleteExpenses(List<int> ids) async {
    if (ids.isEmpty) return 0;
    _lastDeleteError = null;
    try {
      _isLoading = true;
      notifyListeners();

      // Snapshot expense metadata & registered participant IDs before deleting
      // so we can notify the other person(s) once the deletion succeeds.
      final Map<int, Map<String, dynamic>> metaByExpId = {};
      final Map<int, Set<String>> recipientsByExpId = {};
      try {
        final expRows = await supabase
            .from('expenses')
            .select('id, description, total_amount, currency, group_id')
            .inFilter('id', ids);
        for (final row in expRows) {
          final eid = (row['id'] as num?)?.toInt();
          if (eid != null) {
            metaByExpId[eid] = Map<String, dynamic>.from(row);
          }
        }
        final partRows = await supabase
            .from('expense_participants')
            .select('expense_id, user_id')
            .inFilter('expense_id', ids);
        for (final row in partRows) {
          final eid = (row['expense_id'] as num?)?.toInt();
          final uid = row['user_id']?.toString();
          if (eid != null && uid != null && uid.isNotEmpty) {
            recipientsByExpId.putIfAbsent(eid, () => {}).add(uid);
          }
        }
      } catch (e) {
        LoggerService.warning(
            'Could not snapshot participants before expense delete: $e');
      }

      final rpcRes = await supabase.rpc(
        'delete_expenses_for_user',
        params: {'p_expense_ids': ids},
      );
      final Set<int> deletedIds = rpcRes is List
          ? rpcRes
              .map<int>((r) => r is Map
                  ? (r['deleted_id'] as num).toInt()
                  : (r as num).toInt())
              .toSet()
          : <int>{};

      if (deletedIds.isNotEmpty) {
        // Also remove from any local unlinked custom-friend history/balances.
        await CustomFriendBalanceService.removeExpensesByIds(deletedIds);
        _expenses.removeWhere((e) => deletedIds.contains(e.id));
        DataCache.instance.invalidate(_cacheKey);
        DataCache.instance.invalidate(_balanceCacheKey);
        BalanceService.instance.invalidate();

        final actorName =
            app_notif.NotificationService.currentUserDisplayName(supabase);
        final notifService = app_notif.NotificationService();

        for (final did in deletedIds) {
          ActivityLogService.log(
            entityType: 'expense',
            entityId: did,
            action: 'delete',
            summary: 'Deleted expense #$did',
          );

          final recipients = recipientsByExpId[did];
          if (recipients != null && recipients.isNotEmpty) {
            final meta = metaByExpId[did];
            final desc = (meta?['description'] ?? 'an expense').toString();
            final rawAmt = meta?['total_amount'];
            final amt = rawAmt is num
                ? rawAmt.toDouble()
                : double.tryParse(rawAmt?.toString() ?? '');
            final currency = (meta?['currency'] ?? '').toString().trim();
            final amountSuffix = (amt != null && amt > 0)
                ? ' (${currency.isNotEmpty ? '$currency ' : ''}${amt.toStringAsFixed(2)})'
                : '';
            final groupId = (meta?['group_id'] as num?)?.toInt();

            await notifService.notifyUsersBatch(
              recipientUserIds: recipients,
              type: 'expense_deleted',
              relatedEntityId: groupId ?? did,
              relatedEntityType: groupId != null ? 'group' : 'expense_deleted',
              contentBuilder: (_) =>
                  '$actorName deleted "$desc"$amountSuffix',
            );
          }
        }
      } else {
        _lastDeleteError =
            'Could not delete expense (0 rows matched by delete_expenses_for_user).';
      }
      return deletedIds.length;
    } on PostgrestException catch (e) {
      _lastDeleteError = friendlyError(e);
      LoggerService.error('delete_expenses_for_user RPC error', e);
      return 0;
    } catch (error) {
      final msg = error.toString().toLowerCase();
      if (msg.contains('socketexception') ||
          msg.contains('clientexception') ||
          msg.contains('failed host lookup') ||
          msg.contains('network')) {
        await OfflineQueueService.instance
            .enqueue('delete_expenses', {'ids': ids});
        _expenses.removeWhere((e) => ids.contains(e.id));
        return ids.length;
      }
      _lastDeleteError = error.toString();
      LoggerService.error('Error batch-deleting expenses', error);
      return 0;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Clear all expenses (optional helper)
  void clearExpenses() {
    _expenses = [];
    _groupExpenseCache.clear();
    DataCache.instance.invalidate(_cacheKey);
    notifyListeners();
  }

  /// Fetches participants of [expenseId] with resolved display names
  /// (registered profiles, shadow-profile custom friends, and name-only friends).
  Future<List<Map<String, dynamic>>> fetchExpenseParticipants(
      int expenseId) async {
    try {
      final rpcRes = await supabase.rpc(
        'get_expense_participants_with_names',
        params: {'p_expense_id': expenseId},
      );
      if (rpcRes is List) {
        return rpcRes
            .whereType<Map>()
            .map((r) => Map<String, dynamic>.from(r))
            .toList();
      }
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(
          e, 'get_expense_participants_with_names')) {
        rethrow;
      }
    }

    // Fallback for pre-migration databases.
    final rawRows = await supabase
        .from('expense_participants')
        .select(
            'id, user_id, custom_friend_id, share_amount, paid_amount, settled')
        .eq('expense_id', expenseId);

    final Set<String> userIds = {};
    final Set<String> customIds = {};
    for (final row in rawRows) {
      final uid = row['user_id']?.toString();
      final cfId = row['custom_friend_id']?.toString();
      if (uid != null && uid.isNotEmpty) userIds.add(uid);
      if (cfId != null && cfId.isNotEmpty) customIds.add(cfId);
    }

    final Map<String, Map<String, dynamic>> profileMap = {};
    if (userIds.isNotEmpty) {
      final profRows = await supabase
          .from('profiles')
          .select('id, username, full_name, avatar_url')
          .inFilter('id', userIds.toList());
      for (final p in profRows) {
        final pid = p['id']?.toString();
        if (pid != null) profileMap[pid] = Map<String, dynamic>.from(p);
      }
    }

    final Map<String, String> customNameMap = {};
    final Set<String> allCfLookup = {...customIds, ...userIds};
    if (allCfLookup.isNotEmpty) {
      try {
        final cfRows = await supabase
            .from('custom_friends')
            .select('id, name')
            .inFilter('id', allCfLookup.toList());
        for (final cf in cfRows) {
          final id = cf['id']?.toString();
          final name = cf['name']?.toString();
          if (id != null && name != null && name.isNotEmpty) {
            customNameMap[id] = name;
          }
        }
      } catch (_) {}
    }

    final List<Map<String, dynamic>> resolved = [];
    for (final row in rawRows) {
      final uid = row['user_id']?.toString();
      final cfId = row['custom_friend_id']?.toString();
      final prof = uid != null ? profileMap[uid] : null;
      final uname = prof?['username']?.toString();
      final isCustom =
          (cfId != null && cfId.isNotEmpty) ||
              (uname != null && uname.startsWith('custom_'));
      final fullName = prof?['full_name']?.toString();
      final cfName = customNameMap[cfId ?? uid ?? ''];
      final displayName = isCustom
          ? (cfName ?? fullName ?? 'Friend')
          : ((fullName != null && fullName.isNotEmpty)
              ? fullName
              : ((uname != null && uname.isNotEmpty) ? uname : 'Member'));

      resolved.add({
        'user_id': uid,
        'custom_friend_id': cfId,
        'is_custom': isCustom,
        'display_name': displayName,
        'username': uname,
        'avatar_url': prof?['avatar_url'],
        'share_amount': row['share_amount'],
        'paid_amount': row['paid_amount'],
        'settled': row['settled'],
      });
    }
    return resolved;
  }

  /// Resolves activity logs for [expenseId] with actor display names attached.
  Future<List<Map<String, dynamic>>> fetchExpenseEditLogsWithActors(
      int expenseId) async {
    final logs = await ActivityLogService.fetchLogsForExpense(expenseId);
    final Set<String> actorIds = {};
    for (final l in logs) {
      final aid = l['actor_id']?.toString();
      if (aid != null && aid.isNotEmpty) actorIds.add(aid);
    }

    final Map<String, String> namesById = {};
    if (actorIds.isNotEmpty) {
      try {
        final profRows = await supabase
            .from('profiles')
            .select('id, full_name, username')
            .inFilter('id', actorIds.toList());
        for (final p in profRows) {
          final id = p['id']?.toString();
          if (id == null) continue;
          final full = p['full_name']?.toString().trim();
          final user = p['username']?.toString().trim();
          namesById[id] = (full != null && full.isNotEmpty)
              ? full
              : ((user != null && user.isNotEmpty) ? user : 'Member');
        }
      } catch (e) {
        LoggerService.warning('Could not resolve actor names for logs: $e');
      }
    }

    final myId = currentUserId;
    return [
      for (final l in logs)
        {
          ...l,
          'actor_name': (l['actor_id']?.toString() == myId)
              ? 'You'
              : (namesById[l['actor_id']?.toString() ?? ''] ?? 'Member'),
        },
    ];
  }

  /// Resolves a profile's display name (used for "Edited by ...").
  Future<String?> resolveProfileDisplayName(String? userId) async {
    if (userId == null || userId.isEmpty) return null;
    if (userId == currentUserId) return 'You';
    try {
      final row = await supabase
          .from('profiles')
          .select('full_name, username')
          .eq('id', userId)
          .maybeSingle();
      if (row == null) return null;
      final full = row['full_name']?.toString().trim();
      final user = row['username']?.toString().trim();
      if (full != null && full.isNotEmpty) return full;
      if (user != null && user.isNotEmpty) return user;
    } catch (_) {}
    return null;
  }

  static const String _balanceCacheKey = 'overall_balances';

  /// Fetch total balances (you owe / you are owed) for current user.
  Future<Map<String, double>> fetchUserOverallBalances(
      {bool force = false}) async {
    await DataCache.instance.fetch(
      _balanceCacheKey,
      ttl: _cacheTtl,
      force: force,
      fetch: _fetchOverallBalancesFromNetwork,
    ).catchError((Object _) => false);
    return {'youGet': _youGet, 'youOwe': _youOwe};
  }

  Future<void> _fetchOverallBalancesFromNetwork() async {
    final user = supabase.auth.currentUser;
    if (user == null) return;

    try {
      // Same per-person, per-currency balances the friends list shows, so
      // the home totals always equal the sum of what each person owes.
      final nets = await BalanceService.instance.fetch(force: true);
      _totalsByCurrency = BalanceService.totalsByCurrency(nets);
      final home = CurrencyProvider.homeCode;
      if (_totalsByCurrency.containsKey(home) || _totalsByCurrency.isEmpty) {
        _balanceCurrency = home;
      } else {
        final sorted = _totalsByCurrency.entries.toList()
          ..sort((a, b) => (b.value.youGet + b.value.youOwe)
              .compareTo(a.value.youGet + a.value.youOwe));
        _balanceCurrency = sorted.first.key;
      }
      _youGet = _totalsByCurrency[_balanceCurrency]?.youGet ?? 0.0;
      _youOwe = _totalsByCurrency[_balanceCurrency]?.youOwe ?? 0.0;
      unawaited(WidgetSyncService.instance.syncBalances(
        youGet: _youGet,
        youOwe: _youOwe,
        currencyCode: _balanceCurrency,
      ));
      notifyListeners();
    } catch (e) {
      LoggerService.error('Error calculating overall balances', e);
      rethrow; // Keep the last totals; retry on the next visit.
    }
  }


  // ── Realtime: invalidate + refetch when any relevant table changes ──────

  StreamSubscription<String>? _realtimeSub;

  StreamSubscription<String?>? _sessionSub;

  /// Drops everything belonging to the previous account.
  void _resetForNewUser() {
    _expenses = [];
    _didUserPayByExpenseId.clear();
    _participantIdsByExpenseId.clear();
    _participantCountByExpenseId.clear();
    _payerLabelByExpenseId.clear();
    _myShareByExpenseId.clear();
    _hasParticipantRows.clear();
    _hasOtherActiveParticipant.clear();
    _groupExpenseCache.clear();
    _youGet = 0.0;
    _youOwe = 0.0;
    _totalsByCurrency = {};
    _balanceCurrency = CurrencyProvider.homeCode;
    _lastDeleteError = null;
    notifyListeners();
  }

  ExpenseProvider() {
    _sessionSub =
        SessionService.instance.userChanged.listen((_) => _resetForNewUser());
    _realtimeSub = RealtimeService.instance.changes.listen((table) {
      if (const {'expenses', 'expense_participants', 'payments'}
          .contains(table)) {
        DataCache.instance.invalidate(_cacheKey);
        DataCache.instance.invalidate(_balanceCacheKey);
        BalanceService.instance.invalidate();
        _groupExpenseCache.clear();
        fetchExpenses(force: true);
        fetchUserOverallBalances(force: true);
      }
    });
  }

  @override
  void dispose() {
    _realtimeSub?.cancel();
    _sessionSub?.cancel();
    super.dispose();
  }
}
