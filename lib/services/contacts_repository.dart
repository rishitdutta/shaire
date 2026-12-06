import 'package:supabase_flutter/supabase_flutter.dart';
import 'logger_service.dart';

/// A group member as the expense form shows it.
class GroupMemberContact {
  const GroupMemberContact({
    required this.userId,
    required this.name,
    this.username,
    this.avatarUrl,
  });

  final String userId;
  final String name;
  final String? username;
  final String? avatarUrl;

  /// Reads one `group_members` row joined with its profile. Returns null for
  /// rows with no user, or for [excludeUserId] (the signed-in user).
  static GroupMemberContact? fromRow(Map<String, dynamic> row,
      {String? excludeUserId}) {
    final uid = row['user_id']?.toString();
    if (uid == null || uid.isEmpty || uid == excludeUserId) return null;
    final profile = row['profiles'] is Map
        ? Map<String, dynamic>.from(row['profiles'] as Map)
        : const <String, dynamic>{};
    final fullName = (profile['full_name'] as String?)?.trim();
    final username = profile['username'] as String?;
    return GroupMemberContact(
      userId: uid,
      name: (fullName != null && fullName.isNotEmpty)
          ? fullName
          : (username ?? 'Member'),
      username: username,
      avatarUrl: profile['avatar_url'] as String?,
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
    final rows = await _client
        .from('group_members')
        .select('user_id, profiles:user_id(username, full_name, avatar_url)')
        .eq('group_id', groupId);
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
