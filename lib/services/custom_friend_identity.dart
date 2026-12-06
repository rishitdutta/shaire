import 'package:supabase_flutter/supabase_flutter.dart';

import 'logger_service.dart';

/// How a name-only friend appears in `expense_participants`.
///
/// The app first gives the friend a placeholder ("shadow") profile with the
/// same id, so the row can use `user_id` like everyone else. If that profile
/// cannot be created, the row uses `custom_friend_id` instead. Either way the
/// row is stored online, so the balance syncs across devices.
class CustomFriendIdentity {
  CustomFriendIdentity._();

  /// Creates the placeholder profile for [customFriendId] if it is missing.
  static Future<bool> ensureShadowProfile(String customFriendId, String name,
      {SupabaseClient? client}) async {
    final supabase = client ?? Supabase.instance.client;
    try {
      final existing = await supabase
          .from('profiles')
          .select('id')
          .eq('id', customFriendId)
          .maybeSingle();
      if (existing != null) return true;

      final safeName = name.replaceAll(' ', '').toLowerCase();
      await supabase.from('profiles').insert({
        'id': customFriendId,
        'username':
            'custom_${safeName}_${customFriendId.replaceAll('-', '').substring(0, 4)}',
        'full_name': name,
        'updated_at': DateTime.now().toIso8601String(),
        'currency': 'INR',
        'avatar_url': null,
        'website': null,
      });
      return true;
    } catch (e) {
      LoggerService.warning('Cannot create shadow profile for custom friend: $e');
      return false;
    }
  }

  /// The id columns for a participant row of this friend:
  /// `{'user_id': id}` or `{'custom_friend_id': id}`.
  static Future<Map<String, dynamic>> participantRef(
      String customFriendId, String name,
      {SupabaseClient? client}) async {
    final hasProfile =
        await ensureShadowProfile(customFriendId, name, client: client);
    return hasProfile
        ? {'user_id': customFriendId}
        : {'custom_friend_id': customFriendId};
  }
}
