import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'logger_service.dart';

/// Writes an expense together with its participant rows.
///
/// Uses the `save_expense_with_participants` database function (see
/// `database/migrations/20261207_atomic_expense_save.sql`), which does the
/// whole write in one transaction and de-duplicates creates by `client_id`.
/// If that function is not deployed yet it falls back to the old
/// multi-request path, so the app keeps working before the migration runs.
class ExpenseWriteService {
  ExpenseWriteService._();

  static const String _rpcName = 'save_expense_with_participants';

  /// Columns the expense payload may carry.
  static const Set<String> _expenseColumns = {
    'description',
    'total_amount',
    'currency',
    'date',
    'group_id',
    'event_id',
    'category_id',
    'receipt_image_url',
    'split_type',
    'kind',
  };

  /// Converts a [DateTime] or ISO-8601 string to a UTC ISO-8601 timestamp with
  /// an explicit `Z` suffix so PostgreSQL `timestamptz` never treats a local
  /// wall-clock string as UTC (which shifts IST dates by +5:30 / shows 5:30 AM
  /// for midnight dates).
  static String normalizeDateIso(dynamic value) {
    if (value is DateTime) return value.toUtc().toIso8601String();
    final str = value?.toString().trim() ?? '';
    if (str.isEmpty) return DateTime.now().toUtc().toIso8601String();
    final parsed = DateTime.tryParse(str);
    if (parsed == null) return str;
    return parsed.toUtc().toIso8601String();
  }

  /// Combines the calendar date from [datePart] with the time-of-day from
  /// [timeSource] (or [fallbackNow] when [timeSource] is exact midnight).
  static DateTime combineDateWithTime(
    DateTime datePart,
    DateTime timeSource, {
    DateTime? fallbackNow,
  }) {
    final localSource = timeSource.toLocal();
    final isMidnight = localSource.hour == 0 &&
        localSource.minute == 0 &&
        localSource.second == 0 &&
        localSource.millisecond == 0 &&
        localSource.microsecond == 0;
    final t = isMidnight ? (fallbackNow ?? DateTime.now()).toLocal() : localSource;
    return DateTime(
      datePart.year,
      datePart.month,
      datePart.day,
      t.hour,
      t.minute,
      t.second,
      t.millisecond,
      t.microsecond,
    );
  }

  /// Creates (when [expenseId] is null) or replaces an expense and all of its
  /// participants. Returns the expense id. Throws on failure.
  ///
  /// [participants] rows carry `user_id` or `custom_friend_id`,
  /// `share_amount` and `paid_amount` (no `expense_id`).
  static Future<int> save({
    required Map<String, dynamic> expense,
    required List<Map<String, dynamic>> participants,
    int? expenseId,
    String? clientId,
    SupabaseClient? client,
  }) async {
    final supabase = client ?? Supabase.instance.client;
    final payload = <String, dynamic>{
      for (final e in expense.entries)
        if (_expenseColumns.contains(e.key)) e.key: e.value,
    };
    if (payload.containsKey('date') && payload['date'] != null) {
      payload['date'] = normalizeDateIso(payload['date']);
    }
    final rows = [
      for (final p in participants)
        {
          if (p['user_id'] != null) 'user_id': p['user_id'],
          if (p['custom_friend_id'] != null)
            'custom_friend_id': p['custom_friend_id'],
          'share_amount': p['share_amount'] ?? 0.0,
          'paid_amount': p['paid_amount'] ?? 0.0,
          'settled': p['settled'] ?? false,
        },
    ];

    try {
      final res = await supabase.rpc(_rpcName, params: {
        'p_expense': payload,
        'p_participants': rows,
        'p_expense_id': expenseId,
        'p_client_id': clientId,
      });
      return (res as num).toInt();
    } on PostgrestException catch (e) {
      if (!isMissingRpc(e, _rpcName)) rethrow;
      LoggerService.warning(
          '$_rpcName is not deployed; using the non-atomic fallback. '
          'Run database/migrations/20261207_atomic_expense_save.sql.');
    }

    return _legacySave(supabase, payload, rows, expenseId);
  }

  /// Whether [e] means the database function [name] is not deployed yet.
  static bool isMissingRpc(PostgrestException e, String name) {
    final msg = e.message.toLowerCase();
    return e.code == 'PGRST202' ||
        e.code == '42883' ||
        (msg.contains(name) &&
            (msg.contains('could not find') || msg.contains('does not exist')));
  }

  static Future<int> _legacySave(
    SupabaseClient supabase,
    Map<String, dynamic> payload,
    List<Map<String, dynamic>> rows,
    int? expenseId,
  ) async {
    final now = DateTime.now().toUtc().toIso8601String();
    // A database without the RPC also predates the kind & event_id columns.
    payload = Map.of(payload)
      ..remove('kind')
      ..remove('event_id');
    int id;
    if (expenseId == null) {
      final inserted = await supabase
          .from('expenses')
          .insert({
            ...payload,
            'created_by': supabase.auth.currentUser?.id,
            'created_at': now,
            'updated_at': now,
          })
          .select('id')
          .single();
      id = (inserted['id'] as num).toInt();
    } else {
      id = expenseId;
      await supabase
          .from('expenses')
          .update({...payload, 'updated_at': now}).eq('id', id);
      await supabase.from('expense_participants').delete().eq('expense_id', id);
    }
    try {
      await supabase
          .from('expense_participants')
          .insert([for (final r in rows) {...r, 'expense_id': id}]);
    } catch (e) {
      // Without the transaction we cannot roll back; at least never leave a
      // brand-new expense behind with no participants.
      if (expenseId == null) {
        try {
          await supabase.from('expenses').delete().eq('id', id);
        } catch (_) {}
      }
      rethrow;
    }
    return id;
  }

  /// Whether [error] looks like a connectivity problem (as opposed to a
  /// validation or permission error that retrying will not fix).
  static bool isNetworkError(Object error) {
    // The server answered: whatever it said, retrying won't change it.
    if (error is PostgrestException) return false;
    if (error is AuthException && error is! AuthRetryableFetchException) {
      return false;
    }
    if (error is TimeoutException || error is AuthRetryableFetchException) {
      return true;
    }
    // dart:io and package:http types, matched by name so this file still
    // compiles for the web.
    final type = error.runtimeType.toString();
    if (type.contains('SocketException') ||
        type.contains('ClientException') ||
        type.contains('HandshakeException') ||
        type.contains('HttpException') ||
        type.contains('WebSocketChannelException')) {
      return true;
    }
    final msg = error.toString().toLowerCase();
    return msg.contains('failed host lookup') ||
        msg.contains('connection refused') ||
        msg.contains('connection reset') ||
        msg.contains('connection closed') ||
        msg.contains('network is unreachable') ||
        msg.contains('timed out');
  }
}
