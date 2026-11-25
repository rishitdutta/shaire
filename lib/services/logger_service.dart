import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';

class AppLogEntry {
  final DateTime timestamp;
  final String level;
  final String message;
  final String? error;

  const AppLogEntry({
    required this.timestamp,
    required this.level,
    required this.message,
    this.error,
  });
}

class LoggerService {
  static const int _maxEntries = 500;
  static final ValueNotifier<List<AppLogEntry>> entriesNotifier =
      ValueNotifier<List<AppLogEntry>>([]);

  static final Logger _logger = Logger(
    printer: PrettyPrinter(
      methodCount: 2,
      errorMethodCount: 8,
      lineLength: 120,
      colors: true,
      printEmojis: true,
      dateTimeFormat: DateTimeFormat.onlyTimeAndSinceStart,
    ),
  );

  static Logger get logger => _logger;

  static List<AppLogEntry> get entries => entriesNotifier.value;

  static void _record(String level, dynamic message, [dynamic error]) {
    final entry = AppLogEntry(
      timestamp: DateTime.now(),
      level: level,
      message: message?.toString() ?? '',
      error: error?.toString(),
    );
    final updated = [entry, ...entriesNotifier.value];
    if (updated.length > _maxEntries) {
      updated.removeRange(_maxEntries, updated.length);
    }
    entriesNotifier.value = updated;
  }

  static void clearLogs() {
    entriesNotifier.value = [];
  }

  static String exportAsText() {
    return entriesNotifier.value
        .map((e) =>
            '[${e.timestamp.toIso8601String()}] [${e.level}] ${e.message}${e.error != null ? ' | ${e.error}' : ''}')
        .join('\n');
  }

  static void debug(dynamic message, [dynamic error, StackTrace? stackTrace]) {
    _record('DEBUG', message, error);
    if (error != null) {
      _logger.d(message, error: error, stackTrace: stackTrace);
    } else {
      _logger.d(message);
    }
  }

  static void info(dynamic message, [dynamic error, StackTrace? stackTrace]) {
    _record('INFO', message, error);
    if (error != null) {
      _logger.i(message, error: error, stackTrace: stackTrace);
    } else {
      _logger.i(message);
    }
  }

  static void warning(dynamic message,
      [dynamic error, StackTrace? stackTrace]) {
    _record('WARN', message, error);
    if (error != null) {
      _logger.w(message, error: error, stackTrace: stackTrace);
    } else {
      _logger.w(message);
    }
  }

  static void error(dynamic message, [dynamic error, StackTrace? stackTrace]) {
    _record('ERROR', message, error);
    if (error != null) {
      _logger.e(message, error: error, stackTrace: stackTrace);
    } else {
      _logger.e(message);
    }
  }

  static void verbose(dynamic message,
      [dynamic error, StackTrace? stackTrace]) {
    _record('TRACE', message, error);
    if (error != null) {
      _logger.t(message, error: error, stackTrace: stackTrace);
    } else {
      _logger.t(message);
    }
  }
}
