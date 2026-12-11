import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import 'logger_service.dart';

enum WidgetActionType {
  addExpense,
  quickExpense,
  configureWidgets,
  groupEvent,
}

class WidgetLaunchAction {
  final WidgetActionType type;
  final bool scanReceipt;
  final int? groupId;
  final String? groupName;
  final int? eventId;
  final String? eventName;
  final String? eventCurrency;
  final String? friendId;
  final String? friendName;
  final bool isCustom;
  final String? linkedUserId;
  final String? tag;

  const WidgetLaunchAction({
    required this.type,
    this.scanReceipt = false,
    this.groupId,
    this.groupName,
    this.eventId,
    this.eventName,
    this.eventCurrency,
    this.friendId,
    this.friendName,
    this.isCustom = false,
    this.linkedUserId,
    this.tag,
  });

  static WidgetLaunchAction? parseUri(Uri? uri) {
    if (uri == null) return null;
    if (uri.scheme != 'shaire' && uri.scheme != 'io.supabase.shaire') {
      return null;
    }

    final host = uri.host.isNotEmpty
        ? uri.host
        : (uri.pathSegments.isNotEmpty ? uri.pathSegments.first : '');

    switch (host) {
      case 'add-expense':
        final gid = int.tryParse(uri.queryParameters['groupId'] ?? '');
        final eid = int.tryParse(uri.queryParameters['eventId'] ?? '');
        return WidgetLaunchAction(
          type: WidgetActionType.addExpense,
          scanReceipt: uri.queryParameters['scan'] == 'true',
          groupId: gid,
          groupName: uri.queryParameters['groupName'],
          eventId: eid,
          eventName: uri.queryParameters['eventName'],
          eventCurrency: uri.queryParameters['eventCurrency'],
        );
      case 'quick-expense':
        final friendId = uri.queryParameters['friendId'];
        if (friendId == null || friendId.isEmpty) return null;
        return WidgetLaunchAction(
          type: WidgetActionType.quickExpense,
          friendId: friendId,
          friendName: uri.queryParameters['name'],
          isCustom: uri.queryParameters['isCustom'] == 'true',
          linkedUserId: uri.queryParameters['linkedUserId'],
          tag: uri.queryParameters['tag'],
        );
      case 'configure-widgets':
        return const WidgetLaunchAction(
          type: WidgetActionType.configureWidgets,
        );
      case 'group':
        // Supports shaire://group/<id>/event/<id> (and shaire:///group/<id>/event/<id>)
        final segments = uri.host == 'group'
            ? uri.pathSegments
            : (uri.pathSegments.length > 1 ? uri.pathSegments.sublist(1) : const <String>[]);
        if (segments.length >= 3 && segments[1] == 'event') {
          final gid = int.tryParse(segments[0]);
          final eid = int.tryParse(segments[2]);
          if (gid != null && gid > 0 && eid != null && eid > 0) {
            return WidgetLaunchAction(
              type: WidgetActionType.groupEvent,
              groupId: gid,
              eventId: eid,
            );
          }
        }
        return null;
      default:
        return null;
    }
  }
}

/// Captures cold-start and warm-start home screen widget taps (and Android
/// widget configuration launches) and dispatches them once the signed-in UI
/// shell is mounted.
class DeepLinkService {
  DeepLinkService._();

  static final DeepLinkService instance = DeepLinkService._();

  WidgetLaunchAction? _pendingAction;
  bool _pendingConfigureLaunch = false;
  void Function(WidgetLaunchAction action, {bool isConfigureLaunch})? _handler;
  StreamSubscription<Uri?>? _sub;
  bool _started = false;

  bool get _supportsHomeWidget {
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isIOS;
  }

  Future<void> init() async {
    if (_started || !_supportsHomeWidget) return;
    _started = true;

    try {
      if (Platform.isAndroid) {
        final configId =
            await HomeWidget.initiallyLaunchedFromHomeWidgetConfigure();
        if (configId != null && configId.isNotEmpty) {
          _enqueue(
            const WidgetLaunchAction(type: WidgetActionType.configureWidgets),
            isConfigureLaunch: true,
          );
        }
      }

      final initialUri = await HomeWidget.initiallyLaunchedFromHomeWidget();
      final initialAction = WidgetLaunchAction.parseUri(initialUri);
      if (initialAction != null) {
        _enqueue(initialAction);
      }

      _sub = HomeWidget.widgetClicked.listen(
        (uri) {
          final action = WidgetLaunchAction.parseUri(uri);
          if (action != null) {
            _enqueue(action);
          }
        },
        onError: (Object e) {
          LoggerService.warning('Widget click stream error: $e');
        },
      );
    } catch (e) {
      LoggerService.warning('DeepLinkService init failed: $e');
    }
  }

  void registerHandler(
    void Function(WidgetLaunchAction action, {bool isConfigureLaunch}) handler,
  ) {
    _handler = handler;
    if (_pendingAction != null) {
      final action = _pendingAction!;
      final isConfig = _pendingConfigureLaunch;
      _pendingAction = null;
      _pendingConfigureLaunch = false;
      handler(action, isConfigureLaunch: isConfig);
    }
  }

  void clearHandler() {
    _handler = null;
  }

  void _enqueue(WidgetLaunchAction action, {bool isConfigureLaunch = false}) {
    if (_handler != null) {
      _handler!(action, isConfigureLaunch: isConfigureLaunch);
    } else {
      _pendingAction = action;
      _pendingConfigureLaunch = isConfigureLaunch;
    }
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
    _handler = null;
    _started = false;
  }
}
