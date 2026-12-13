import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'activity_log_service.dart';
import 'balance_service.dart';
import 'data_cache.dart';
import 'expense_write_service.dart';
import 'feedback_service.dart';
import 'logger_service.dart';
import 'widget_sync_service.dart';

/// Persistent offline mutation queue backed by SharedPreferences.
///
/// Queues expense creations, edits and deletions when the device is offline
/// or Supabase is unreachable, and replays them in order:
///  * creates carry a client id and edits/deletes are idempotent, so a retry
///    after a lost response never makes a second copy;
///  * it retries by itself (with growing gaps while the network stays down)
///    and whenever the app comes back to the foreground;
///  * a change the server rejects (not a network problem) is kept in a
///    "couldn't sync" list the user can see, retry or discard, instead of
///    being dropped silently.
class OfflineQueueService with WidgetsBindingObserver {
  OfflineQueueService._();
  static final OfflineQueueService instance = OfflineQueueService._();

  static const String _queueKey = 'offline_mutation_queue_v1';
  static const String _failedKey = 'offline_mutation_failed_v1';

  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);
  final ValueNotifier<int> failedCount = ValueNotifier<int>(0);
  final ValueNotifier<bool> isSyncing = ValueNotifier<bool>(false);

  Timer? _retryTimer;
  int _retryAttempt = 0;
  bool _observing = false;

  Future<void> init() async {
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    await _drainNativePopupQueue();
    await refreshPendingCount();
    if (pendingCount.value > 0) unawaited(flush());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_onAppResumed());
    }
  }

  Future<void> _onAppResumed() async {
    await _drainNativePopupQueue();
    final needsRefresh = await WidgetSyncService.instance.consumeAppRefreshFlag();
    if (needsRefresh) {
      BalanceService.instance.invalidate();
      DataCache.instance.invalidate();
    }
    await refreshPendingCount();
    if (pendingCount.value > 0) {
      await flush();
    }
  }

  /// Imports any offline expenses queued by the native Android Quick Expense
  /// popup while offline so they participate in the standard FIFO replay.
  Future<void> _drainNativePopupQueue() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      final raw =
          await HomeWidget.getWidgetData<String>('shaire_native_popup_queue');
      if (raw == null || raw.isEmpty || raw == '[]') return;
      final decoded = jsonDecode(raw);
      if (decoded is! List || decoded.isEmpty) return;

      final existing = await _readQueue();
      final existingIds = existing.map((e) => e['id']).toSet();
      var added = 0;
      for (final item in decoded) {
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          if (!existingIds.contains(map['id'])) {
            existing.add(map);
            added++;
          }
        }
      }
      await HomeWidget.saveWidgetData<String>('shaire_native_popup_queue', '[]');
      if (added > 0) {
        await _writeQueue(existing);
        LoggerService.info('Imported $added offline popup expense(s)');
      }
    } catch (e) {
      LoggerService.warning('Failed to drain native popup queue: $e');
    }
  }

  /// Retries after 15 s, 30 s, 1 min … up to 5 min while the network is down.
  void _scheduleRetry() {
    _retryTimer?.cancel();
    final seconds = (15 * (1 << _retryAttempt.clamp(0, 5))).clamp(15, 300);
    _retryAttempt++;
    _retryTimer = Timer(Duration(seconds: seconds), () {
      if (pendingCount.value > 0) unawaited(flush());
    });
  }

  void _clearRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAttempt = 0;
  }

  static String? get _currentUserId =>
      Supabase.instance.client.auth.currentUser?.id;

  /// Items queued by [userId]. Items from before owners were recorded are
  /// treated as the current account's.
  static bool _ownedBy(Map<String, dynamic> item, String? userId) {
    final owner = item['user_id']?.toString();
    return owner == null || owner.isEmpty || owner == userId;
  }

  /// Shows only the signed-in account's items.
  Future<void> refreshPendingCount() async {
    final uid = _currentUserId;
    final items = await _readQueue();
    final failed = await _readQueue(_failedKey);
    pendingCount.value =
        uid == null ? 0 : items.where((i) => _ownedBy(i, uid)).length;
    failedCount.value =
        uid == null ? 0 : failed.where((i) => _ownedBy(i, uid)).length;
    if (pendingCount.value == 0) _clearRetry();
  }

  /// The signed-in account's changes the server rejected, newest last.
  /// Each has `type`, `payload`, `queued_at`, `error` and `failed_at`.
  Future<List<Map<String, dynamic>>> failedItems() async {
    final uid = _currentUserId;
    return (await _readQueue(_failedKey))
        .where((i) => _ownedBy(i, uid))
        .toList();
  }

  /// Puts the rejected changes back in the queue and tries again.
  Future<int> retryFailed() async {
    final uid = _currentUserId;
    final failed = await _readQueue(_failedKey);
    final mine = failed.where((i) => _ownedBy(i, uid)).toList();
    if (mine.isEmpty) return 0;
    final queue = await _readQueue();
    queue.addAll(mine.map((i) => Map<String, dynamic>.from(i)
      ..remove('error')
      ..remove('failed_at')));
    await _write(_failedKey, failed.where((i) => !_ownedBy(i, uid)).toList());
    await _writeQueue(queue);
    return flush();
  }

  /// Forgets the rejected changes (they were never saved online).
  Future<void> discardFailed() async {
    final uid = _currentUserId;
    final failed = await _readQueue(_failedKey);
    await _write(_failedKey, failed.where((i) => !_ownedBy(i, uid)).toList());
    await refreshPendingCount();
  }

  Future<List<Map<String, dynamic>>> _readQueue([String key = _queueKey]) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _write(String key, List<Map<String, dynamic>> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(items));
  }

  Future<void> _writeQueue(List<Map<String, dynamic>> items) async {
    await _write(_queueKey, items);
    await refreshPendingCount();
  }

  Future<void> enqueue(String type, Map<String, dynamic> payload) async {
    final items = await _readQueue();
    items.add({
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'type': type,
      // Only ever synced while this account is signed in.
      'user_id': _currentUserId,
      'payload': payload,
      'queued_at': DateTime.now().toIso8601String(),
    });
    await _writeQueue(items);
    LoggerService.info('Queued offline mutation: $type (${items.length} pending)');
    _scheduleRetry();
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
    final rejected = <Map<String, dynamic>>[];
    bool hitNetworkFailure = false;

    try {
      final client = Supabase.instance.client;
      final uid = client.auth.currentUser?.id;
      if (uid == null) return 0;

      final result = await replay(
        items: items,
        userId: uid,
        execute: (type, payload) => _executeItem(client, type, payload),
      );
      synced = result.synced;
      remaining.addAll(result.remaining);
      rejected.addAll(result.rejected);
      hitNetworkFailure = result.hitNetworkFailure;

      // Keep anything queued while this flush was running.
      final snapshotIds = items.map((i) => i['id']).toSet();
      final latest = await _readQueue();
      remaining.addAll(latest.where((i) => !snapshotIds.contains(i['id'])));
      if (rejected.isNotEmpty) {
        await _write(
            _failedKey, [...await _readQueue(_failedKey), ...rejected]);
      }
      await _writeQueue(remaining);
      if (synced > 0) {
        // Everything derived from expenses is stale now.
        DataCache.instance.invalidate();
      }
      if (hitNetworkFailure) {
        _scheduleRetry();
      } else {
        _clearRetry();
      }
    } finally {
      isSyncing.value = false;
    }
    return synced;
  }

  /// Runs [items] through [execute] in order. Pure of storage and network so
  /// the ordering rules can be tested:
  ///  * another account's items are kept untouched;
  ///  * a network failure stops the run and keeps that item and everything
  ///    after it, in order;
  ///  * a server rejection moves just that item to [QueueReplayResult.rejected]
  ///    and the run carries on.
  @visibleForTesting
  static Future<QueueReplayResult> replay({
    required List<Map<String, dynamic>> items,
    required String userId,
    required Future<void> Function(String? type, Map<String, dynamic> payload)
        execute,
    DateTime Function()? now,
  }) async {
    var synced = 0;
    var hitNetworkFailure = false;
    final remaining = <Map<String, dynamic>>[];
    final rejected = <Map<String, dynamic>>[];

    for (final item in items) {
      if (!_ownedBy(item, userId) || hitNetworkFailure) {
        remaining.add(item);
        continue;
      }
      final type = item['type'] as String?;
      final payload = Map<String, dynamic>.from(item['payload'] as Map);
      try {
        await execute(type, payload);
        synced++;
      } catch (e) {
        if (ExpenseWriteService.isNetworkError(e)) {
          hitNetworkFailure = true;
          remaining.add(item);
        } else {
          // The server refused it (validation, permissions…). Retrying
          // won't help, and it must not block the rest of the queue, so it
          // moves to the list the user is shown.
          LoggerService.error('Queued change rejected ($type): $e');
          rejected.add({
            ...item,
            'error': e is PostgrestException ? e.message : e.toString(),
            'failed_at': (now ?? DateTime.now)().toIso8601String(),
          });
        }
      }
    }
    return QueueReplayResult(
      synced: synced,
      remaining: remaining,
      rejected: rejected,
      hitNetworkFailure: hitNetworkFailure,
    );
  }

  Future<void> _executeItem(
    SupabaseClient client,
    String? type,
    Map<String, dynamic> payload,
  ) async {
    switch (type) {
      case 'create_expense':
        final expenseData = Map<String, dynamic>.from(payload['expense'] as Map);
        final parts = (payload['participants'] as List<dynamic>? ?? const [])
            .map((p) => Map<String, dynamic>.from(p as Map))
            .toList();
        // Same client id as the original attempt: if that create actually
        // reached the server, this returns it instead of inserting a copy.
        final expId = await ExpenseWriteService.save(
          expense: expenseData,
          participants: parts,
          clientId: payload['client_id']?.toString(),
          client: client,
        );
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
        final updates = Map<String, dynamic>.from(
            (payload['expense'] ?? payload['updates']) as Map);
        if (payload['participants'] != null) {
          await ExpenseWriteService.save(
            expense: updates,
            participants: (payload['participants'] as List<dynamic>)
                .map((p) => Map<String, dynamic>.from(p as Map))
                .toList(),
            expenseId: expId,
            client: client,
          );
        } else {
          await client.from('expenses').update(updates).eq('id', expId);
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

      case 'submit_feedback':
        await FeedbackService.sendOnline(payload: payload, client: client);
        break;

      default:
        break;
    }
  }
}

/// What [OfflineQueueService.replay] did with a batch of queued changes.
class QueueReplayResult {
  const QueueReplayResult({
    required this.synced,
    required this.remaining,
    required this.rejected,
    required this.hitNetworkFailure,
  });

  final int synced;
  final List<Map<String, dynamic>> remaining;
  final List<Map<String, dynamic>> rejected;
  final bool hitNetworkFailure;
}
