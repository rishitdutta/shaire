import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';

import 'logger_service.dart';

enum WidgetActionType {
  addExpense,
  quickExpense,
  personalExpense,
  configureWidgets,
  groupEvent,
  groupDetails,
}

class WidgetLaunchAction {
  final WidgetActionType type;
  final bool scanReceipt;
  final bool personal;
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
    this.personal = false,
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
          personal: uri.queryParameters['personal'] == 'true',
          groupId: gid,
          groupName: uri.queryParameters['groupName'],
          eventId: eid,
          eventName: uri.queryParameters['eventName'],
          eventCurrency: uri.queryParameters['eventCurrency'],
        );
      case 'personal-expense':
        return WidgetLaunchAction(
          type: WidgetActionType.personalExpense,
          personal: true,
          tag: uri.queryParameters['tag'],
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
        // Supports shaire://group/<id> and shaire://group/<id>/event/<id>
        final segments = uri.host == 'group'
            ? uri.pathSegments
            : (uri.pathSegments.length > 1 ? uri.pathSegments.sublist(1) : const <String>[]);
        if (segments.length == 1) {
          final gid = int.tryParse(segments[0]);
          if (gid != null && gid > 0) {
            return WidgetLaunchAction(
              type: WidgetActionType.groupDetails,
              groupId: gid,
            );
          }
        }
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
  static const MethodChannel _nativeLaunchChannel =
      MethodChannel('shaire/widget_launch');

  WidgetLaunchAction? _pendingAction;
  bool _pendingConfigureLaunch = false;
  void Function(WidgetLaunchAction action, {bool isConfigureLaunch})? _handler;
  StreamSubscription<Uri?>? _sub;
  bool _started = false;
  String? _lastHandledUri;
  DateTime? _lastHandledAt;

  bool get _supportsHomeWidget {
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isIOS;
  }

  Future<void> init() async {
    if (_started || !_supportsHomeWidget) return;
    _started = true;

    try {
      if (Platform.isAndroid) {
        _nativeLaunchChannel.setMethodCallHandler((call) async {
          if (call.method == 'onWidgetUri') {
            final raw = call.arguments as String?;
            if (raw != null && raw.isNotEmpty) {
              _enqueueFromUriString(raw);
            }
          }
        });

        final configId =
            await HomeWidget.initiallyLaunchedFromHomeWidgetConfigure();
        if (configId != null && configId.isNotEmpty) {
          _enqueue(
            const WidgetLaunchAction(type: WidgetActionType.configureWidgets),
            isConfigureLaunch: true,
          );
        }

        await _consumeNativePendingUri();
      }

      final initialUri = await HomeWidget.initiallyLaunchedFromHomeWidget();
      if (initialUri != null) {
        _enqueueFromUri(initialUri);
      }

      _sub = HomeWidget.widgetClicked.listen(
        (uri) {
          if (uri != null) {
            _enqueueFromUri(uri);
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

  Future<void> _consumeNativePendingUri() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final raw =
          await _nativeLaunchChannel.invokeMethod<String>('consumePendingUri');
      if (raw != null && raw.isNotEmpty) {
        _enqueueFromUriString(raw);
      }
    } catch (_) {}
  }

  void _enqueueFromUriString(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri != null) {
      _enqueueFromUri(uri);
    }
  }

  void _enqueueFromUri(Uri uri) {
    final raw = uri.toString();
    final now = DateTime.now();
    // Deduplicate when both MainActivity's native channel and HomeWidget emit
    // for the same launch intent.
    if (_lastHandledUri == raw &&
        _lastHandledAt != null &&
        now.difference(_lastHandledAt!) < const Duration(milliseconds: 1500)) {
      return;
    }
    final action = WidgetLaunchAction.parseUri(uri);
    if (action == null) return;
    _lastHandledUri = raw;
    _lastHandledAt = now;
    _enqueue(action);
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
      return;
    }
    // Safety net: on cold start, MainActivity may finish attaching after init()
    // ran before runApp(), so re-check native/plugin pending URI once MainScreen
    // is ready.
    if (_supportsHomeWidget) {
      unawaited(() async {
        await _consumeNativePendingUri();
        if (_pendingAction == null) {
          try {
            final initialUri =
                await HomeWidget.initiallyLaunchedFromHomeWidget();
            if (initialUri != null) {
              _enqueueFromUri(initialUri);
            }
          } catch (_) {}
        }
      }());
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
