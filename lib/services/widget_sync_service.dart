import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../database/group_event.dart';
import '../providers/currency_provider.dart';
import '../theme/theme.dart';
import 'env_config.dart';
import 'logger_service.dart';
import 'quick_tags_service.dart';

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
  final int avatarBgLight;
  final int avatarFgLight;
  final int avatarBgDark;
  final int avatarFgDark;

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
    required this.avatarBgLight,
    required this.avatarFgLight,
    required this.avatarBgDark,
    required this.avatarFgDark,
  });

  factory PinnedWidgetFriend.fromFriendMap(
    Map<String, dynamic> f,
    String fallbackCurrencyCode,
  ) {
    final id = f['id'].toString();
    final name = (f['full_name'] ?? f['username'] ?? f['name'] ?? 'Friend')
        .toString()
        .trim();
    final parts = name.split(RegExp(r'\s+'));
    final firstName =
        parts.isNotEmpty && parts.first.isNotEmpty ? parts.first : 'Friend';
    final initials = WidgetSyncService._initials(name);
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

    final lightPair = AppPalette.avatarColorsFor(id, Brightness.light);
    final darkPair = AppPalette.avatarColorsFor(id, Brightness.dark);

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
      avatarBgLight: lightPair.background.toARGB32(),
      avatarFgLight: lightPair.foreground.toARGB32(),
      avatarBgDark: darkPair.background.toARGB32(),
      avatarFgDark: darkPair.foreground.toARGB32(),
    );
  }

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
        'balanceDirection': netBalance > 0.01
            ? 'positive'
            : (netBalance < -0.01 ? 'negative' : 'zero'),
        'avatarBgLight': avatarBgLight,
        'avatarFgLight': avatarFgLight,
        'avatarBgDark': avatarBgDark,
        'avatarFgDark': avatarFgDark,
      };
}

/// Syncs lightweight balance, quick access, personal spending, popup auth
/// session, and selected-friends snapshots to native home screen widgets.
class WidgetSyncService {
  WidgetSyncService._();

  static final WidgetSyncService instance = WidgetSyncService._();

  static const String iosAppGroupId = 'group.com.example.shaire';
  static const String androidAddExpenseProvider = 'AddExpenseWidgetProvider';
  static const String androidQuickFriendsProvider =
      'QuickFriendsWidgetProvider';
  static const String androidQuickAccessProvider = 'QuickAccessWidgetProvider';
  static const String androidPersonalExpenseProvider =
      'PersonalExpenseWidgetProvider';
  static const String iosAddExpenseWidget = 'ShaireAddExpenseWidget';
  static const String iosQuickFriendsWidget = 'ShaireQuickFriendsWidget';
  static const String iosQuickAccessWidget = 'ShaireQuickAccessWidget';
  static const String iosPersonalExpenseWidget =
      'ShairePersonalExpenseWidget';
  static const int maxPinnedFriends = 4;

  static const String _pinnedIdsPrefix = 'widget_pinned_friend_ids_';

  // Cached latest snapshot parts so updating any slice keeps others intact.
  double _lastYouGet = 0.0;
  double _lastYouOwe = 0.0;
  String _lastCurrencyCode = 'INR';
  double _lastPersonalMonthTotal = 0.0;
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
      final session = Supabase.instance.client.auth.currentSession;
      if (session != null) {
        await syncPopupAuthSession(session);
      }
      final tags = await QuickTagsService.getTags();
      await syncQuickTags(tags);
    } catch (e) {
      LoggerService.warning('WidgetSyncService init skipped: $e');
    }
  }

  /// Syncs public Supabase config + the active session tokens so native quick
  /// expense popups can submit directly without launching the full Flutter app.
  Future<void> syncPopupAuthSession(Session session) async {
    if (!_supportsHomeWidget) return;
    try {
      final user = session.user;
      final metaName = (user.userMetadata?['full_name'] ??
              user.userMetadata?['name'] ??
              user.email?.split('@').first ??
              'You')
          .toString()
          .trim();

      await Future.wait([
        HomeWidget.saveWidgetData<bool>('shaire_signed_in', true),
        HomeWidget.saveWidgetData<String>(
            'shaire_supabase_url', EnvConfig.supabaseUrl),
        HomeWidget.saveWidgetData<String>(
            'shaire_supabase_anon_key', EnvConfig.supabaseAnonKey),
        HomeWidget.saveWidgetData<String>('shaire_user_id', user.id),
        HomeWidget.saveWidgetData<String>('shaire_user_name', metaName),
        HomeWidget.saveWidgetData<String>(
            'shaire_access_token', session.accessToken),
        HomeWidget.saveWidgetData<String>(
            'shaire_refresh_token', session.refreshToken ?? ''),
        HomeWidget.saveWidgetData<int>(
            'shaire_expires_at', session.expiresAt ?? 0),
      ]);
    } catch (e) {
      LoggerService.warning('WidgetSyncService.syncPopupAuthSession failed: $e');
    }
  }

  Future<void> syncQuickTags(List<String> tags) async {
    if (!_supportsHomeWidget) return;
    try {
      await HomeWidget.saveWidgetData<String>(
        'shaire_quick_tags_json',
        jsonEncode(tags),
      );
      await _updatePersonalExpenseWidget();
    } catch (e) {
      LoggerService.warning('WidgetSyncService.syncQuickTags failed: $e');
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
        HomeWidget.saveWidgetData<bool>(
            'shaire_signed_in', _currentUserId != null),
        HomeWidget.saveWidgetData<String>('shaire_currency_code', currencyCode),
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

  Future<void> syncPersonalSpend({
    required double monthTotal,
    required String currencyCode,
  }) async {
    _lastPersonalMonthTotal = monthTotal;
    _lastCurrencyCode = currencyCode;
    if (!_supportsHomeWidget) return;

    try {
      final symbol = CurrencyProvider.symbolFor(currencyCode);
      await Future.wait([
        HomeWidget.saveWidgetData<bool>(
            'shaire_signed_in', _currentUserId != null),
        HomeWidget.saveWidgetData<String>('shaire_currency_code', currencyCode),
        HomeWidget.saveWidgetData<String>('shaire_currency_symbol', symbol),
        HomeWidget.saveWidgetData<String>(
          'shaire_personal_month_total',
          CurrencyProvider.formatAmountIn(monthTotal, currencyCode),
        ),
      ]);
      await _updatePersonalExpenseWidget();
    } catch (e) {
      LoggerService.warning('WidgetSyncService.syncPersonalSpend failed: $e');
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
    if (chosen.isEmpty) {
      chosen.addAll(friends.take(maxPinnedFriends));
    }

    return chosen
        .take(maxPinnedFriends)
        .map((f) => PinnedWidgetFriend.fromFriendMap(f, fallbackCurrencyCode))
        .toList();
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

  /// Syncs the Quick Access strip (ongoing/upcoming event, top accessed group,
  /// and top 2 accessed friends with balances and profile colors) to the
  /// Quick Access home screen widget.
  Future<void> syncQuickAccess({
    required GroupEvent? ongoingEvent,
    required int liveEventCount,
    required Map<String, dynamic>? topGroup,
    required List<Map<String, dynamic>> topFriends,
    required Map<String, Map<String, double>> friendBalances,
    required String Function(String friendId) friendBalanceCurrency,
    required String fallbackCurrencyCode,
  }) async {
    if (!_supportsHomeWidget) return;
    try {
      final Map<String, dynamic>? eventPayload;
      if (ongoingEvent != null) {
        final isLive = liveEventCount > 0;
        eventPayload = {
          'id': ongoingEvent.id,
          'groupId': ongoingEvent.groupId,
          'name': ongoingEvent.name,
          'emoji': ongoingEvent.emoji?.trim() ?? '',
          'isLive': isLive,
          'badge': isLive
              ? (liveEventCount > 1 ? 'LIVE +${liveEventCount - 1}' : 'LIVE')
              : 'SOON',
          'subtitle': '${ongoingEvent.members.length} going',
        };
      } else {
        eventPayload = null;
      }

      final Map<String, dynamic>? groupPayload;
      if (topGroup != null && topGroup['id'] != null) {
        groupPayload = {
          'id': topGroup['id'],
          'name': (topGroup['name'] ?? 'Group').toString(),
          'memberCount': topGroup['member_count'] ?? 0,
        };
      } else {
        groupPayload = null;
      }

      final qaFriends = topFriends.take(2).map((f) {
        final fid = f['id'].toString();
        final bal = friendBalances[fid];
        final net = (bal?['youAreOwed'] ?? 0.0) - (bal?['youOwe'] ?? 0.0);
        final cur = friendBalanceCurrency(fid);
        return PinnedWidgetFriend.fromFriendMap(
          {
            ...f,
            'net_balance': net,
            'balance_currency': cur,
          },
          fallbackCurrencyCode,
        ).toJson();
      }).toList();

      await Future.wait([
        HomeWidget.saveWidgetData<bool>(
            'shaire_signed_in', _currentUserId != null),
        HomeWidget.saveWidgetData<String>(
          'shaire_qa_event_json',
          eventPayload == null ? '' : jsonEncode(eventPayload),
        ),
        HomeWidget.saveWidgetData<String>(
          'shaire_qa_group_json',
          groupPayload == null ? '' : jsonEncode(groupPayload),
        ),
        HomeWidget.saveWidgetData<String>(
          'shaire_qa_friends_json',
          jsonEncode(qaFriends),
        ),
      ]);
      await _updateQuickAccessWidget();
    } catch (e) {
      LoggerService.warning('WidgetSyncService.syncQuickAccess failed: $e');
    }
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

  /// Checks whether the native popup recorded an online expense while the main
  /// app was closed/backgrounded, and resets the flag.
  Future<bool> consumeAppRefreshFlag() async {
    if (!_supportsHomeWidget) return false;
    try {
      final flag =
          (await HomeWidget.getWidgetData<bool>('shaire_needs_app_refresh')) ??
              false;
      if (flag) {
        await HomeWidget.saveWidgetData<bool>(
            'shaire_needs_app_refresh', false);
      }
      return flag;
    } catch (_) {
      return false;
    }
  }

  Future<void> clearOnSignOut() async {
    _lastYouGet = 0.0;
    _lastYouOwe = 0.0;
    _lastPersonalMonthTotal = 0.0;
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
        HomeWidget.saveWidgetData<String>('shaire_personal_month_total', ''),
        HomeWidget.saveWidgetData<String>('shaire_pinned_friends_json', '[]'),
        HomeWidget.saveWidgetData<String>('shaire_qa_event_json', ''),
        HomeWidget.saveWidgetData<String>('shaire_qa_group_json', ''),
        HomeWidget.saveWidgetData<String>('shaire_qa_friends_json', '[]'),
        HomeWidget.saveWidgetData<String>('shaire_live_event_id', ''),
        HomeWidget.saveWidgetData<String>('shaire_live_event_group_id', ''),
        HomeWidget.saveWidgetData<String>('shaire_live_event_label', ''),
        HomeWidget.saveWidgetData<String>('shaire_live_event_currency', ''),
        HomeWidget.saveWidgetData<String>('shaire_user_id', ''),
        HomeWidget.saveWidgetData<String>('shaire_user_name', ''),
        HomeWidget.saveWidgetData<String>('shaire_access_token', ''),
        HomeWidget.saveWidgetData<String>('shaire_refresh_token', ''),
        HomeWidget.saveWidgetData<int>('shaire_expires_at', 0),
        HomeWidget.saveWidgetData<String>('shaire_native_popup_queue', '[]'),
      ]);
      await Future.wait([
        _updateAddExpenseWidget(),
        _updateQuickFriendsWidget(),
        _updateQuickAccessWidget(),
        _updatePersonalExpenseWidget(),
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
    await syncPersonalSpend(
      monthTotal: _lastPersonalMonthTotal,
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

  Future<void> _updateQuickAccessWidget() async {
    await HomeWidget.updateWidget(
      androidName: androidQuickAccessProvider,
      iOSName: iosQuickAccessWidget,
    );
  }

  Future<void> _updatePersonalExpenseWidget() async {
    await HomeWidget.updateWidget(
      androidName: androidPersonalExpenseProvider,
      iOSName: iosPersonalExpenseWidget,
    );
  }

  static String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }
}
