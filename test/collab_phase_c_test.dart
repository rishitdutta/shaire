import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shaire/database/group_event.dart';
import 'package:shaire/providers/friend_provider.dart';
import 'package:shaire/services/contacts_repository.dart';
import 'package:shaire/widgets/add_group_friend_button.dart';
import 'package:shaire/widgets/group_event_tree_section.dart';

class _FakeFriendProvider extends ChangeNotifier implements FriendProvider {
  _FakeFriendProvider({
    this.friendsList = const [],
    this.pendingSentList = const [],
  });

  final List<Map<String, dynamic>> friendsList;
  final List<Map<String, dynamic>> pendingSentList;

  @override
  String? get currentUserId => 'user-me';

  @override
  List<Map<String, dynamic>> get friends => friendsList;

  @override
  List<Map<String, dynamic>> get pendingSent => pendingSentList;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('GroupMemberContact.fromRow', () {
    test('parses registered, custom_friend_id, and shadow custom_ members',
        () {
      final reg = GroupMemberContact.fromRow({
        'user_id': 'u1',
        'profiles': {'full_name': 'Priya', 'username': 'priya'},
      }, excludeUserId: 'me');
      expect(reg, isNotNull);
      expect(reg!.isCustom, isFalse);
      expect(reg.name, 'Priya');

      final cf = GroupMemberContact.fromRow({
        'user_id': null,
        'custom_friend_id': 'cf1',
        'custom_friends': {'name': 'Karan'},
      }, excludeUserId: 'me');
      expect(cf, isNotNull);
      expect(cf!.userId, 'cf1');
      expect(cf.isCustom, isTrue);
      expect(cf.name, 'Karan');

      final shadow = GroupMemberContact.fromRow({
        'user_id': 'cf-shadow',
        'profiles': {'full_name': 'Riya', 'username': 'custom_cfshadow'},
      }, excludeUserId: 'me');
      expect(shadow, isNotNull);
      expect(shadow!.isCustom, isTrue);
      expect(shadow.name, 'Riya');

      final self = GroupMemberContact.fromRow({
        'user_id': 'me',
        'profiles': {'full_name': 'Me'},
      }, excludeUserId: 'me');
      expect(self, isNull);
    });
  });

  group('GroupEventTreeSection', () {
    final ref = DateTime(2026, 12, 12);

    GroupEvent makeEvent({
      required int id,
      required String name,
      String? emoji,
      DateTime? start,
      DateTime? end,
      String status = GroupEvent.statusActive,
    }) =>
        GroupEvent(
          id: id,
          groupId: 9,
          name: name,
          emoji: emoji,
          startDate: start,
          endDate: end,
          status: status,
          createdBy: 'me',
          createdAt: ref,
          updatedAt: ref,
        );

    test('filters to live + soon upcoming within window, ordered live first',
        () {
      final live = makeEvent(
        id: 1,
        name: 'Goa Trip',
        emoji: '🏖',
        start: ref.subtract(const Duration(days: 1)),
        end: ref.add(const Duration(days: 2)),
      );
      final soon = makeEvent(
        id: 2,
        name: 'NYE Party',
        emoji: '🎉',
        start: ref.add(const Duration(days: 10)),
        end: ref.add(const Duration(days: 11)),
      );
      final far = makeEvent(
        id: 3,
        name: 'Summer',
        start: ref.add(const Duration(days: 60)),
      );
      final ended = makeEvent(
        id: 4,
        name: 'Old Dinner',
        start: ref.subtract(const Duration(days: 5)),
        end: ref.subtract(const Duration(days: 4)),
        status: GroupEvent.statusEnded,
      );

      final visible = GroupEventTreeSection.visibleTreeEvents(
        [soon, far, ended, live],
        now: ref,
      );
      expect(visible.map((e) => e.id).toList(), [1, 2]);
    });

    testWidgets('renders live & soon tree nodes and invokes onTapEvent',
        (tester) async {
      final live = makeEvent(
        id: 1,
        name: 'Goa Trip',
        emoji: '🏖',
        start: ref.subtract(const Duration(days: 1)),
        end: ref.add(const Duration(days: 2)),
      );
      final soon = makeEvent(
        id: 2,
        name: 'Ski Weekend',
        emoji: '⛷',
        start: ref.add(const Duration(days: 5)),
      );
      GroupEvent? tapped;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GroupEventTreeSection(
              events: [live, soon],
              now: ref,
              onTapEvent: (ev) => tapped = ev,
            ),
          ),
        ),
      );

      expect(find.text('Goa Trip'), findsOneWidget);
      expect(find.text('LIVE'), findsOneWidget);
      expect(find.text('Ski Weekend'), findsOneWidget);
      expect(find.text('SOON'), findsOneWidget);

      await tester.tap(find.text('Ski Weekend'));
      expect(tapped?.id, 2);
    });
  });

  group('AddGroupFriendButton', () {
    testWidgets('shows Add Friend, Friends (shared_source_id), and Requested',
        (tester) async {
      final fake = _FakeFriendProvider(
        friendsList: const [
          {
            'id': 'my-local-cf',
            'full_name': 'Karan',
            'shared_source_id': 'group-cf-karan',
            'is_custom': true,
          },
        ],
        pendingSentList: const [
          {
            'friendship_id': 99,
            'receiver_profile': {'id': 'u-pending'},
          },
        ],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<FriendProvider>.value(
          value: fake,
          child: const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  AddGroupFriendButton(
                    groupId: 1,
                    memberId: 'group-cf-new',
                    memberName: 'Aditi',
                    isCustom: true,
                  ),
                  AddGroupFriendButton(
                    groupId: 1,
                    memberId: 'group-cf-karan',
                    memberName: 'Karan',
                    isCustom: true,
                  ),
                  AddGroupFriendButton(
                    groupId: 1,
                    memberId: 'u-pending',
                    memberName: 'Rohan',
                    isCustom: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Add Friend'), findsOneWidget);
      expect(find.text('Friends'), findsOneWidget);
      expect(find.text('Requested'), findsOneWidget);
    });
  });

  group('Phase C bugfix contracts', () {
    test('outside event dates warnings are removed and .inFilter is fixed', () {
      final addSrc = File('lib/screens/add_expense_screen.dart')
          .readAsStringSync();
      final evSrc = File('lib/screens/event_details_screen.dart')
          .readAsStringSync();
      final detSrc = File('lib/screens/expense_details_screen.dart')
          .readAsStringSync();

      expect(addSrc, isNot(contains('This date is outside')));
      expect(evSrc, isNot(contains('Outside event dates')));
      expect(detSrc, isNot(contains(".filter('id', 'in', userIds)")));
    });
  });
}
