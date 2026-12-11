import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_notification_service.dart';
import 'logger_service.dart';

/// Broadcasts which Postgres tables changed so cached lists can be
/// invalidated the moment anything moves — including writes from *other*
/// devices (a friend settles up, someone adds an expense to your group…).
///
/// Degrades gracefully: if the Supabase project has not added these tables
/// to the `supabase_realtime` publication, no events arrive and nothing
/// breaks — [DataCache]'s TTL still bounds staleness, and every mutation in
/// this app already forces a refresh.
class RealtimeService with WidgetsBindingObserver {
  RealtimeService._();

  static final RealtimeService instance = RealtimeService._();

  /// Tables whose changes should invalidate app data. Row-level security
  /// limits these to rows the user can read.
  static const Set<String> watchedTables = {
    'expenses',
    'expense_participants',
    'payments',
    'groups',
    'group_members',
    'group_events',
    'group_event_members',
    'friendships',
    'custom_friends',
  };

  /// Tables watched only for the signed-in user's own rows: every visible
  /// profile or notification would otherwise wake the app. Friends' profile
  /// edits show up on the next refresh instead.
  static const Map<String, String> ownRowTables = {
    'notifications': 'user_id',
    'profiles': 'id',
  };

  final StreamController<String> _controller =
      StreamController<String>.broadcast();

  /// Stream of table names that just changed (already debounced).
  Stream<String> get changes => _controller.stream;

  RealtimeChannel? _channel;
  Timer? _debounce;
  final Set<String> _pending = <String>{};
  bool _started = false;
  bool _observing = false;
  bool _appActive = true;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    // Changes that arrived in the background are applied once, on return.
    if (_appActive && _pending.isNotEmpty) _schedule();
  }

  void start() {
    if (_started) return;
    _started = true;
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    try {
      final client = Supabase.instance.client;
      final uid = client.auth.currentUser?.id;
      final channel = client.channel('shaire-db-changes');
      for (final table in watchedTables) {
        channel.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          callback: (_) => _note(table),
        );
      }
      if (uid != null) {
        ownRowTables.forEach((table, column) {
          channel.onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: table,
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: column,
              value: uid,
            ),
            callback: (payload) {
              _note(table);
              if (table == 'notifications' &&
                  payload.eventType == PostgresChangeEvent.insert) {
                _handleIncomingNotification(payload.newRecord);
              }
            },
          );
        });
      }
      channel.subscribe((status, [error]) {
        if (status == RealtimeSubscribeStatus.channelError) {
          LoggerService.warning(
              'Realtime subscribe failed ($error) — falling back to TTL refreshes.');
        }
      });
      _channel = channel;
      LoggerService.info('RealtimeService started');
    } catch (e) {
      LoggerService.warning('Realtime unavailable ($e) — relying on TTL.');
      _started = false;
    }
  }

  void _handleIncomingNotification(Map<String, dynamic> record) {
    try {
      final me = Supabase.instance.client.auth.currentUser?.id;
      if (me == null) return;
      if (record['user_id']?.toString() != me) return;
      if (record['is_read'] == true) return;

      final id = (record['id'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch.remainder(100000);
      final type = (record['type'] ?? '').toString();
      final body = (record['content'] ?? '').toString();
      if (body.isEmpty) return;

      String title = 'Shaire';
      switch (type) {
        case 'expense_added':
          title = 'New Expense';
          break;
        case 'expense_edited':
          title = 'Expense Updated';
          break;
        case 'payment_recorded':
        case 'payment':
          title = 'Settlement Recorded';
          break;
        case 'settle_reminder':
          title = 'Settle-Up Reminder';
          break;
        case 'friend_request':
          title = 'Friend Request';
          break;
        case 'friend_accepted':
          title = 'Friend Request Accepted';
          break;
        case 'group':
        case 'group_activity':
        case 'group_added':
          title = 'Group Activity';
          break;
        case 'event_added':
          title = 'Added to an Event';
          break;
      }

      LocalNotificationService.instance.showNotification(
        id: id,
        title: title,
        body: body,
      );
    } catch (e) {
      LoggerService.warning('Error handling incoming notification: $e');
    }
  }

  /// Coalesces bursts (one expense save touches the expense and every
  /// participant row) into a single refresh. While the app is in the
  /// background nothing is refetched; the tables are remembered instead.
  void _note(String table) {
    _pending.add(table);
    if (_appActive) _schedule();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1200), () {
      final tables = _pending.toList();
      _pending.clear();
      for (final t in tables) {
        if (!_controller.isClosed) _controller.add(t);
      }
    });
  }

  Future<void> stop() async {
    _debounce?.cancel();
    _pending.clear();
    final ch = _channel;
    _channel = null;
    _started = false;
    if (ch != null) {
      try {
        await Supabase.instance.client.removeChannel(ch);
      } catch (_) {
        // Channel already gone (e.g. client disposed during app shutdown).
      }
    }
  }
}
