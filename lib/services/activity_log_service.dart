import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'logger_service.dart';

class ActivityLogService {
  ActivityLogService._();

  static const String _localKey = 'shaire_activity_logs_v1';
  static const int _maxLocalEntries = 200;

  static Future<void> log({
    required String entityType,
    required int entityId,
    required String action,
    required String summary,
    Map<String, dynamic>? diff,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    String? userId;
    try {
      userId = Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {}

    final record = {
      'actor_id': userId,
      'entity_type': entityType,
      'entity_id': entityId,
      'action': action,
      'summary': summary,
      'diff': diff,
      'created_at': now,
    };

    // Always persist locally for instant offline/fallback visibility
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_localKey);
      final List<dynamic> list =
          (raw != null && raw.isNotEmpty) ? jsonDecode(raw) as List : [];
      list.insert(0, record);
      if (list.length > _maxLocalEntries) {
        list.removeRange(_maxLocalEntries, list.length);
      }
      await prefs.setString(_localKey, jsonEncode(list));
    } catch (_) {}

    if (userId != null) {
      try {
        await Supabase.instance.client.from('activity_logs').insert(record);
      } catch (e) {
        LoggerService.debug('activity_logs remote insert skipped: $e');
      }
    }
  }

  static String _dedupeKey(Map<String, dynamic> m) {
    final dt = DateTime.tryParse(m['created_at']?.toString() ?? '')?.toUtc();
    final sec = dt != null
        ? (dt.millisecondsSinceEpoch ~/ 1000).toString()
        : (m['created_at']?.toString() ?? '');
    return '${m['entity_type']}_${m['entity_id']}_${m['action']}_$sec';
  }

  static Future<List<Map<String, dynamic>>> fetchAllLogs() async {
    final Map<String, Map<String, dynamic>> merged = {};

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_localKey);
      if (raw != null && raw.isEmpty == false) {
        for (final item in jsonDecode(raw) as List) {
          final m = Map<String, dynamic>.from(item as Map);
          merged[_dedupeKey(m)] = m;
        }
      }
    } catch (_) {}

    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid != null) {
        final remote = await Supabase.instance.client
            .from('activity_logs')
            .select('*')
            .order('created_at', ascending: false)
            .limit(100);
        for (final item in remote) {
          final m = Map<String, dynamic>.from(item);
          merged[_dedupeKey(m)] = m;
        }
      }
    } catch (_) {}

    final list = merged.values.toList()
      ..sort((a, b) {
        final da = DateTime.tryParse(a['created_at']?.toString() ?? '')?.toUtc();
        final db = DateTime.tryParse(b['created_at']?.toString() ?? '')?.toUtc();
        if (da != null && db != null) return db.compareTo(da);
        return (b['created_at']?.toString() ?? '')
            .compareTo(a['created_at']?.toString() ?? '');
      });
    return list;
  }

  static Future<List<Map<String, dynamic>>> fetchLogsForExpense(
      int expenseId) async {
    final all = await fetchAllLogs();
    return all
        .where((l) =>
            l['entity_type'] == 'expense' &&
            (l['entity_id'] as num?)?.toInt() == expenseId)
        .toList();
  }
}
