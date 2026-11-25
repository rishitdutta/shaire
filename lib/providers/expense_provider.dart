import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/expense.dart';
import '../services/activity_log_service.dart';
import '../services/activity_log_service.dart';
import '../services/custom_friend_balance_service.dart';
import '../services/offline_queue_service.dart';
import '../services/offline_queue_service.dart';
import '../services/data_cache.dart';
import '../services/logger_service.dart';
import '../services/realtime_service.dart';

class ExpenseProvider with ChangeNotifier {
  final SupabaseClient supabase = Supabase.instance.client;

  List<Expense> _expenses = [];
  bool _isLoading = false;
  int _lastInsertedId = 0; // Changed from final to allow modification
  double _youGet = 0.0;
  double _youOwe = 0.0;
  final Map<int, bool> _didUserPayByExpenseId = {};
  final Map<int, Set<String>> _participantIdsByExpenseId = {};

  List<Expense> get expenses => _expenses;
  bool get isLoading => _isLoading;
  int get lastInsertedId => _lastInsertedId;
  double get youGet => _youGet;
  double get youOwe => _youOwe;
  String? get currentUserId => supabase.auth.currentUser?.id;

  bool didCurrentUserPay(Expense expense) =>
      _didUserPayByExpenseId[expense.id] ??
      (expense.createdBy == currentUserId);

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
    );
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
          sharedRows = (await supabase
                  .from('expenses')
                  .select('*')
                  .inFilter('id', sharedIds)
                  .order('date', ascending: false))
              .cast<Map<String, dynamic>>();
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
      if (_expenses.isNotEmpty) {
        try {
          final expIds = _expenses.map((e) => e.id).toList();
          final payerRows = await supabase
              .from('expense_participants')
              .select('expense_id, user_id, paid_amount')
              .inFilter('expense_id', expIds);
          for (final r in payerRows) {
            final eid = r['expense_id'] as int;
            final uid = r['user_id']?.toString();
            if (uid != null && uid.isNotEmpty) {
              (_participantIdsByExpenseId[eid] ??= {}).add(uid);
            }
            final paid = r['paid_amount'] is num
                ? (r['paid_amount'] as num).toDouble()
                : (double.tryParse(r['paid_amount'].toString()) ?? 0.0);
            if (paid <= 0) continue;
            if (uid == user.id) {
              _didUserPayByExpenseId[eid] = true;
            } else {
              _didUserPayByExpenseId.putIfAbsent(eid, () => false);
            }
          }
        } catch (e) {
          LoggerService.warning('Could not resolve expense payers: $e');
        }
      }
    } catch (error) {
      LoggerService.error('Error fetching expenses', error);
      _expenses = []; // Reset to empty list on error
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
    );
    return _groupExpenseCache[key] ?? const [];
  }

  final Map<String, List<Expense>> _groupExpenseCache = {};

  Future<List<Expense>> _fetchGroupExpensesFromNetwork(int groupId) async {
    try {
      LoggerService.info('Fetching expenses for group: $groupId');

      final response = await supabase
          .from('expenses')
          .select('*')
          .eq('group_id', groupId)
          .order('date', ascending: false);

      return response.map<Expense>((json) => Expense.fromJson(json)).toList();
    } catch (error) {
      LoggerService.error('Error fetching group expenses', error);
      return [];
    }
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
    try {
      _isLoading = true;
      notifyListeners();

      Set<int> deletedIds = {};
      bool rpcHandled = false;

      try {
        final rpcRes = await supabase.rpc(
          'delete_expenses_for_user',
          params: {'p_expense_ids': ids},
        );
        if (rpcRes is List) {
          deletedIds = rpcRes
              .map<int>((r) => r is Map
                  ? (r['deleted_id'] as num).toInt()
                  : (r as num).toInt())
              .toSet();
        }
        rpcHandled = true;
      } on PostgrestException catch (e) {
        if (!e.message.contains('delete_expenses_for_user')) {
          LoggerService.error('delete_expenses_for_user RPC error', e);
        }
      } catch (e) {
        LoggerService.warning('delete_expenses_for_user RPC fallback: $e');
      }

      if (!rpcHandled) {
        // Delete the parent expense directly (relying on ON DELETE CASCADE)
        // rather than stripping participants first if expenses RLS rejects it.
        final deleted = await supabase
            .from('expenses')
            .delete()
            .inFilter('id', ids)
            .select('id');
        deletedIds =
            deleted.map<int>((r) => (r['id'] as num).toInt()).toSet();
      }

      // Also remove from any local unlinked custom-friend history/balances.
      await CustomFriendBalanceService.removeExpensesByIds(ids.toSet());

      if (deletedIds.isNotEmpty) {
        _expenses.removeWhere((e) => deletedIds.contains(e.id));
        DataCache.instance.invalidate(_cacheKey);
        DataCache.instance.invalidate(_balanceCacheKey);
        for (final did in deletedIds) {
          ActivityLogService.log(
            entityType: 'expense',
            entityId: did,
            action: 'delete',
            summary: 'Deleted expense #$did',
          );
        }
      }
      return deletedIds.length;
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

  static const String _balanceCacheKey = 'overall_balances';

  /// Fetch total balances (you owe / you are owed) for current user.
  Future<Map<String, double>> fetchUserOverallBalances(
      {bool force = false}) async {
    await DataCache.instance.fetch(
      _balanceCacheKey,
      ttl: _cacheTtl,
      force: force,
      fetch: _fetchOverallBalancesFromNetwork,
    );
    return {'youGet': _youGet, 'youOwe': _youOwe};
  }

  Future<void> _fetchOverallBalancesFromNetwork() async {
    final user = supabase.auth.currentUser;
    if (user == null) return;

    try {
      final raw = await supabase.rpc('get_user_overall_balances');
      Map<String, dynamic>? row;
      if (raw is List && raw.isNotEmpty) {
        row = Map<String, dynamic>.from(raw.first as Map);
      } else if (raw is Map) {
        row = Map<String, dynamic>.from(raw);
      }
      double totalGet = row != null ? _parseDouble(row['you_get']) : 0.0;
      double totalOwe = row != null ? _parseDouble(row['you_owe']) : 0.0;

      // Also include unlinked name-only custom friend balances stored locally
      // (skipping any that already have a shadow profile counted by the RPC).
      try {
        final customRes = await supabase
            .from('custom_friends')
            .select('id, linked_user_id')
            .eq('user_id', user.id);
        final unlinkedIds = customRes
            .where((c) => c['linked_user_id'] == null)
            .map((c) => c['id'].toString())
            .toList();
        Set<String> shadowProfileIds = {};
        if (unlinkedIds.isNotEmpty) {
          try {
            final profRes = await supabase
                .from('profiles')
                .select('id')
                .inFilter('id', unlinkedIds);
            shadowProfileIds =
                profRes.map((p) => p['id'].toString()).toSet();
          } catch (_) {}
        }
        for (final cid in unlinkedIds) {
          if (shadowProfileIds.contains(cid)) continue;
          final bal = await CustomFriendBalanceService.getBalance(cid);
          totalGet += bal['youAreOwed'] ?? 0.0;
          totalOwe += bal['youOwe'] ?? 0.0;
        }
      } catch (e) {
        LoggerService.warning('Could not include custom friend balances: $e');
      }

      _youGet = totalGet;
      _youOwe = totalOwe;
      notifyListeners();
    } catch (e) {
      LoggerService.error('Error calculating overall balances', e);
    }
  }


  static double _parseDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString()) ?? 0.0;
  }

  // ── Realtime: invalidate + refetch when any relevant table changes ──────

  StreamSubscription<String>? _realtimeSub;

  ExpenseProvider() {
    _realtimeSub = RealtimeService.instance.changes.listen((table) {
      if (const {'expenses', 'expense_participants', 'payments', 'balances'}
          .contains(table)) {
        DataCache.instance.invalidate(_cacheKey);
        DataCache.instance.invalidate(_balanceCacheKey);
        _groupExpenseCache.clear();
        fetchExpenses(force: true);
        fetchUserOverallBalances(force: true);
      }
    });
  }

  @override
  void dispose() {
    _realtimeSub?.cancel();
    super.dispose();
  }
}
