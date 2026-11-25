import 'package:flutter/services.dart' show rootBundle;

/// Loads environment variables from compile-time `--dart-define` /
/// `--dart-define-from-file=.env` first, falling back to the bundled `.env`
/// asset so plain `flutter run` / `flutter build` works without extra flags.
class EnvConfig {
  EnvConfig._();

  static const String _defineSupabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
  );
  static const String _defineSupabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
  );
  static const String _defineGeminiApiKey = String.fromEnvironment(
    'GEMINI_API_KEY',
  );

  static const String _defaultSupabaseUrl =
      'https://jdopfszmrrcdghgaowme.supabase.co';

  static final Map<String, String> _env = {};

  static Future<void> load() async {
    try {
      final raw = await rootBundle.loadString('.env');
      for (final line in raw.split(RegExp(r'\r?\n'))) {
        final trimmed = line.trim();
        if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
        final eqIdx = trimmed.indexOf('=');
        if (eqIdx <= 0) continue;
        final key = trimmed.substring(0, eqIdx).trim();
        var value = trimmed.substring(eqIdx + 1).trim();
        if ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'"))) {
          if (value.length >= 2) {
            value = value.substring(1, value.length - 1);
          }
        }
        _env[key] = value;
      }
    } catch (_) {
      // No bundled .env asset; rely on --dart-define values.
    }
  }

  static String get supabaseUrl {
    if (_defineSupabaseUrl.isNotEmpty) return _defineSupabaseUrl;
    final fromFile = _env['SUPABASE_URL'];
    if (fromFile != null && fromFile.isNotEmpty) return fromFile;
    return _defaultSupabaseUrl;
  }

  static String get supabaseAnonKey {
    if (_defineSupabaseAnonKey.isNotEmpty) return _defineSupabaseAnonKey;
    return _env['SUPABASE_ANON_KEY'] ?? '';
  }

  static String get geminiApiKey {
    if (_defineGeminiApiKey.isNotEmpty) return _defineGeminiApiKey;
    return _env['GEMINI_API_KEY'] ?? '';
  }
}
