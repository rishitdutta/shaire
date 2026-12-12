import 'package:supabase_flutter/supabase_flutter.dart';
import 'logger_service.dart';

/// A group member as the expense form shows it.
class GroupMemberContact {
  const GroupMemberContact({
    required this.userId,
    required this.name,
    this.username,
    this.avatarUrl,
    this.isCustom = false,
  });

  final String userId;
  final String name;
  final String? username;
  final String? avatarUrl;
  final bool isCustom;

  /// Reads one `group_members` row joined with its profile or custom_friends.
  /// Returns null for [excludeUserId] (the signed-in user).
  static GroupMemberContact? fromRow(Map<String, dynamic> row,
      {String? excludeUserId}) {
    final rawUid = row['user_id']?.toString();
    final rawCfId = row['custom_friend_id']?.toString();
    final uid = (rawUid != null && rawUid.isNotEmpty) ? rawUid : rawCfId;
    if (uid == null || uid.isEmpty || uid == excludeUserId) return null;
    final profile = row['profiles'] is Map
        ? Map<String, dynamic>.from(row['profiles'] as Map)
        : const <String, dynamic>{};
    final cf = row['custom_friends'] is Map
        ? Map<String, dynamic>.from(row['custom_friends'] as Map)
        : const <String, dynamic>{};
    final fullName = (profile['full_name'] as String?)?.trim();
    final username = profile['username'] as String?;
    final cfName = (cf['name'] as String?)?.trim();
    final isCustom = row['is_custom'] == true ||
        (rawCfId != null && rawCfId.isNotEmpty) ||
        (username != null && username.startsWith('custom_'));
    return GroupMemberContact(
      userId: uid,
      name: (cfName != null && cfName.isNotEmpty)
          ? cfName
          : ((fullName != null && fullName.isNotEmpty)
              ? fullName
              : (username ?? 'Member')),
      username: isCustom ? null : username,
      avatarUrl: isCustom ? null : profile['avatar_url'] as String?,
      isCustom: isCustom,
    );
  }
}

/// A custom (offline) friend row.
class CustomFriendContact {
  const CustomFriendContact(
      {required this.id, required this.name, this.linkedUserId});

  final String id;
  final String name;
  final String? linkedUserId;

  static CustomFriendContact fromRow(Map<String, dynamic> row) =>
      CustomFriendContact(
        id: row['id'].toString(),
        name: (row['name'] ?? 'Friend').toString(),
        linkedUserId: row['linked_user_id']?.toString(),
      );
}

/// Database access for the add-expense form's people pickers, kept out of
/// the widget.
class ContactsRepository {
  ContactsRepository([SupabaseClient? client])
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  Future<List<GroupMemberContact>> groupMembers(int groupId,
      {String? excludeUserId}) async {
    try {
      final rpcRes = await _client.rpc(
        'get_group_members_with_names',
        params: {'p_group_id': groupId},
      );
      if (rpcRes is List) {
        return [
          for (final r in rpcRes.whereType<Map>())
            if ((r['user_id']?.toString() ?? '').isNotEmpty &&
                r['user_id']?.toString() != excludeUserId)
              GroupMemberContact(
                userId: r['user_id'].toString(),
                name: (r['full_name']?.toString().trim().isNotEmpty == true)
                    ? r['full_name'].toString().trim()
                    : (r['username']?.toString() ?? 'Member'),
                username: r['is_custom'] == true
                    ? null
                    : r['username']?.toString(),
                avatarUrl: r['is_custom'] == true
                    ? null
                    : r['avatar_url']?.toString(),
                isCustom: r['is_custom'] == true,
              ),
        ];
      }
    } on PostgrestException catch (e) {
      final msg = e.message.toLowerCase();
      final missing = e.code == 'PGRST202' ||
          e.code == '42883' ||
          msg.contains('get_group_members_with_names');
      if (!missing) rethrow;
    }

    List<dynamic> rows;
    try {
      rows = await _client
          .from('group_members')
          .select(
              'user_id, custom_friend_id, profiles:user_id(username, full_name, avatar_url), custom_friends:custom_friend_id(name)')
          .eq('group_id', groupId);
    } catch (_) {
      rows = await _client
          .from('group_members')
          .select('user_id, profiles:user_id(username, full_name, avatar_url)')
          .eq('group_id', groupId);
    }
    return [
      for (final r in rows)
        if (GroupMemberContact.fromRow(Map<String, dynamic>.from(r),
                excludeUserId: excludeUserId)
            case final m?)
          m,
    ];
  }

  Future<List<CustomFriendContact>> customFriends(String userId) async {
    final rows = await _client
        .from('custom_friends')
        .select('id, name, linked_user_id')
        .eq('user_id', userId);
    return [
      for (final r in rows) CustomFriendContact.fromRow(Map<String, dynamic>.from(r)),
    ];
  }

  /// Makes sure [userId] has a `profiles` row (expense participants point at
  /// it), creating a minimal one if it's missing.
  Future<void> ensureProfileExists(String userId) async {
    try {
      final existing = await _client
          .from('profiles')
          .select('id')
          .eq('id', userId)
          .maybeSingle();
      if (existing != null) return;
      LoggerService.info('Profile not found, creating new profile');
      await _client.from('profiles').insert({
        'id': userId,
        'username': userId.substring(0, 8),
        'full_name': 'User',
        'updated_at': DateTime.now().toIso8601String(),
        'currency': 'INR',
        'avatar_url': null,
        'website': null,
        'email': _client.auth.currentUser?.email,
      });
    } catch (e) {
      LoggerService.error('Error ensuring profile exists', e);
      throw Exception('Failed to create user profile: $e');
    }
  }
}
