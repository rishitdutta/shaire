import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'logger_service.dart';
import 'widget_sync_service.dart';

/// Quick-expense tags. Stored on the account (`profiles.quick_tags`) so they
/// follow the user to a new device, with a per-user local copy so they still
/// load offline.
class QuickTagsService {
  /// Old device-wide key, read once to carry existing tags over.
  static const String _legacyKey = 'quick_expense_tags';
  static const List<String> defaultTags = [
    '🍔 Food',
    '☕ Coffee',
    '🚕 Cab',
  ];

  /// User whose account copy has already been read this run.
  static String? _syncedUserId;

  static String? get _userId {
    try {
      return Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  static String _localKey(String? uid) =>
      uid == null ? _legacyKey : '${_legacyKey}_$uid';

  static Future<List<String>?> _readLocal(String? uid) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_localKey(uid));
    if (list != null && list.isNotEmpty) return list;
    // First run after the update: take the old device-wide tags.
    if (uid != null) {
      final legacy = prefs.getStringList(_legacyKey);
      if (legacy != null && legacy.isNotEmpty) return legacy;
    }
    return null;
  }

  static Future<void> _writeLocal(String? uid, List<String> tags) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_localKey(uid), tags);
  }

  static Future<void> _writeRemote(String uid, List<String> tags) async {
    await Supabase.instance.client
        .from('profiles')
        .update({'quick_tags': tags}).eq('id', uid);
  }

  static Future<List<String>> getTags() async {
    final uid = _userId;
    List<String>? local;
    try {
      local = await _readLocal(uid);
    } catch (_) {}

    if (uid != null && _syncedUserId != uid) {
      try {
        final row = await Supabase.instance.client
            .from('profiles')
            .select('quick_tags')
            .eq('id', uid)
            .maybeSingle();
        _syncedUserId = uid;
        final remote = (row?['quick_tags'] as List?)
            ?.map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList();
        if (remote != null && remote.isNotEmpty) {
          await _writeLocal(uid, remote);
          await WidgetSyncService.instance.syncQuickTags(remote);
          return remote;
        }
        // Nothing on the account yet: upload what this device has.
        if (local != null) {
          await _writeLocal(uid, local);
          await _writeRemote(uid, local);
        }
      } catch (e) {
        // Offline, or the quick_tags column isn't there yet: use local copy.
        LoggerService.warning('Could not sync quick tags: $e');
      }
    }

    return local ?? List<String>.from(defaultTags);
  }

  static Future<void> saveTags(List<String> tags) async {
    final uid = _userId;
    try {
      await _writeLocal(uid, tags);
      await WidgetSyncService.instance.syncQuickTags(tags);
    } catch (_) {}
    if (uid == null) return;
    try {
      await _writeRemote(uid, tags);
    } catch (e) {
      LoggerService.warning('Could not save quick tags to account: $e');
    }
  }

  static Future<List<String>> addTag(String tag) async {
    final tags = await getTags();
    final trimmed = tag.trim();
    if (trimmed.isNotEmpty && !tags.contains(trimmed)) {
      tags.add(trimmed);
      await saveTags(tags);
    }
    return tags;
  }

  static Future<List<String>> removeTag(String tag) async {
    final tags = await getTags();
    tags.remove(tag);
    if (tags.isEmpty) {
      tags.addAll(defaultTags);
    }
    await saveTags(tags);
    return tags;
  }

  static Future<List<String>> reorderTags(int oldIndex, int newIndex) async {
    final tags = await getTags();
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = tags.removeAt(oldIndex);
    tags.insert(newIndex, item);
    await saveTags(tags);
    return tags;
  }
}
