import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'balance_service.dart';
import 'data_cache.dart';
import 'local_friend_data_upload.dart';
import 'logger_service.dart';
import 'offline_queue_service.dart';
import 'quick_access_service.dart';
import 'realtime_service.dart';
import 'widget_sync_service.dart';

/// Owns what happens when the signed-in account changes.
///
/// Every route to signing out (either button, an expired session, signing in
/// as someone else) goes through Supabase's auth stream, so cleanup lives
/// here instead of in each button. When the user changes it:
///  * wipes this device's copies of the previous account's data
///    (profile cache, drafts, activity log, predictions, bill items),
///  * resets in-memory caches and restarts realtime for the new session,
///  * tells providers through [userChanged] so they drop their lists.
///
/// Two things are deliberately kept: the offline queue (each item is tagged
/// with its owner and only syncs for that account, so nothing unsynced is
/// lost) and name-only friend data left by older versions (keyed by friend
/// ids of one account; [LocalFriendDataUpload] moves it online the next time
/// that account signs in).
class SessionService {
  SessionService._();

  static final SessionService instance = SessionService._();

  /// Local-storage keys holding one account's data.
  static const List<String> _userScopedKeys = [
    'user_profile_data',
    'user_profile_last_fetched',
    'shaire_expense_draft',
    'shaire_activity_logs_v1',
    'hiddenActivityIds',
    'cached_predictions',
    'predictions_last_fetch',
  ];
  static const List<String> _userScopedPrefixes = ['shaire_expense_items_'];

  final StreamController<String?> _userChanged =
      StreamController<String?>.broadcast();

  /// Emits the new user id (null when signed out) after cleanup is done.
  Stream<String?> get userChanged => _userChanged.stream;

  StreamSubscription<AuthState>? _sub;
  String? _userId;
  bool _started = false;

  String? get currentUserId => _userId;

  void start() {
    if (_started) return;
    _started = true;
    final auth = Supabase.instance.client.auth;
    _userId = auth.currentUser?.id;
    if (_userId != null) unawaited(LocalFriendDataUpload.uploadAll());
    _sub = auth.onAuthStateChange.listen((state) {
      if (state.session != null) {
        unawaited(WidgetSyncService.instance.syncPopupAuthSession(state.session!));
      }
      final newId = state.session?.user.id;
      if (newId == _userId) return;
      final previous = _userId;
      _userId = newId;
      _handleUserChange(previous, newId);
    }, onError: (Object e) {
      LoggerService.warning('Auth state stream error: $e');
    });
  }

  /// Signs out. All cleanup happens in the auth listener.
  Future<void> signOut() async {
    await Supabase.instance.client.auth.signOut();
    // Also clean up immediately in case the stream event is delayed.
    if (_userId != null) {
      final previous = _userId;
      _userId = null;
      await _handleUserChange(previous, null);
    }
  }

  Future<void> _handleUserChange(String? previous, String? next) async {
    LoggerService.info('Signed-in account changed; clearing local data.');
    DataCache.instance.reset();
    BalanceService.instance.reset();
    QuickAccessService.instance.clearMemory();
    if (next == null) {
      unawaited(WidgetSyncService.instance.clearOnSignOut());
    }
    if (previous != null) await clearUserScopedStorage();

    await RealtimeService.instance.stop();
    if (next != null) RealtimeService.instance.start();

    await OfflineQueueService.instance.refreshPendingCount();
    if (next != null) {
      unawaited(OfflineQueueService.instance.flush());
      unawaited(LocalFriendDataUpload.uploadAll());
    }

    if (!_userChanged.isClosed) _userChanged.add(next);
  }

  /// Removes the previous account's cached data from this device.
  static Future<void> clearUserScopedStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().toList()) {
        if (_userScopedKeys.contains(key) ||
            _userScopedPrefixes.any(key.startsWith)) {
          await prefs.remove(key);
        }
      }
    } catch (e) {
      LoggerService.warning('Could not clear local account data: $e');
    }
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    await _userChanged.close();
  }
}
