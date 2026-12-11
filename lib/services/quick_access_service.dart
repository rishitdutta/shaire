import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Tracks local access frequency for groups and friends so the Home screen
/// quick-access strip surfaces the items a user reaches for most often.
class QuickAccessService {
  QuickAccessService._();

  static final QuickAccessService instance = QuickAccessService._();

  static const String _groupPrefix = 'qa_group_hits_';
  static const String _friendPrefix = 'qa_friend_hits_';

  Map<String, int> _groupHits = {};
  Map<String, int> _friendHits = {};
  String? _loadedForUid;

  String? get _uid {
    try {
      return Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  String _groupKey(String? uid) => '$_groupPrefix${uid ?? 'anon'}';
  String _friendKey(String? uid) => '$_friendPrefix${uid ?? 'anon'}';

  Future<void> ensureLoaded() async {
    final uid = _uid;
    if (_loadedForUid == uid && uid != null) return;
    final prefs = await SharedPreferences.getInstance();
    _groupHits = _decodeMap(prefs.getString(_groupKey(uid)));
    _friendHits = _decodeMap(prefs.getString(_friendKey(uid)));
    _loadedForUid = uid;
  }

  Future<void> recordGroupAccess(int groupId) async {
    await ensureLoaded();
    final key = groupId.toString();
    _groupHits[key] = (_groupHits[key] ?? 0) + 1;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_groupKey(_uid), jsonEncode(_groupHits));
  }

  Future<void> recordFriendAccess(String friendId) async {
    if (friendId.trim().isEmpty) return;
    await ensureLoaded();
    _friendHits[friendId] = (_friendHits[friendId] ?? 0) + 1;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_friendKey(_uid), jsonEncode(_friendHits));
  }

  int groupHits(int groupId) => _groupHits[groupId.toString()] ?? 0;

  int friendHits(Map<String, dynamic> friend) {
    final id = friend['id']?.toString();
    final linked = friend['linked_user_id']?.toString();
    return (_friendHits[id ?? ''] ?? 0) +
        (linked != null && linked != id ? (_friendHits[linked] ?? 0) : 0);
  }

  /// Picks the most frequently opened group from [groups].
  Map<String, dynamic>? pickMostAccessedGroup(
    List<Map<String, dynamic>> groups,
  ) {
    if (groups.isEmpty) return null;
    Map<String, dynamic> best = groups.first;
    int bestScore = groupHits(best['id'] as int);
    for (final g in groups.skip(1)) {
      final gid = g['id'];
      if (gid is! int) continue;
      final score = groupHits(gid);
      if (score > bestScore) {
        best = g;
        bestScore = score;
      }
    }
    return best;
  }

  /// Picks the top [count] accessed friends. Ties favor active balances first.
  List<Map<String, dynamic>> pickTopAccessedFriends(
    List<Map<String, dynamic>> friends, {
    Map<String, Map<String, double>> balances = const {},
    int count = 2,
  }) {
    if (friends.isEmpty || count <= 0) return const [];
    final indexed = friends.asMap().entries.toList();
    indexed.sort((a, b) {
      final hitsA = friendHits(a.value);
      final hitsB = friendHits(b.value);
      if (hitsA != hitsB) return hitsB.compareTo(hitsA);

      final balA = balances[a.value['id']?.toString()];
      final activeA = ((balA?['youAreOwed'] ?? 0) - (balA?['youOwe'] ?? 0))
              .abs() >=
          0.01;
      final balB = balances[b.value['id']?.toString()];
      final activeB = ((balB?['youAreOwed'] ?? 0) - (balB?['youOwe'] ?? 0))
              .abs() >=
          0.01;
      if (activeA != activeB) return activeA ? -1 : 1;

      return a.key.compareTo(b.key);
    });
    return indexed.take(count).map((e) => e.value).toList();
  }

  void clearMemory() {
    _groupHits = {};
    _friendHits = {};
    _loadedForUid = null;
  }

  static Map<String, int> _decodeMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.value is num) entry.key.toString(): (entry.value as num).toInt(),
      };
    } catch (_) {
      return {};
    }
  }
}
