import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/expense_category.dart';
import 'expense_write_service.dart';
import 'logger_service.dart';

/// Reads receipts into structured bill data.
///
/// Scanning runs in the `scan-receipt` Supabase Edge Function
/// (`supabase/functions/scan-receipt`), which holds the Gemini API key as a
/// server-side secret. The app never ships that key. If the function is not
/// deployed, it falls back to the existing backend service.
class BillService {
  BillService({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;

  static const String _functionName = 'scan-receipt';
  static const String _fallbackBaseUrl = 'https://shaire-backend.vercel.app';

  Future<Map<String, dynamic>> extractBillInfo(File imageFile) async {
    try {
      final client = _client ?? Supabase.instance.client;
      LoggerService.info('Extracting bill via $_functionName edge function...');
      final bytes = await imageFile.readAsBytes();
      final res = await client.functions
          .invoke(_functionName, body: {
            'image': base64Encode(bytes),
            'mime_type': 'image/jpeg',
          })
          .timeout(const Duration(seconds: 60));
      final data = res.data;
      if (data is Map<String, dynamic>) {
        if (data.containsKey('error')) throw Exception(data['error']);
        return data;
      }
      if (data is String) {
        final parsed = jsonDecode(cleanJsonString(data));
        if (parsed is Map<String, dynamic>) return parsed;
      }
      throw Exception('Unexpected response from $_functionName');
    } on FunctionException catch (e) {
      // 404: function not deployed yet. Anything else is a real failure
      // worth surfacing, but the backend may still be able to help.
      LoggerService.warning(
          '$_functionName failed (${e.status}): ${e.details}. Falling back.');
    } catch (e) {
      LoggerService.warning('$_functionName failed: $e. Falling back.');
    }
    return _extractBillInfoBackend(imageFile);
  }

  Future<Map<String, dynamic>> _extractBillInfoBackend(File imageFile) async {
    try {
      LoggerService.info(
          'Extracting bill via backend fallback: $_fallbackBaseUrl');
      final request = http.MultipartRequest(
          'POST', Uri.parse('$_fallbackBaseUrl/extract_bill'));

      request.files.add(await http.MultipartFile.fromPath(
        'image',
        imageFile.path,
      ));

      final response =
          await request.send().timeout(const Duration(seconds: 60));
      final responseData = await response.stream
          .bytesToString()
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final decoded = json.decode(responseData);
        if (decoded is Map<String, dynamic> && decoded.containsKey('error')) {
          throw Exception(decoded['error']);
        }
        return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
      } else {
        String errorMsg =
            'Failed to extract bill info (HTTP ${response.statusCode})';
        try {
          final errorJson = json.decode(responseData);
          if (errorJson is Map && errorJson.containsKey('detail')) {
            errorMsg = errorJson['detail'].toString();
          } else if (errorJson is Map && errorJson.containsKey('error')) {
            errorMsg = errorJson['error'].toString();
          }
        } catch (_) {}
        throw Exception(errorMsg);
      }
    } catch (e) {
      LoggerService.error('Backend bill extraction failed', e);
      rethrow;
    }
  }

  static String cleanJsonString(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('```json')) {
      cleaned = cleaned.substring(7);
    } else if (cleaned.startsWith('```')) {
      cleaned = cleaned.substring(3);
    }
    if (cleaned.endsWith('```')) {
      cleaned = cleaned.substring(0, cleaned.length - 3);
    }
    return cleaned.trim();
  }

  /// Maps a scanned receipt `category` string to an [ExpenseCategory].
  /// Returns `null` when missing/empty or unrecognized so callers can fall back
  /// to local keyword guessing.
  static ExpenseCategory? parseCategory(dynamic raw) {
    final text = raw?.toString().trim().toLowerCase() ?? '';
    if (text.isEmpty) return null;

    for (final cat in ExpenseCategory.values) {
      if (cat.label.toLowerCase() == text || cat.name.toLowerCase() == text) {
        return cat;
      }
    }

    if (text.contains('food') ||
        text.contains('drink') ||
        text.contains('dining') ||
        text.contains('restaurant') ||
        text.contains('cafe') ||
        text.contains('coffee') ||
        text.contains('meal') ||
        text.contains('bakery') ||
        text.contains('bar') ||
        text.contains('grocer')) {
      return ExpenseCategory.food;
    }
    if (text.contains('transport') ||
        text.contains('travel') ||
        text.contains('transit') ||
        text.contains('taxi') ||
        text.contains('cab') ||
        text.contains('fuel') ||
        text.contains('gas') ||
        text.contains('parking') ||
        text.contains('flight') ||
        text.contains('rail') ||
        text.contains('train') ||
        text.contains('bus')) {
      return ExpenseCategory.transportation;
    }
    if (text.contains('entertain') ||
        text.contains('movie') ||
        text.contains('cinema') ||
        text.contains('concert') ||
        text.contains('event') ||
        text.contains('game') ||
        text.contains('leisure')) {
      return ExpenseCategory.entertainment;
    }
    if (text.contains('shop') ||
        text.contains('retail') ||
        text.contains('cloth') ||
        text.contains('apparel') ||
        text.contains('electron') ||
        text.contains('store') ||
        text.contains('market') ||
        text.contains('pharmacy') ||
        text.contains('medical') ||
        text.contains('health')) {
      return ExpenseCategory.shopping;
    }
    if (text.contains('utilit') ||
        text.contains('electric') ||
        text.contains('water') ||
        text.contains('internet') ||
        text.contains('wifi') ||
        text.contains('phone') ||
        text.contains('telecom') ||
        text.contains('mobile') ||
        text.contains('bill') ||
        text.contains('subscription')) {
      return ExpenseCategory.utilities;
    }
    if (text.contains('rent') ||
        text.contains('housing') ||
        text.contains('lease') ||
        text.contains('mortgage')) {
      return ExpenseCategory.rent;
    }
    if (text == 'other' || text == 'misc' || text == 'miscellaneous') {
      return ExpenseCategory.other;
    }
    return null;
  }

  /// Parses a receipt date string while preserving the time-of-day from
  /// [currentDate] (or [fallbackNow]) when the receipt only provides a calendar
  /// date like `YYYY-MM-DD`, preventing UTC-midnight -> 5:30 AM IST shifts.
  static DateTime? parseReceiptDate(
    String? rawDate,
    DateTime currentDate, {
    DateTime? fallbackNow,
  }) {
    final trimmed = rawDate?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null) return null;

    final hasTime = trimmed.contains('T') ||
        trimmed.contains('t') ||
        trimmed.contains(':');
    if (hasTime) {
      return parsed.toLocal();
    }
    return ExpenseWriteService.combineDateWithTime(
      parsed,
      currentDate,
      fallbackNow: fallbackNow,
    );
  }

  Future<bool> checkServerHealth() async {
    try {
      final response = await http
          .get(Uri.parse('$_fallbackBaseUrl/health'))
          .timeout(const Duration(seconds: 5));
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }
}
