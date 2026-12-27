import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'feedback_service.dart';
import 'logger_service.dart';

/// Persists uncaught Dart/Flutter errors, unfinished critical actions (such as
/// launching the external Android camera for receipt scanning), and Android
/// `ApplicationExitInfo` crash/OOM/ANR records across restarts so they can be
/// submitted automatically on the next launch via [FeedbackService].
class CrashReportService {
  CrashReportService._();
  static final CrashReportService instance = CrashReportService._();

  static const MethodChannel _channel = MethodChannel('shaire/diagnostics');

  @visibleForTesting
  static const String pendingReportsKey = 'shaire_crash_pending_reports_v1';
  @visibleForTesting
  static const String breadcrumbsKey = 'shaire_crash_breadcrumbs_v1';
  @visibleForTesting
  static const String pendingActionKey = 'shaire_crash_pending_action_v1';

  static const int _maxPendingReports = 5;
  static const int _maxBreadcrumbEntries = 60;

  bool _initialized = false;
  bool _flushing = false;
  Timer? _breadcrumbTimer;
  String? _deviceSummary;
  VoidCallback? _logListener;

  String? get deviceSummary => _deviceSummary;

  /// Installs global error handlers, starts persisting rolling diagnostic logs,
  /// and captures any crash/OOM/unfinished-action left by the previous session.
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    _installErrorHandlers();
    _attachLogListener();

    final prefs = await SharedPreferences.getInstance();
    final previousBreadcrumbs = prefs.getString(breadcrumbsKey) ?? '';

    if (!kIsWeb && Platform.isAndroid) {
      await _loadDeviceInfo();
    }

    // 1. Capture Android historical exit reason (API 30+: CRASH, CRASH_NATIVE,
    //    LOW_MEMORY, ANR, etc.) before anything overwrites breadcrumbs.
    final exitInfo =
        (!kIsWeb && Platform.isAndroid) ? await _consumeLastAbnormalExit() : null;

    // 2. Capture any in-flight critical action left unfinished (e.g. camera
    //    picker killed the process before returning).
    final unfinishedAction = await _consumePendingAction(prefs);

    if (exitInfo != null || unfinishedAction != null) {
      final reason = exitInfo?['reason']?.toString() ??
          'INTERRUPTED_${(unfinishedAction?['action'] ?? 'ACTION').toString().toUpperCase()}';
      await _enqueueReport(
        prefs: prefs,
        source: exitInfo != null ? 'android_exit_info' : 'unfinished_action',
        reason: reason,
        details: {
          if (exitInfo != null) 'exit_info': exitInfo,
          if (unfinishedAction != null) 'unfinished_action': unfinishedAction,
          if (_deviceSummary != null) 'device': _deviceSummary,
        },
        logs: previousBreadcrumbs,
      );
      LoggerService.warning(
        'Captured crash/restart diagnostics from previous session ($reason)',
      );
    }

    // Persist current session start marker cleanly.
    await _persistBreadcrumbsNow(prefs);
  }

  void _installErrorHandlers() {
    final prevFlutterError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      if (prevFlutterError != null) {
        prevFlutterError(details);
      } else {
        FlutterError.presentError(details);
      }
      unawaited(recordUncaughtError(
        details.exception,
        details.stack,
        source: 'flutter_error',
      ));
    };

    final prevPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      unawaited(recordUncaughtError(
        error,
        stack,
        source: 'platform_error',
      ));
      if (prevPlatformError != null) {
        return prevPlatformError(error, stack);
      }
      return false;
    };
  }

  void _attachLogListener() {
    if (_logListener != null) return;
    _logListener = () {
      final entries = LoggerService.entries;
      if (entries.isEmpty) return;
      final newest = entries.first;
      // Flush immediately on warnings/errors; debounce routine debug/info logs.
      if (newest.level == 'ERROR' || newest.level == 'WARN') {
        _breadcrumbTimer?.cancel();
        unawaited(_persistBreadcrumbsNow());
      } else {
        _breadcrumbTimer?.cancel();
        _breadcrumbTimer = Timer(const Duration(seconds: 2), () {
          unawaited(_persistBreadcrumbsNow());
        });
      }
    };
    LoggerService.entriesNotifier.addListener(_logListener!);
  }

  Future<void> _loadDeviceInfo() async {
    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('getDeviceInfo');
      if (info == null) return;
      final mfg = (info['manufacturer'] ?? '').toString().trim();
      final model = (info['model'] ?? '').toString().trim();
      final ver = (info['androidVersion'] ?? '').toString().trim();
      final sdk = info['sdkInt'];
      final parts = [
        if (mfg.isNotEmpty || model.isNotEmpty) '$mfg $model'.trim(),
        if (ver.isNotEmpty) 'Android $ver${sdk != null ? ' (API $sdk)' : ''}',
      ];
      if (parts.isNotEmpty) {
        _deviceSummary = parts.join(' · ');
      }
    } catch (_) {
      // Optional native metadata.
    }
  }

  Future<Map<String, dynamic>?> _consumeLastAbnormalExit() async {
    try {
      final raw = await _channel
          .invokeMapMethod<String, dynamic>('consumeLastAbnormalExit');
      return raw;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _consumePendingAction(
      SharedPreferences prefs) async {
    final raw = prefs.getString(pendingActionKey);
    if (raw == null || raw.isEmpty) return null;
    await prefs.remove(pendingActionKey);
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// Marks the start of a risky native boundary (e.g. launching the external
  /// camera app) and synchronously persists current breadcrumbs so a sudden
  /// OOM/process kill leaves behind context for the next launch.
  Future<void> beginCriticalAction(
    String action, {
    Map<String, dynamic>? meta,
  }) async {
    try {
      LoggerService.info('Starting critical action: $action${meta != null ? ' $meta' : ''}');
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, dynamic>{
        'action': action,
        'started_at': DateTime.now().toUtc().toIso8601String(),
        if (meta != null) 'meta': meta,
      };
      await prefs.setString(pendingActionKey, jsonEncode(payload));
      await _persistBreadcrumbsNow(prefs);
    } catch (_) {}
  }

  /// Clears the critical action marker once the action finishes normally.
  Future<void> endCriticalAction(String action) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(pendingActionKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['action'] == action) {
        await prefs.remove(pendingActionKey);
      }
    } catch (_) {}
  }

  /// Records a lost-data recovery event (e.g. `image_picker.retrieveLostData`
  /// returned a photo after Android killed the app during camera capture).
  Future<void> recordRecoveredCameraPhoto({
    required String path,
    int? fileSizeBytes,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final prevLogs = prefs.getString(breadcrumbsKey) ??
          _formatCurrentBreadcrumbs();
      await _enqueueReport(
        prefs: prefs,
        source: 'camera_process_death_recovered',
        reason: 'CAMERA_PROCESS_DEATH_RECOVERED',
        details: {
          'recovered_file_bytes': fileSizeBytes,
          'file_ext': path.contains('.') ? path.split('.').last : null,
          if (_deviceSummary != null) 'device': _deviceSummary,
        },
        logs: prevLogs,
      );
    } catch (_) {}
  }

  /// Persists an uncaught Dart/Flutter error report for the next launch flush.
  Future<void> recordUncaughtError(
    Object error,
    StackTrace? stackTrace, {
    required String source,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final logs = _formatCurrentBreadcrumbs();
      await _enqueueReport(
        prefs: prefs,
        source: source,
        reason: error.runtimeType.toString(),
        details: {
          'error': error.toString(),
          if (stackTrace != null) 'stack': stackTrace.toString(),
          if (_deviceSummary != null) 'device': _deviceSummary,
        },
        logs: logs,
      );
    } catch (_) {}
  }

  Future<void> _persistBreadcrumbsNow([SharedPreferences? existingPrefs]) async {
    try {
      final prefs = existingPrefs ?? await SharedPreferences.getInstance();
      await prefs.setString(breadcrumbsKey, _formatCurrentBreadcrumbs());
    } catch (_) {}
  }

  static String _formatCurrentBreadcrumbs() {
    final entries = LoggerService.entries.take(_maxBreadcrumbEntries);
    return entries
        .map((e) =>
            '[${e.timestamp.toUtc().toIso8601String()}] [${e.level}] ${e.message}${e.error != null ? ' | ${e.error}' : ''}')
        .join('\n');
  }

  Future<void> _enqueueReport({
    required SharedPreferences prefs,
    required String source,
    required String reason,
    required Map<String, dynamic> details,
    required String logs,
  }) async {
    final existing = _readPendingReports(prefs);
    existing.add({
      'client_id': const Uuid().v4(),
      'captured_at': DateTime.now().toUtc().toIso8601String(),
      'source': source,
      'reason': reason,
      'details': details,
      'logs': logs,
    });
    if (existing.length > _maxPendingReports) {
      existing.removeRange(0, existing.length - _maxPendingReports);
    }
    await prefs.setString(pendingReportsKey, jsonEncode(existing));
  }

  static List<Map<String, dynamic>> _readPendingReports(SharedPreferences prefs) {
    final raw = prefs.getString(pendingReportsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  @visibleForTesting
  static String formatReportMessage(Map<String, dynamic> report) {
    final reason = report['reason']?.toString() ?? 'Unknown';
    final source = report['source']?.toString() ?? 'unknown';
    final details = report['details'] is Map
        ? Map<String, dynamic>.from(report['details'] as Map)
        : const <String, dynamic>{};
    final device = details['device']?.toString();
    final buf = StringBuffer('[Auto Crash Report] $reason ($source)');
    if (device != null && device.isNotEmpty) {
      buf.write(' · $device');
    }
    final err = details['error']?.toString();
    if (err != null && err.isNotEmpty) {
      buf.write('\n$err');
    }
    final exitInfo = details['exit_info'];
    if (exitInfo is Map) {
      final desc = exitInfo['description']?.toString();
      final pss = exitInfo['pssKb'];
      final rss = exitInfo['rssKb'];
      if (desc != null && desc.isNotEmpty) {
        buf.write('\nExit description: $desc');
      }
      if (pss != null || rss != null) {
        buf.write('\nMemory: PSS=${pss ?? '?'}KB, RSS=${rss ?? '?'}KB');
      }
    }
    return buf.toString();
  }

  @visibleForTesting
  static String formatReportLogs(Map<String, dynamic> report) {
    final details = report['details'] is Map
        ? Map<String, dynamic>.from(report['details'] as Map)
        : const <String, dynamic>{};
    final sections = <String>[
      'Captured at: ${report['captured_at'] ?? 'unknown'}',
      'Source: ${report['source'] ?? 'unknown'}',
      'Reason: ${report['reason'] ?? 'unknown'}',
      if (details['device'] != null) 'Device: ${details['device']}',
    ];
    final exitInfo = details['exit_info'];
    if (exitInfo is Map) {
      sections.add('--- Android Exit Info ---\n${jsonEncode(Map.of(exitInfo)..remove('trace'))}');
      final trace = exitInfo['trace']?.toString();
      if (trace != null && trace.trim().isNotEmpty) {
        sections.add('--- Native/ANR Trace ---\n${trace.trim()}');
      }
    }
    final unfinished = details['unfinished_action'];
    if (unfinished is Map) {
      sections.add('--- Unfinished Action ---\n${jsonEncode(unfinished)}');
    }
    final stack = details['stack']?.toString();
    if (stack != null && stack.trim().isNotEmpty) {
      sections.add('--- Dart Stack Trace ---\n${stack.trim()}');
    }
    final err = details['error']?.toString();
    if (err != null && err.trim().isNotEmpty) {
      sections.add('--- Error ---\n${err.trim()}');
    }
    final logs = report['logs']?.toString();
    if (logs != null && logs.trim().isNotEmpty) {
      sections.add('--- Previous Session Logs ---\n${logs.trim()}');
    }
    return sections.join('\n\n');
  }

  /// Sends any persisted crash reports via [FeedbackService] (which queues them
  /// offline if the network is down). Returns the number of reports sent or
  /// queued into [OfflineQueueService].
  Future<int> flushPendingReports({SupabaseClient? client}) async {
    if (_flushing) return 0;
    final supabase = client ?? Supabase.instance.client;
    if (supabase.auth.currentUser == null) return 0;

    _flushing = true;
    var handled = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      final reports = _readPendingReports(prefs);
      if (reports.isEmpty) return 0;

      final remaining = <Map<String, dynamic>>[];
      for (final report in reports) {
        try {
          await FeedbackService.submit(
            category: 'bug',
            message: formatReportMessage(report),
            includeLogs: true,
            logsOverride: formatReportLogs(report),
            clientId: report['client_id']?.toString(),
            client: supabase,
          );
          handled++;
        } catch (e) {
          LoggerService.warning('Failed to flush crash report: $e');
          remaining.add(report);
        }
      }
      if (remaining.isEmpty) {
        await prefs.remove(pendingReportsKey);
      } else {
        await prefs.setString(pendingReportsKey, jsonEncode(remaining));
      }
      return handled;
    } finally {
      _flushing = false;
    }
  }
}
