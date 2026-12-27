import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shaire/database/expense.dart';
import 'package:shaire/database/group_event.dart';
import 'package:shaire/providers/currency_provider.dart';
import 'package:shaire/providers/event_provider.dart';
import 'package:shaire/screens/add_expense_screen.dart';
import 'package:shaire/screens/event_details_screen.dart';
import 'package:shaire/services/debt_simplification_service.dart';
import 'package:shaire/services/deep_link_service.dart';
import 'package:shaire/services/friendly_error.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shaire/widgets/create_event_sheet.dart';
import 'package:shaire/widgets/friend_quick_action_modal.dart';

void main() {
  group('EventProvider.computeEventDebts', () {
    test('matches hand-worked example including event settlement expense', () {
      // Event expenses:
      // 1) Alice pays ₹3000 split equally among Alice, Bob, Charlie (1000 each).
      // 2) Bob pays ₹600 split equally among Alice, Bob, Charlie (200 each).
      // Totals: Alice +3000 - 1200 = +1800, Bob +600 - 1200 = -600, Charlie -1200.
      final rawExpenses = <Map<String, dynamic>>[
        {
          'id': 101,
          'total_amount': 3000.0,
          'currency': 'INR',
          'kind': 'expense',
          'event_id': 7,
        },
        {
          'id': 102,
          'total_amount': 600.0,
          'currency': 'INR',
          'kind': 'expense',
          'event_id': 7,
        },
      ];
      final parts = <int, List<Map<String, dynamic>>>{
        101: [
          {'user_id': 'alice', 'paid_amount': 3000.0, 'share_amount': 1000.0},
          {'user_id': 'bob', 'paid_amount': 0.0, 'share_amount': 1000.0},
          {'user_id': 'charlie', 'paid_amount': 0.0, 'share_amount': 1000.0},
        ],
        102: [
          {'user_id': 'alice', 'paid_amount': 0.0, 'share_amount': 200.0},
          {'user_id': 'bob', 'paid_amount': 600.0, 'share_amount': 200.0},
          {'user_id': 'charlie', 'paid_amount': 0.0, 'share_amount': 200.0},
        ],
      };

      final initial = EventProvider.computeEventDebts(
        rawExpenses: rawExpenses,
        expenseParticipants: parts,
        preferredCurrency: 'INR',
      );

      expect(initial.netBalancesByCurrency['INR']?['alice'], closeTo(1800, 0.01));
      expect(initial.netBalancesByCurrency['INR']?['bob'], closeTo(-600, 0.01));
      expect(
          initial.netBalancesByCurrency['INR']?['charlie'], closeTo(-1200, 0.01));
      expect(initial.simplifiedDebts.length, 2);
      expect(
        initial.simplifiedDebts.any((e) =>
            e.fromUserId == 'charlie' &&
            e.toUserId == 'alice' &&
            (e.amount - 1200).abs() < 0.01),
        isTrue,
      );
      expect(
        initial.simplifiedDebts.any((e) =>
            e.fromUserId == 'bob' &&
            e.toUserId == 'alice' &&
            (e.amount - 600).abs() < 0.01),
        isTrue,
      );

      // Now add a settlement recorded as kind = 'settlement' with event_id:
      // Charlie settles ₹1200 with Alice.
      final withSettlement = [
        ...rawExpenses,
        {
          'id': 103,
          'total_amount': 1200.0,
          'currency': 'INR',
          'kind': 'settlement',
          'event_id': 7,
        },
      ];
      final partsWithSettlement = {
        ...parts,
        103: [
          {'user_id': 'charlie', 'paid_amount': 1200.0, 'share_amount': 0.0},
          {'user_id': 'alice', 'paid_amount': 0.0, 'share_amount': 1200.0},
        ],
      };

      final settled = EventProvider.computeEventDebts(
        rawExpenses: withSettlement,
        expenseParticipants: partsWithSettlement,
        preferredCurrency: 'INR',
      );

      expect(settled.simplifiedDebts.length, 1);
      final remaining = settled.simplifiedDebts.single;
      expect(remaining.fromUserId, 'bob');
      expect(remaining.toUserId, 'alice');
      expect(remaining.amount, closeTo(600, 0.01));
    });

    test('keeps mixed currencies separated per currency', () {
      final rawExpenses = <Map<String, dynamic>>[
        {'id': 1, 'total_amount': 100.0, 'currency': 'USD', 'kind': 'expense'},
        {'id': 2, 'total_amount': 500.0, 'currency': 'INR', 'kind': 'expense'},
      ];
      final parts = <int, List<Map<String, dynamic>>>{
        1: [
          {'user_id': 'a', 'paid_amount': 100.0, 'share_amount': 50.0},
          {'user_id': 'b', 'paid_amount': 0.0, 'share_amount': 50.0},
        ],
        2: [
          {'user_id': 'b', 'paid_amount': 500.0, 'share_amount': 250.0},
          {'user_id': 'a', 'paid_amount': 0.0, 'share_amount': 250.0},
        ],
      };

      final res = EventProvider.computeEventDebts(
        rawExpenses: rawExpenses,
        expenseParticipants: parts,
      );

      expect(res.simplifiedDebts.length, 2);
      expect(
        res.simplifiedDebts
            .any((e) => e.currency == 'USD' && e.fromUserId == 'b' && e.amount == 50.0),
        isTrue,
      );
      expect(
        res.simplifiedDebts
            .any((e) => e.currency == 'INR' && e.fromUserId == 'a' && e.amount == 250.0),
        isTrue,
      );
    });
  });

  group('Group total invariance', () {
    test('tagging an expense with event_id does not alter group totals', () {
      final baseExpenses = [
        {
          'id': 1,
          'group_id': 5,
          'total_amount': 1200.0,
          'currency': 'INR',
          'kind': 'expense',
        },
        {
          'id': 2,
          'group_id': 5,
          'total_amount': 800.0,
          'currency': 'INR',
          'kind': 'expense',
        },
      ];
      final taggedExpenses = [
        {...baseExpenses[0], 'event_id': 42},
        baseExpenses[1],
      ];
      final parts = <int, List<Map<String, dynamic>>>{
        1: [
          {'user_id': 'u1', 'paid_amount': 1200.0, 'share_amount': 600.0},
          {'user_id': 'u2', 'paid_amount': 0.0, 'share_amount': 600.0},
        ],
        2: [
          {'user_id': 'u2', 'paid_amount': 800.0, 'share_amount': 400.0},
          {'user_id': 'u1', 'paid_amount': 0.0, 'share_amount': 400.0},
        ],
      };

      final untaggedRes = DebtSimplificationService.compute(
        expenses: baseExpenses,
        expenseParticipants: parts,
      );
      final taggedRes = DebtSimplificationService.compute(
        expenses: taggedExpenses,
        expenseParticipants: parts,
      );

      expect(taggedRes.netBalancesByCurrency, untaggedRes.netBalancesByCurrency);
      expect(taggedRes.netBalances, untaggedRes.netBalances);
      expect(taggedRes.simplifiedDebts.length, untaggedRes.simplifiedDebts.length);
      expect(
        taggedRes.simplifiedDebts.first.amount,
        closeTo(untaggedRes.simplifiedDebts.first.amount, 0.001),
      );
    });
  });

  group('EventDetailsScreen.isSettledAtGroupLevel', () {
    test('detects when event debt is already settled at group level', () {
      const eventEdge = DebtEdge(
        fromUserId: 'bob',
        toUserId: 'alice',
        currency: 'INR',
        amount: 600,
      );

      const stillOwedAtGroup = DebtSimplificationResult(
        simplifiedDebts: [eventEdge],
        pairwiseDebts: [eventEdge],
        netBalances: {'bob': -600, 'alice': 600},
      );
      expect(
        EventDetailsScreen.isSettledAtGroupLevel(eventEdge, stillOwedAtGroup),
        isFalse,
      );

      const settledAtGroup = DebtSimplificationResult(
        simplifiedDebts: [],
        pairwiseDebts: [],
        netBalances: {},
      );
      expect(
        EventDetailsScreen.isSettledAtGroupLevel(eventEdge, settledAtGroup),
        isTrue,
      );

      // Different currency pairwise debt does not hide INR debt.
      const onlyUsdAtGroup = DebtSimplificationResult(
        simplifiedDebts: [],
        pairwiseDebts: [
          DebtEdge(
            fromUserId: 'bob',
            toUserId: 'alice',
            currency: 'USD',
            amount: 10,
          ),
        ],
        netBalances: {},
      );
      expect(
        EventDetailsScreen.isSettledAtGroupLevel(eventEdge, onlyUsdAtGroup),
        isTrue,
      );
    });
  });

  group('GroupEvent boundaries & Expense serialization', () {
    GroupEvent makeEvent({
      DateTime? startDate,
      DateTime? endDate,
      String status = GroupEvent.statusActive,
    }) {
      return GroupEvent(
        id: 1,
        groupId: 10,
        name: 'Goa trip',
        emoji: '🏖',
        startDate: startDate,
        endDate: endDate,
        status: status,
        createdBy: 'u1',
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
        members: const [
          GroupEventMember(userId: 'u1', fullName: 'Alice'),
          GroupEventMember(userId: 'u2', fullName: 'Bob', isCustom: true),
        ],
      );
    }

    test('isLiveAt respects start/end date inclusive bounds and status', () {
      final ev = makeEvent(
        startDate: DateTime(2026, 12, 10, 14, 30),
        endDate: DateTime(2026, 12, 12, 9, 0),
      );

      expect(ev.isLiveAt(DateTime(2026, 12, 9, 23, 59)), isFalse);
      expect(ev.isLiveAt(DateTime(2026, 12, 10, 0, 1)), isTrue);
      expect(ev.isLiveAt(DateTime(2026, 12, 11, 12, 0)), isTrue);
      expect(ev.isLiveAt(DateTime(2026, 12, 12, 23, 59)), isTrue);
      expect(ev.isLiveAt(DateTime(2026, 12, 13, 0, 1)), isFalse);
      expect(ev.isPastEndDateAt(DateTime(2026, 12, 12, 23, 59)), isFalse);
      expect(ev.isPastEndDateAt(DateTime(2026, 12, 13, 0, 1)), isTrue);
      expect(ev.isUpcomingAt(DateTime(2026, 12, 9, 23, 59)), isTrue);
      expect(ev.isUpcomingAt(DateTime(2026, 12, 10, 0, 1)), isFalse);
      expect(ev.isUpcomingAt(DateTime(2026, 12, 11)), isFalse);
      expect(
        makeEvent(
          startDate: DateTime(2026, 12, 10),
          status: GroupEvent.statusEnded,
        ).isUpcomingAt(DateTime(2026, 12, 9)),
        isFalse,
      );

      expect(
        makeEvent(
          startDate: DateTime(2026, 12, 10),
          endDate: DateTime(2026, 12, 12),
          status: GroupEvent.statusEnded,
        ).isLiveAt(DateTime(2026, 12, 11)),
        isFalse,
      );
      expect(
        makeEvent(
          startDate: DateTime(2026, 12, 10),
          endDate: DateTime(2026, 12, 12),
          status: GroupEvent.statusArchived,
        ).isLiveAt(DateTime(2026, 12, 11)),
        isFalse,
      );
      expect(makeEvent().isLiveAt(DateTime(2026, 12, 11)), isFalse);
    });

    test('Expense round-trips event_id', () {
      final expense = Expense.fromJson({
        'id': 500,
        'description': 'Beach shack',
        'total_amount': 2400,
        'paid_by': 'u1',
        'created_at': '2026-12-11T10:00:00.000Z',
        'expense_date': '2026-12-11T10:00:00.000Z',
        'split_type': 'equal',
        'group_id': 10,
        'event_id': 42,
        'currency': 'INR',
      });
      expect(expense.eventId, 42);
      expect(expense.toJson()['event_id'], 42);
    });

    test('migration enforces event-member check on save_expense_with_participants',
        () {
      final sql =
          File('database/migrations/20261211_group_events.sql').readAsStringSync();
      expect(sql, contains('CREATE TABLE IF NOT EXISTS public.group_events'));
      expect(
          sql, contains('CREATE TABLE IF NOT EXISTS public.group_event_members'));
      expect(sql, contains('save_expense_with_participants'));
      expect(sql, contains('is not a member of this event'));
      expect(sql, contains('save_group_event'));
      expect(sql, contains('get_event_details'));
    });
  });

  group('Event deep links', () {
    test('parses group event deep link and add-expense event params', () {
      final eventAction = WidgetLaunchAction.parseUri(
        Uri.parse('shaire://group/12/event/34'),
      );
      expect(eventAction, isNotNull);
      expect(eventAction!.type, WidgetActionType.groupEvent);
      expect(eventAction.groupId, 12);
      expect(eventAction.eventId, 34);

      final supaScheme = WidgetLaunchAction.parseUri(
        Uri.parse('io.supabase.shaire://group/7/event/99'),
      );
      expect(supaScheme, isNotNull);
      expect(supaScheme!.type, WidgetActionType.groupEvent);
      expect(supaScheme.groupId, 7);
      expect(supaScheme.eventId, 99);

      expect(
        WidgetLaunchAction.parseUri(Uri.parse('shaire://group/abc/event/34')),
        isNull,
      );

      final addAction = WidgetLaunchAction.parseUri(
        Uri.parse(
          'shaire://add-expense?groupId=12&eventId=34&eventName=Goa%20trip&eventCurrency=USD',
        ),
      );
      expect(addAction, isNotNull);
      expect(addAction!.type, WidgetActionType.addExpense);
      expect(addAction.groupId, 12);
      expect(addAction.eventId, 34);
      expect(addAction.eventName, 'Goa trip');
      expect(addAction.eventCurrency, 'USD');
    });
  });

  testWidgets('CreateEventSheet validates, toggles members, picks dates, submits',
      (WidgetTester tester) async {
    String? submittedName;
    List<GroupEventMember>? submittedMembers;
    DateTime? submittedStart;
    DateTime? submittedEnd;

    final members = [
      {'user_id': 'u1', 'full_name': 'Alice', 'is_custom': false},
      {'user_id': 'u2', 'full_name': 'Bob', 'is_custom': false},
      {'user_id': 'u3', 'full_name': 'Charlie Custom', 'is_custom': true},
    ];

    CreateEventSheetResult? poppedResult;

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => CurrencyProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  poppedResult = await showModalBottomSheet<CreateEventSheetResult>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => ChangeNotifierProvider(
                      create: (_) => CurrencyProvider(),
                      child: CreateEventSheet(
                        groupId: 10,
                        groupMembers: members,
                        onSubmit: ({
                          required name,
                          emoji,
                          description,
                          startDate,
                          endDate,
                          currency,
                          required members,
                        }) async {
                          submittedName = name;
                          submittedStart = startDate;
                          submittedEnd = endDate;
                          submittedMembers = members;
                          return 88;
                        },
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('New Event'), findsOneWidget);
    expect(find.text('3 of 3 going'), findsOneWidget);

    // Submitting empty name triggers validation error.
    await tester.tap(find.text('Create event'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter an event name'), findsOneWidget);
    expect(submittedName, isNull);

    // Toggle Alice off -> 2 of 3 going.
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 3 going'), findsOneWidget);

    // Pick "This weekend" quick dates.
    await tester.tap(find.text('This weekend'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Clear dates'), findsOneWidget);

    // Enter name and submit.
    await tester.enterText(find.byType(TextFormField).first, 'Goa trip');
    await tester.tap(find.text('Create event'));
    await tester.pumpAndSettle();

    expect(submittedName, 'Goa trip');
    expect(submittedStart, isNotNull);
    expect(submittedEnd, isNotNull);
    expect(submittedMembers?.map((m) => m.userId).toList(), ['u2', 'u3']);
    expect(poppedResult?.eventId, 88);
    expect(poppedResult?.name, 'Goa trip');
  });

  group('Review fixes', () {
    test('simplified edge between people with no direct group debt is not '
        'marked settled while the debtor still owes at group level', () {
      // Event: A owes B 100, B owes C 100 -> simplified "A pays C 100".
      // Group: same debts, nobody has settled anything.
      const simplified = DebtEdge(
          fromUserId: 'a', toUserId: 'c', currency: 'INR', amount: 100);
      final group = DebtSimplificationResult(
        pairwiseDebts: const [
          DebtEdge(fromUserId: 'a', toUserId: 'b', currency: 'INR', amount: 100),
          DebtEdge(fromUserId: 'b', toUserId: 'c', currency: 'INR', amount: 100),
        ],
        simplifiedDebts: const [simplified],
        netBalances: const {'a': -100, 'b': 0, 'c': 100},
        netBalancesByCurrency: const {
          'INR': {'a': -100, 'b': 0, 'c': 100},
        },
        primaryCurrency: 'INR',
      );
      expect(EventDetailsScreen.isSettledAtGroupLevel(simplified, group),
          isFalse);

      // After A settles with C in the group screen, both are square.
      final settled = DebtSimplificationResult(
        pairwiseDebts: const [],
        simplifiedDebts: const [],
        netBalances: const {'a': 0, 'b': 0, 'c': 0},
        netBalancesByCurrency: const {
          'INR': {'a': 0, 'b': 0, 'c': 0},
        },
        primaryCurrency: 'INR',
      );
      expect(EventDetailsScreen.isSettledAtGroupLevel(simplified, settled),
          isTrue);

      // Unknown group data never hides the Settle button.
      expect(EventDetailsScreen.isSettledAtGroupLevel(simplified, null),
          isFalse);
    });

    test('applyEventEdits clears dates and description, unlike copyWith', () {
      final original = GroupEvent(
        id: 5,
        groupId: 9,
        name: 'Goa trip',
        emoji: '🏖️',
        description: 'Beach week',
        startDate: DateTime(2026, 12, 1),
        endDate: DateTime(2026, 12, 7),
        currency: 'INR',
        status: GroupEvent.statusEnded,
        createdBy: 'u1',
        createdAt: DateTime(2026, 11, 1),
        updatedAt: DateTime(2026, 11, 2),
      );

      final edited = applyEventEdits(
        original,
        name: 'Goa',
        emoji: '🏖️',
        description: null,
        startDate: null,
        endDate: null,
        currency: 'INR',
        members: const [GroupEventMember(userId: 'u1')],
      );

      expect(edited.startDate, isNull);
      expect(edited.endDate, isNull);
      expect(edited.description, isNull);
      expect(edited.name, 'Goa');
      expect(edited.id, 5);
      expect(edited.groupId, 9);
      expect(edited.status, GroupEvent.statusEnded);
      final json = edited.toRpcJson();
      expect(json['start_date'], isNull);
      expect(json['end_date'], isNull);
      expect(json.containsKey('description'), isFalse);
    });

    test('contactsOutsideEvent lists selected people not in the event', () {
      final ev = GroupEvent(
        id: 1,
        groupId: 2,
        name: 'Trip',
        createdBy: 'u1',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        members: const [
          GroupEventMember(userId: 'u2'),
          GroupEventMember(userId: 'cf1', isCustom: true),
        ],
      );
      final contacts = <Map<String, dynamic>>[
        {'id': 'u2', 'name': 'Asha', 'isGroup': false},
        {'id': 'u3', 'name': 'Ravi', 'isGroup': false},
        {'id': 'cf1', 'name': 'Name-only', 'isGroup': false},
        // Linked custom friend: matched by the linked user id.
        {
          'id': 'cf9',
          'linked_user_id': 'u2',
          'name': 'Asha (linked)',
          'isGroup': false,
        },
        {'id': 2, 'name': 'Group chip', 'isGroup': true},
      ];

      final outside = AddExpenseScreen.contactsOutsideEvent(contacts, ev);
      expect(outside.map((c) => c['name']), ['Ravi']);

      // An event with no member list loaded never removes anyone.
      expect(
        AddExpenseScreen.contactsOutsideEvent(
            contacts, ev.copyWith(members: const [])),
        isEmpty,
      );
    });

    test('groupEventsByGroup splits the batch result per group', () {
      final grouped = EventProvider.groupEventsByGroup([
        {'id': 1, 'group_id': 10, 'name': 'A', 'created_by': 'u'},
        {'id': 2, 'group_id': 11, 'name': 'B', 'created_by': 'u'},
        {'id': 3, 'group_id': 10, 'name': 'C', 'created_by': 'u'},
        {'id': 4, 'name': 'no group', 'created_by': 'u'},
        'not a row',
      ]);
      expect(grouped.keys.toSet(), {10, 11});
      expect(grouped[10]!.map((e) => e.id), [1, 3]);
      expect(grouped[11]!.map((e) => e.id), [2]);
    });

    test('migration carries the review fixes', () {
      final sql = File('database/migrations/20261211_group_events.sql')
          .readAsStringSync();
      // Member-removal guard sees every expense, not just the caller's.
      expect(
        RegExp(r'FUNCTION public\.guard_event_member_removal\(\)\s+RETURNS trigger\s+LANGUAGE plpgsql\s+SECURITY DEFINER')
            .hasMatch(sql),
        isTrue,
      );
      // Moving an expense out of its group drops the event (group delete).
      expect(sql, contains('NEW.event_id IS NOT DISTINCT FROM OLD.event_id'));
      expect(sql, contains('FUNCTION public.set_group_event_status'));
      expect(sql, contains('FUNCTION public.move_expense_to_event'));
      expect(sql, contains('FUNCTION public.get_my_group_events'));
      expect(sql, contains('ALTER PUBLICATION supabase_realtime ADD TABLE'));
    });
  });

  group('Follow-up review fixes', () {
    final sql = File('database/migrations/20261211_group_events.sql')
        .readAsStringSync();

    test('custom_friend_id is only compared as text', () {
      // Bare `x.custom_friend_id = y` breaks if the older tables store it
      // as text while group_event_members stores uuid.
      final bare = RegExp(
          r'(custom_friend_id|\.user_id|\.id) = [\w.]*custom_friend_id(?!::text)|custom_friend_id = (?![\w.]+::text)[\w.]+');
      final hits = sql
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('--'))
          .where((l) => !l.contains('num_nonnulls'))
          .where(bare.hasMatch)
          .toList();
      expect(hits, isEmpty);
    });

    test('event-member guard covers ended events, skips event deletes', () {
      final start = sql.indexOf('FUNCTION public.guard_event_member_removal()');
      final body = sql.substring(start, sql.indexOf(r'$$;', start));
      expect(body, isNot(contains("IS DISTINCT FROM 'active'")));
      expect(body, contains('IF v_status IS NULL THEN'));
    });

    test('event_added notification type and home-currency fallback', () {
      expect(sql, contains("ADD VALUE IF NOT EXISTS %L', v_udt, 'event_added'"));
      expect(sql, contains("ARRAY[''event_added''::text, "));
      expect(sql, contains('pr.id = auth.uid()'));
    });

    test('guard messages reach the user unchanged', () {
      const leaving =
          'You have expenses in the active event "Goa trip". End the event or move those expenses before leaving the group.';
      const removing =
          'Asha has expenses in this event, so they can\'t be removed. Move or delete those expenses first.';
      for (final msg in [leaving, removing]) {
        expect(
          friendlyError(PostgrestException(message: msg, code: 'P0001')),
          msg,
        );
      }
      expect(sql, contains('before leaving the group.'));
      expect(sql, contains("so they can''t be removed. Move or delete those expenses first."));
    });
  });

  group('Quick Expense event chips', () {
    GroupEvent makeEvent({
      required int id,
      required String name,
      String? emoji,
      String status = GroupEvent.statusActive,
      DateTime? startDate,
      DateTime? endDate,
      required DateTime updatedAt,
      List<GroupEventMember> members = const [],
      String? currency,
    }) {
      return GroupEvent(
        id: id,
        groupId: 10,
        name: name,
        emoji: emoji,
        status: status,
        startDate: startDate,
        endDate: endDate,
        currency: currency,
        createdBy: 'me',
        createdAt: updatedAt,
        updatedAt: updatedAt,
        members: members,
      );
    }

    test('filterEventsForQuickExpense filters membership and sorts live first',
        () {
      final now = DateTime(2026, 12, 27);
      final live = makeEvent(
        id: 1,
        name: 'Goa Trip',
        emoji: '🏖️',
        startDate: DateTime(2026, 12, 25),
        endDate: DateTime(2026, 12, 30),
        updatedAt: DateTime(2026, 12, 26),
        members: const [
          GroupEventMember(userId: 'me'),
          GroupEventMember(userId: 'alice'),
        ],
      );
      final activeOlder = makeEvent(
        id: 2,
        name: 'Weekend Dinner',
        updatedAt: DateTime(2026, 12, 20),
        members: const [
          GroupEventMember(userId: 'me'),
          GroupEventMember(userId: 'alice'),
        ],
      );
      final ended = makeEvent(
        id: 3,
        name: 'Manali',
        status: GroupEvent.statusEnded,
        updatedAt: DateTime(2026, 12, 27),
        members: const [
          GroupEventMember(userId: 'me'),
          GroupEventMember(userId: 'alice'),
        ],
      );
      final archived = makeEvent(
        id: 4,
        name: 'Old Trip',
        status: GroupEvent.statusArchived,
        updatedAt: DateTime(2026, 12, 27),
        members: const [
          GroupEventMember(userId: 'me'),
          GroupEventMember(userId: 'alice'),
        ],
      );
      final withoutAlice = makeEvent(
        id: 5,
        name: 'Bob Only',
        updatedAt: DateTime(2026, 12, 27),
        members: const [
          GroupEventMember(userId: 'me'),
          GroupEventMember(userId: 'bob'),
        ],
      );
      final withoutMe = makeEvent(
        id: 6,
        name: 'Not Mine',
        updatedAt: DateTime(2026, 12, 27),
        members: const [
          GroupEventMember(userId: 'alice'),
          GroupEventMember(userId: 'bob'),
        ],
      );

      final all = [
        archived,
        ended,
        activeOlder,
        live,
        live, // duplicate id
        withoutAlice,
        withoutMe,
      ];

      final forAlice = EventProvider.filterEventsForQuickExpense(
        all,
        currentUserId: 'me',
        friendIds: {'alice'},
        now: now,
      );
      expect(forAlice.map((e) => e.id).toList(), [1, 2, 3]);

      final forPersonal = EventProvider.filterEventsForQuickExpense(
        all,
        currentUserId: 'me',
        now: now,
      );
      expect(forPersonal.map((e) => e.id).toList(), [1, 5, 2, 3]);

      final customFriend = makeEvent(
        id: 7,
        name: 'Flatmate',
        updatedAt: DateTime(2026, 12, 27),
        members: const [
          GroupEventMember(userId: 'me'),
          GroupEventMember(userId: 'cf-1', isCustom: true),
        ],
      );
      final forCustom = EventProvider.filterEventsForQuickExpense(
        [customFriend, live],
        currentUserId: 'me',
        friendIds: {'cf-1'},
        now: now,
      );
      expect(forCustom.map((e) => e.id).toList(), [7]);
    });

    testWidgets('QuickExpenseEventChips selects and toggles off an event',
        (tester) async {
      final ev1 = makeEvent(
        id: 11,
        name: 'Goa',
        emoji: '🏖️',
        currency: 'USD',
        updatedAt: DateTime(2026, 12, 27),
      );
      final ev2 = makeEvent(
        id: 12,
        name: 'Brunch',
        updatedAt: DateTime(2026, 12, 26),
      );

      GroupEvent? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => QuickExpenseEventChips(
                events: [ev1, ev2],
                selectedEventId: selected?.id,
                onSelected: (value) => setState(() => selected = value),
              ),
            ),
          ),
        ),
      );

      expect(find.text('🏖️ Goa'), findsOneWidget);
      expect(find.text('Brunch'), findsOneWidget);

      await tester.tap(find.text('🏖️ Goa'));
      await tester.pumpAndSettle();
      expect(selected?.id, 11);

      await tester.tap(find.text('🏖️ Goa'));
      await tester.pumpAndSettle();
      expect(selected, isNull);
    });

    testWidgets(
        'FriendQuickActionModal pre-selects initialEvent chip and currency',
        (tester) async {
      final ev = makeEvent(
        id: 21,
        name: 'Tokyo Trip',
        emoji: '🗼',
        currency: 'USD',
        updatedAt: DateTime(2026, 12, 27),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<CurrencyProvider>(
          create: (_) => CurrencyProvider(),
          child: MaterialApp(
            home: Scaffold(
              body: FriendQuickActionModal(
                friend: const {
                  'id': 'u-alice',
                  'full_name': 'Alice',
                  'username': 'alice',
                  'is_custom': false,
                },
                initialEvent: ev,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final chipFinder = find.widgetWithText(FilterChip, '🗼 Tokyo Trip');
      expect(chipFinder, findsOneWidget);
      final chip = tester.widget<FilterChip>(chipFinder);
      expect(chip.selected, isTrue);
      // Amount input adopts the selected event's currency symbol ($).
      expect(find.text('\$ '), findsOneWidget);

      // Tapping the chip deselects the event and reverts to default INR symbol.
      await tester.tap(chipFinder);
      await tester.pump();
      expect(tester.widget<FilterChip>(chipFinder).selected, isFalse);
      expect(find.text('₹ '), findsOneWidget);
    });
  });
}
