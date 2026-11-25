import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'activity_log_service.dart';
import 'data_cache.dart';
import 'logger_service.dart';

/// Persistent offline mutation queue backed by SharedPreferences.
///
/// Queues expense creations, edits, deletions, and settlements when the device
/// is offline or Supabase is unreachable, and flushes them in order when
/// connectivity returns.
class OfflineQueueService {
  OfflineQueueService._();
  static final OfflineQueueService instance = OfflineQueueService._();

  static const String _queueKey = 'offline_mutation_queue_v1';

  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);
  final ValueNotifier<bool> isSyncing = ValueNotifier<bool>(false);

  Future<void> init() async {
    final items = await _readQueue();
    pendingCount.value = items.length;
    if (items.isNotEmpty) {
      flush();
    }
  }

  Future<List<Map<String, dynamic>>> _readQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_queueKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeQueue(List<Map<String, dynamic>> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_queueKey, jsonEncode(items));
    pendingCount.value = items.length;
  }

  Future<void> enqueue(String type, Map<String, dynamic> payload) async {
    final items = await _readQueue();
    items.add({
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'type': type,
      'payload': payload,
      'queued_at': DateTime.now().toIso8601String(),
    });
    await _writeQueue(items);
    LoggerService.info('Queued offline mutation: $type (${items.length} pending)');
  }

  /// Attempts to execute all queued mutations in FIFO order.
  /// Returns the number of synced operations.
  Future<int> flush() async {
    if (isSyncing.value) return 0;
    final items = await _readQueue();
    if (items.isEmpty) return 0;

    isSyncing.value = true;
    int synced = 0;
    final remaining = <Map<String, dynamic>>[];
    bool hitNetworkFailure = false;

    try {
      final client = Supabase.instance.client;
      if (client.auth.currentUser == null) return 0;

      for (final item in items) {
        if (hitNetworkFailure) {
          remaining.add(item);
          continue;
        }
        final type = item['type'] as String?;
        final payload = Map<String, dynamic>.from(item['payload'] as Map);

        try {
          await _executeItem(client, type, payload);
          synced++;
        } catch (e) {
          final msg = e.toString().toLowerCase();
          final isNetwork = msg.contains('socketexception') ||
              msg.contains('clientexception') ||
              msg.contains('failed host lookup') ||
              msg.contains('network') ||
              msg.contains('timeout');
          if (isNetwork) {
            hitNetworkFailure = true;
            remaining.add(item);
          } else {
            // Non-transient error (e.g. validation/RLS): log and drop so it
            // doesn't permanently block the rest of the queue.
            LoggerService.error('Dropped failed queued mutation ($type): $e');
          }
        }
      }

      await _writeQueue(remaining);
      if (synced > 0) {
        DataCache.instance.invalidate('expenses');
        DataCache.instance.invalidate('overall_balances');
        DataCache.instance.invalidate('friends_and_requests');
        DataCache.instance.invalidate('groups');
      }
    } finally {
      isSyncing.value = false;
    }
    return synced;
  }

  Future<void> _executeItem(
    SupabaseClient client,
    String? type,
    Map<String, dynamic> payload,
  ) async {
    switch (type) {
      case 'create_expense':
        final expenseData = Map<String, dynamic>.from(payload['expense'] as Map);
        expenseData.remove('id');
        final expRow = await client
            .from('expenses')
            .insert(expenseData)
            .select('id')
            .single();
        final expId = (expRow['id'] as num).toInt();
        final parts = (payload['participants'] as List<dynamic>? ?? const [])
            .map((p) {
              final m = Map<String, dynamic>.from(p as Map);
              m['expense_id'] = expId;
              return m;
            })
            .toList();
        if (parts.isNotEmpty) {
          await client.from('expense_participants').insert(parts);
        }
        await ActivityLogService.log(
          entityType: 'expense',
          entityId: expId,
          action: 'create',
          summary:
              'Synced offline expense "${expenseData['description'] ?? 'Expense'}"',
        );
        break;

      case 'update_expense':
        final expId = (payload['expense_id'] as num).toInt();
        final updates = Map<String, dynamic>.from(payload['updates'] as Map);
        await client.from('expenses').update(updates).eq('id', expId);
        if (payload['participants'] != null) {
          await client
              .from('expense_participants')
              .delete()
              .eq('expense_id', expId);
          final parts = (payload['participants'] as List<dynamic>)
              .map((p) => Map<String, dynamic>.from(p as Map))
              .toList();
          if (parts.isNotEmpty) {
            await client.from('expense_participants').insert(parts);
          }
        }
        await ActivityLogService.log(
          entityType: 'expense',
          entityId: expId,
          action: 'edit',
          summary:
              'Synced offline edit for "${updates['description'] ?? 'Expense'}"',
        );
        break;

      case 'delete_expenses':
        final ids = (payload['ids'] as List<dynamic>)
            .map<int>((e) => (e as num).toInt())
            .toList();
        await client.rpc(
          'delete_expenses_for_user',
          params: {'p_expense_ids': ids},
        );
        break;

      default:
        break;
    }
  }
}
