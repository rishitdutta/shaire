import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/models/ledger_rows.dart';
import 'package:shaire/services/contacts_repository.dart';

void main() {
  group('GroupMemberContact.fromRow', () {
    test('prefers full name, falls back to username, then "Member"', () {
      expect(
          GroupMemberContact.fromRow({
            'user_id': 'u1',
            'profiles': {'full_name': ' Asha ', 'username': 'asha'}
          })!
              .name,
          'Asha');
      expect(
          GroupMemberContact.fromRow({
            'user_id': 'u1',
            'profiles': {'full_name': '', 'username': 'asha'}
          })!
              .name,
          'asha');
      expect(GroupMemberContact.fromRow({'user_id': 'u1'})!.name, 'Member');
    });

    test('skips missing users and the excluded (signed-in) user', () {
      expect(GroupMemberContact.fromRow({'user_id': null}), isNull);
      expect(GroupMemberContact.fromRow({'user_id': 'me'}, excludeUserId: 'me'),
          isNull);
    });
  });

  group('typed ledger rows', () {
    test('ParticipantRow reads numeric strings and picks a person id', () {
      final r = ParticipantRow.fromJson({
        'expense_id': 3,
        'user_id': '',
        'custom_friend_id': 'cf1',
        'share_amount': '12.50',
        'paid_amount': null,
      });
      expect(r.personId, 'cf1');
      expect(r.shareAmount, 12.5);
      expect(r.paidAmount, 0);
    });
  });
}
