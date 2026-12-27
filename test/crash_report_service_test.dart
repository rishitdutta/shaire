import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shaire/services/crash_report_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('beginCriticalAction persists and endCriticalAction clears marker',
      () async {
    await CrashReportService.instance.beginCriticalAction(
      'camera_picker',
      meta: {'source': 'camera'},
    );
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(CrashReportService.pendingActionKey);
    expect(raw, isNotNull);
    final decoded = jsonDecode(raw!) as Map<String, dynamic>;
    expect(decoded['action'], 'camera_picker');
    expect(decoded['meta'], {'source': 'camera'});

    await CrashReportService.instance.endCriticalAction('camera_picker');
    expect(prefs.getString(CrashReportService.pendingActionKey), isNull);
  });

  test('recordUncaughtError persists bounded queue of crash reports', () async {
    for (var i = 0; i < 7; i++) {
      await CrashReportService.instance.recordUncaughtError(
        StateError('boom $i'),
        StackTrace.current,
        source: 'flutter_error',
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(CrashReportService.pendingReportsKey);
    expect(raw, isNotNull);
    final reports = jsonDecode(raw!) as List<dynamic>;
    expect(reports.length, 5);
    final last = Map<String, dynamic>.from(reports.last as Map);
    final msg = CrashReportService.formatReportMessage(last);
    expect(msg, contains('StateError'));
    expect(msg, contains('boom 6'));
  });

  test('formatReportMessage and formatReportLogs include Android exit metadata',
      () {
    final report = <String, dynamic>{
      'captured_at': '2026-12-27T11:00:00Z',
      'source': 'android_exit_info',
      'reason': 'REASON_LOW_MEMORY',
      'details': {
        'device': 'OnePlus CPH2585 · Android 14 (API 34)',
        'exit_info': {
          'reason': 'REASON_LOW_MEMORY',
          'description': 'lmkd killed process',
          'pssKb': 184320,
          'rssKb': 312450,
          'trace': 'native trace line 1',
        },
        'unfinished_action': {'action': 'camera_picker'},
      },
      'logs': '[2026-12-27T10:59:50Z] [INFO] Starting critical action: camera_picker',
    };

    final message = CrashReportService.formatReportMessage(report);
    expect(message, contains('REASON_LOW_MEMORY'));
    expect(message, contains('OnePlus CPH2585'));
    expect(message, contains('lmkd killed process'));
    expect(message, contains('PSS=184320KB'));

    final logs = CrashReportService.formatReportLogs(report);
    expect(logs, contains('native trace line 1'));
    expect(logs, contains('camera_picker'));
    expect(logs, contains('Previous Session Logs'));
  });
}
