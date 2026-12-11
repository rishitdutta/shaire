import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../providers/currency_provider.dart';
import 'logger_service.dart';

class PinnedWidgetFriend {
  final String id;
  final String name;
  final String firstName;
  final String initials;
  final bool isCustom;
  final String? linkedUserId;
  final double netBalance;
  final String balanceCurrency;
  final String formattedBalance;

  const PinnedWidgetFriend({
    required this.id,
    required this.name,
    required this.firstName,
    required this.initials,
    required this.isCustom,
    required this.linkedUserId,
    required this.netBalance,
    required this.balanceCurrency,
    required this.formattedBalance,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'firstName': firstName,
        'initials': initials,
        'isCustom': isCustom,
        'linkedUserId': linkedUserId ?? '',
        'netBalance': netBalance,
        'balanceCurrency': balanceCurrency,
        'formattedBalance': formattedBalance,
        'balanceDirection':
            netBalance > 0.01 ? 'positive' : (netBalance < -0.01 ? 'negative' : 'zero'),
      };
}

/// Syncs lightweight balance & selected-friends snapshots to native home
/// screen widgets (Android AppWidgets and iOS WidgetKit via App Groups).
class WidgetSyncService {
  WidgetSyncService._();

  static final WidgetSyncService instance = WidgetSyncService._();

  static const String iosAppGroupId = 'group.com.example.shaire';
  static const String androidAddExpenseProvider = 'AddExpenseWidgetProvider';
  static const String androidQuickFriendsProvider =
      'QuickFriendsWidgetProvider';
  static const String iosAddExpenseWidget = 'ShaireAddExpenseWidget';
  static const String iosQuickFriendsWidget = 'ShaireQuickFriendsWidget';
  static const int maxPinnedFriends = 4;

  static const String _pinnedIdsPrefix = 'widget_pinned_friend_ids_';

  // Cached latest snapshot parts so updating either balances or friends
  // keeps the other intact.
  double _lastYouGet = 0.0;
  double _lastYouOwe = 0.0;
  String _lastCurrencyCode = 'INR';
  List<Map<String, dynamic>> _lastFriends = const [];
  int? _liveEventId;
  int? _liveEventGroupId;
  String? _liveEventLabel;
  String? _liveEventCurrency;

  bool get _supportsHomeWidget {
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isIOS;
  }

  String? get _currentUserId {
    try {
      return Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  String _pinnedKey(String? uid) =>
      uid == null ? '${_pinnedIdsPrefix}anon' : '$_pinnedIdsPrefix$uid';

  Future<void> init() async {
    if (!_supportsHomeWidget) return;
    try {
      if (Platform.isIOS) {
        await HomeWidget.setAppGroupId(iosAppGroupId);
      }
    } catch (e) {
      LoggerService.warning('WidgetSyncService init skipped: $e');
    }
  }

  Future<List<String>> getPinnedFriendIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_pinnedKey(_currentUserId));
    return list ?? <String>[];
  }

  Future<void> setPinnedFriendIds(List<String> friendIds) async {
    final trimmed = friendIds.take(maxPinnedFriends).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_pinnedKey(_currentUserId), trimmed);
    if (_lastFriends.isNotEmpty) {
      await syncFriends(_lastFriends, _lastCurrencyCode);
    } else {
      await _pushPinnedFriendsPayload(const []);
    }
  }

  Future<void> syncBalances({
    required double youGet,
    required double youOwe,
    required String currencyCode,
  }) async {
    _lastYouGet = youGet;
    _lastYouOwe = youOwe;
    _lastCurrencyCode = currencyCode;
    if (!_supportsHomeWidget) return;

    try {
      final symbol = CurrencyProvider.symbolFor(currencyCode);
      final net = youGet - youOwe;
      final netSummary = net.abs() < 0.01
          ? 'All settled'
          : (net > 0
              ? '+${CurrencyProvider.formatAmountIn(net, currencyCode)}'
              : '-${CurrencyProvider.formatAmountIn(net.abs(), currencyCode)}');

      await Future.wait([
        HomeWidget.saveWidgetData<bool>('shaire_signed_in', _currentUserId != null),
        HomeWidget.saveWidgetData<String>('shaire_currency_symbol', symbol),
        HomeWidget.saveWidgetData<String>(
          'shaire_you_get',
          CurrencyProvider.formatAmountIn(youGet, currencyCode),
        ),
        HomeWidget.saveWidgetData<String>(
          'shaire_you_owe',
          CurrencyProvider.formatAmountIn(youOwe, currencyCode),
        ),
        HomeWidget.saveWidgetData<String>('shaire_net_summary', netSummary),
      ]);
      await _updateAddExpenseWidget();
    } catch (e) {
      LoggerService.warning('WidgetSyncService.syncBalances failed: $e');
    }
  }

  Future<void> syncFriends(
    List<Map<String, dynamic>> friends,
    String fallbackCurrencyCode,
  ) async {
    _lastFriends = List<Map<String, dynamic>>.from(friends);
    _lastCurrencyCode = fallbackCurrencyCode;
    if (!_supportsHomeWidget) return;

    try {
      final pinnedIds = await getPinnedFriendIds();
      final selected = _resolvePinnedFriends(
        friends: friends,
        pinnedIds: pinnedIds,
        fallbackCurrencyCode: fallbackCurrencyCode,
      );
      await _pushPinnedFriendsPayload(selected);
    } catch (e) {
      LoggerService.warning('WidgetSyncService.syncFriends failed: $e');
    }
  }

  List<PinnedWidgetFriend> _resolvePinnedFriends({
    required List<Map<String, dynamic>> friends,
    required List<String> pinnedIds,
    required String fallbackCurrencyCode,
  }) {
    final byId = <String, Map<String, dynamic>>{};
    for (final f in friends) {
      final id = f['id']?.toString();
      if (id != null && id.isNotEmpty) {
        byId[id] = f;
      }
    }

    final chosen = <Map<String, dynamic>>[];
    if (pinnedIds.isNotEmpty) {
      for (final id in pinnedIds) {
        final match = byId[id];
        if (match != null) chosen.add(match);
      }
    }
    // If the user has not explicitly pinned friends yet, show up to 4 top friends
    // so the widget is immediately useful out of the box.
    if (chosen.isEmpty) {
      chosen.addAll(friends.take(maxPinnedFriends));
    }

    return chosen.take(maxPinnedFriends).map((f) {
      final id = f['id'].toString();
      final name = (f['full_name'] ?? f['username'] ?? f['name'] ?? 'Friend')
          .toString()
          .trim();
      final parts = name.split(RegExp(r'\s+'));
      final firstName =
          parts.isNotEmpty && parts.first.isNotEmpty ? parts.first : 'Friend';
      final initials = _initials(name);
      final isCustom = f['is_custom'] == true || f['username'] == null;
      final linkedUserId = f['linked_user_id']?.toString();
      final netBalance = (f['net_balance'] as num?)?.toDouble() ?? 0.0;
      final balCurrency =
          (f['balance_currency']?.toString().isNotEmpty == true)
              ? f['balance_currency'].toString()
              : fallbackCurrencyCode;
      final formattedBalance = netBalance.abs() < 0.01
          ? 'Settled'
          : (netBalance > 0
              ? '+${CurrencyProvider.formatAmountIn(netBalance, balCurrency)}'
              : '-${CurrencyProvider.formatAmountIn(netBalance.abs(), balCurrency)}');

      return PinnedWidgetFriend(
        id: id,
        name: name,
        firstName: firstName,
        initials: initials,
        isCustom: isCustom,
        linkedUserId: linkedUserId,
        netBalance: netBalance,
        balanceCurrency: balCurrency,
        formattedBalance: formattedBalance,
      );
    }).toList();
  }

  Future<void> _pushPinnedFriendsPayload(
      List<PinnedWidgetFriend> selected) async {
    final jsonStr = jsonEncode(selected.map((e) => e.toJson()).toList());
    await HomeWidget.saveWidgetData<bool>(
        'shaire_signed_in', _currentUserId != null);
    await HomeWidget.saveWidgetData<String>(
        'shaire_pinned_friends_json', jsonStr);
    await _updateQuickFriendsWidget();
  }

  /// Syncs the user's active live event (if any) so home screen widgets can
  /// open Add Expense pre-tagged to that trip or event.
  Future<void> syncLiveEvent({
    int? eventId,
    int? groupId,
    String? eventLabel,
    String? currency,
  }) async {
    _liveEventId = eventId;
    _liveEventGroupId = groupId;
    _liveEventLabel = eventLabel;
    _liveEventCurrency = currency;
    if (!_supportsHomeWidget) return;

    try {
      await Future.wait([
        HomeWidget.saveWidgetData<String>(
            'shaire_live_event_id', eventId?.toString() ?? ''),
        HomeWidget.saveWidgetData<String>(
            'shaire_live_event_group_id', groupId?.toString() ?? ''),
        HomeWidget.saveWidgetData<String>(
            'shaire_live_event_label', eventLabel ?? ''),
        HomeWidget.saveWidgetData<String>(
            'shaire_live_event_currency', currency ?? ''),
      ]);
      await _updateAddExpenseWidget();
    } catch (e) {
      LoggerService.warning('WidgetSyncService.syncLiveEvent failed: $e');
    }
  }

  Future<void> clearOnSignOut() async {
    _lastYouGet = 0.0;
    _lastYouOwe = 0.0;
    _lastFriends = const [];
    _liveEventId = null;
    _liveEventGroupId = null;
    _liveEventLabel = null;
    _liveEventCurrency = null;
    if (!_supportsHomeWidget) return;
    try {
      await Future.wait([
        HomeWidget.saveWidgetData<bool>('shaire_signed_in', false),
        HomeWidget.saveWidgetData<String>('shaire_you_get', ''),
        HomeWidget.saveWidgetData<String>('shaire_you_owe', ''),
        HomeWidget.saveWidgetData<String>('shaire_net_summary', ''),
        HomeWidget.saveWidgetData<String>('shaire_pinned_friends_json', '[]'),
        HomeWidget.saveWidgetData<String>('shaire_live_event_id', ''),
        HomeWidget.saveWidgetData<String>('shaire_live_event_group_id', ''),
        HomeWidget.saveWidgetData<String>('shaire_live_event_label', ''),
        HomeWidget.saveWidgetData<String>('shaire_live_event_currency', ''),
      ]);
      await Future.wait([
        _updateAddExpenseWidget(),
        _updateQuickFriendsWidget(),
      ]);
    } catch (e) {
      LoggerService.warning('WidgetSyncService.clearOnSignOut failed: $e');
    }
  }

  Future<void> refreshAll() async {
    await syncBalances(
      youGet: _lastYouGet,
      youOwe: _lastYouOwe,
      currencyCode: _lastCurrencyCode,
    );
    await syncFriends(_lastFriends, _lastCurrencyCode);
    await syncLiveEvent(
      eventId: _liveEventId,
      groupId: _liveEventGroupId,
      eventLabel: _liveEventLabel,
      currency: _liveEventCurrency,
    );
  }

  Future<void> _updateAddExpenseWidget() async {
    await HomeWidget.updateWidget(
      androidName: androidAddExpenseProvider,
      iOSName: iosAddExpenseWidget,
    );
  }

  Future<void> _updateQuickFriendsWidget() async {
    await HomeWidget.updateWidget(
      androidName: androidQuickFriendsProvider,
      iOSName: iosQuickFriendsWidget,
    );
  }

  static String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }
}
