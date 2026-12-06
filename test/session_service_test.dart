import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/services/session_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('clears the previous account\'s data but keeps device settings', () async {
    SharedPreferences.setMockInitialValues({
      'user_profile_data': '{"id":"a"}',
      'shaire_expense_draft': '{}',
      'shaire_activity_logs_v1': '[]',
      'cached_predictions': '{}',
      'shaire_expense_items_42': '[]',
      'hiddenActivityIds': '[]',
      // Kept: device preference, unsynced queue, only copy of local friends.
      'isDarkMode': true,
      'offline_mutation_queue_v1': '[]',
      'custom_friend_balance_x': '{}',
      'quick_expense_tags': '[]',
    });

    await SessionService.clearUserScopedStorage();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {
      'isDarkMode',
      'offline_mutation_queue_v1',
      'custom_friend_balance_x',
      'quick_expense_tags',
    });
  });
}
