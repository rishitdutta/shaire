import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shaire/database/group_event.dart';
import 'package:shaire/models/ledger_rows.dart';
import 'package:shaire/providers/currency_provider.dart';
import 'package:shaire/services/balance_service.dart';
import 'package:shaire/services/deep_link_service.dart';
import 'package:shaire/services/expense_draft_service.dart';
import 'package:shaire/services/quick_access_service.dart';
import 'package:shaire/services/widget_sync_service.dart';
import 'package:shaire/widgets/contact_selector_section.dart';
import 'package:shaire/widgets/draft_expense_card.dart';
import 'package:shaire/widgets/friend_quick_action_modal.dart';
import 'package:shaire/widgets/home_quick_access_row.dart';
import 'package:shaire/widgets/paid_breakdown_pie_card.dart';
import 'package:shaire/widgets/receipt_scanner_section.dart';
import 'package:shaire/widgets/split_options_widget.dart';

void main() {
  group('WidgetLaunchAction.parseUri', () {
    test('parses add-expense with and without scan flag', () {
      final basic = WidgetLaunchAction.parseUri(Uri.parse('shaire://add-expense'));
      expect(basic, isNotNull);
      expect(basic!.type, WidgetActionType.addExpense);
      expect(basic.scanReceipt, isFalse);

      final scan = WidgetLaunchAction.parseUri(
        Uri.parse('shaire://add-expense?scan=true'),
      );
      expect(scan, isNotNull);
      expect(scan!.type, WidgetActionType.addExpense);
      expect(scan.scanReceipt, isTrue);
    });

    test('parses quick-expense with friend params and tag', () {
      final action = WidgetLaunchAction.parseUri(
        Uri.parse(
          'shaire://quick-expense?friendId=u42&name=Alice%20Smith&isCustom=false&tag=Coffee',
        ),
      );
      expect(action, isNotNull);
      expect(action!.type, WidgetActionType.quickExpense);
      expect(action.friendId, 'u42');
      expect(action.friendName, 'Alice Smith');
      expect(action.isCustom, isFalse);
      expect(action.tag, 'Coffee');
    });

    test('parses configure-widgets and ignores unknown schemes', () {
      final cfg = WidgetLaunchAction.parseUri(
        Uri.parse('shaire://configure-widgets'),
      );
      expect(cfg, isNotNull);
      expect(cfg!.type, WidgetActionType.configureWidgets);

      expect(WidgetLaunchAction.parseUri(Uri.parse('https://example.com')), isNull);
      expect(WidgetLaunchAction.parseUri(Uri.parse('shaire://quick-expense')), isNull);
    });

    test('parses group, personal add-expense, and personal-expense URIs', () {
      final group = WidgetLaunchAction.parseUri(Uri.parse('shaire://group/42'));
      expect(group, isNotNull);
      expect(group!.type, WidgetActionType.groupDetails);
      expect(group.groupId, 42);

      final personalFull = WidgetLaunchAction.parseUri(
        Uri.parse('shaire://add-expense?personal=true&scan=true'),
      );
      expect(personalFull, isNotNull);
      expect(personalFull!.type, WidgetActionType.addExpense);
      expect(personalFull.personal, isTrue);
      expect(personalFull.scanReceipt, isTrue);

      final personalQuick = WidgetLaunchAction.parseUri(
        Uri.parse('shaire://personal-expense?tag=Coffee'),
      );
      expect(personalQuick, isNotNull);
      expect(personalQuick!.type, WidgetActionType.personalExpense);
      expect(personalQuick.personal, isTrue);
      expect(personalQuick.tag, 'Coffee');
    });
  });

  testWidgets('FriendQuickActionModal supports 50/50 split toggle and live preview',
      (WidgetTester tester) async {
    final testFriend = {
      'id': 'f-1',
      'full_name': 'Alice Smith',
      'username': 'alice',
      'is_custom': false,
    };

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => CurrencyProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: FriendQuickActionModal(friend: testFriend),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final amountField = find.widgetWithText(TextField, 'Amount');
    await tester.enterText(amountField, '100');
    await tester.pump();

    expect(find.text('Alice will owe you ₹100.00'), findsOneWidget);

    await tester.tap(find.text('50 / 50'));
    await tester.pump();

    expect(find.text('Alice will owe you ₹50.00'), findsOneWidget);
  });

  testWidgets('SplitOptionsWidget works without TabController using SegmentedButton',
      (WidgetTester tester) async {
    SplitType current = SplitType.equal;
    final contacts = [
      {'id': '101', 'name': 'Bob', 'isGroup': false},
    ];
    final totalAmountCtrl = TextEditingController(text: '100.00');
    final amountCtrls = <String, TextEditingController>{};
    final percentCtrls = <String, TextEditingController>{};

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => CurrencyProvider(),
        child: MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SplitOptionsWidget(
                splitType: current,
                selectedContacts: contacts,
                totalAmountController: totalAmountCtrl,
                individualAmountControllers: amountCtrls,
                individualPercentControllers: percentCtrls,
                onSplitTypeChanged: (next) => setState(() => current = next),
                onAmountsChanged: () {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Equal'), findsOneWidget);
    expect(find.text('Exact'), findsOneWidget);
    expect(find.text('Percent'), findsOneWidget);

    await tester.tap(find.text('Exact'));
    await tester.pumpAndSettle();

    expect(current, SplitType.manual);
    expect(find.text('Balanced ✓'), findsOneWidget);
  });

  testWidgets('InlineAddEntryRow tryCommitPending submits typed entry',
      (WidgetTester tester) async {
    final rowKey = GlobalKey<InlineAddEntryRowState>();
    String? committedName;
    double? committedAmt;
    BillEntryType? committedType;

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => CurrencyProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: InlineAddEntryRow(
              key: rowKey,
              availableAssignees: const ['You', 'Bob'],
              onAdd: (name, amt, type) {
                committedName = name;
                committedAmt = amt;
                committedType = type;
              },
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.widgetWithText(TextField, 'Add item'), 'Fries');
    await tester.enterText(find.widgetWithText(TextField, '0.00'), '120');
    await tester.pump();

    expect(rowKey.currentState!.hasPendingInput, isTrue);
    final ok = rowKey.currentState!.tryCommitPending();
    await tester.pump();

    expect(ok, isTrue);
    expect(committedName, 'Fries');
    expect(committedAmt, 120.0);
    expect(committedType, BillEntryType.item);
    expect(rowKey.currentState!.hasPendingInput, isFalse);
  });

  group('QuickAccessService', () {
    test('picks most accessed group and top 2 friends with active balance tiebreak',
        () async {
      SharedPreferences.setMockInitialValues({});
      QuickAccessService.instance.clearMemory();

      final groups = [
        {'id': 1, 'name': 'Roommates', 'member_count': 3},
        {'id': 2, 'name': 'Goa Squad', 'member_count': 5},
      ];
      final friends = [
        {'id': 'f1', 'full_name': 'Alice Zero'},
        {'id': 'f2', 'full_name': 'Bob Active'},
        {'id': 'f3', 'full_name': 'Charlie Top'},
      ];
      final balances = {
        'f1': {'youAreOwed': 0.0, 'youOwe': 0.0},
        'f2': {'youAreOwed': 150.0, 'youOwe': 0.0},
        'f3': {'youAreOwed': 0.0, 'youOwe': 0.0},
      };

      await QuickAccessService.instance.recordGroupAccess(2);
      await QuickAccessService.instance.recordFriendAccess('f3');
      await QuickAccessService.instance.recordFriendAccess('f3');

      final pickedGroup =
          QuickAccessService.instance.pickMostAccessedGroup(groups);
      expect(pickedGroup?['id'], 2);

      final pickedFriends = QuickAccessService.instance.pickTopAccessedFriends(
        friends,
        balances: balances,
        count: 2,
      );
      expect(pickedFriends.map((f) => f['id']).toList(), ['f3', 'f2']);
    });
  });

  testWidgets('HomeQuickAccessRow renders cells and fires tap & long-press callbacks',
      (WidgetTester tester) async {
    int tapped = 0;
    int longPressedEvent = 0;
    int longPressedGroup = 0;
    final longPressedFriends = <String>[];

    final event = GroupEvent(
      id: 9,
      groupId: 2,
      name: 'Goa trip',
      emoji: '🏖',
      startDate: DateTime(2026, 12, 10),
      endDate: DateTime(2026, 12, 15),
      createdBy: 'u1',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 11),
      members: const [
        GroupEventMember(userId: 'u1', fullName: 'You'),
        GroupEventMember(userId: 'u2', fullName: 'Alice'),
      ],
    );

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => CurrencyProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: HomeQuickAccessRow(
              ongoingEvent: event,
              liveEventCount: 1,
              topGroup: const {'id': 2, 'name': 'Flatmates', 'member_count': 4},
              topFriends: const [
                {'id': 'f1', 'full_name': 'Alice Smith'},
                {'id': 'f2', 'full_name': 'Bob Patel'},
              ],
              friendBalances: const {
                'f1': {'youAreOwed': 250.0, 'youOwe': 0.0},
                'f2': {'youAreOwed': 0.0, 'youOwe': 100.0},
              },
              friendBalanceCurrency: (_) => 'INR',
              onTapEvent: () => tapped++,
              onLongPressEvent: () => longPressedEvent++,
              onTapGroup: () => tapped++,
              onLongPressGroup: () => longPressedGroup++,
              onTapFriend: (_) => tapped++,
              onLongPressFriend: (f) =>
                  longPressedFriends.add(f['id'].toString()),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Goa trip'), findsOneWidget);
    expect(find.text('Hold for quick expense'), findsNothing);
    expect(find.text('Flatmates'), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('qa_event_cell')));
    await tester.tap(find.byKey(const ValueKey('qa_group_cell')));
    await tester.tap(find.byKey(const ValueKey('qa_friend_f1')));
    await tester.pump();
    expect(tapped, 3);

    await tester.longPress(find.byKey(const ValueKey('qa_event_cell')));
    await tester.longPress(find.byKey(const ValueKey('qa_group_cell')));
    await tester.longPress(find.byKey(const ValueKey('qa_friend_f1')));
    await tester.longPress(find.byKey(const ValueKey('qa_friend_f2')));
    await tester.pump();

    expect(longPressedEvent, 1);
    expect(longPressedGroup, 1);
    expect(longPressedFriends, ['f1', 'f2']);

    // Upcoming event when no live event is ongoing.
    final upcoming = GroupEvent(
      id: 11,
      groupId: 2,
      name: 'Ski weekend',
      emoji: '⛷️',
      startDate: DateTime(2026, 12, 15),
      endDate: DateTime(2026, 12, 17),
      createdBy: 'u1',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 11),
      members: const [GroupEventMember(userId: 'u1', fullName: 'You')],
    );
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => CurrencyProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: HomeQuickAccessRow(
              ongoingEvent: upcoming,
              liveEventCount: 0,
              friendBalanceCurrency: (_) => 'INR',
            ),
          ),
        ),
      ),
    );
    expect(find.text('Ski weekend'), findsOneWidget);
    expect(find.text('SOON'), findsOneWidget);
    expect(find.text('Starts Dec 15'), findsOneWidget);
  });

  testWidgets('FriendQuickActionModal personal mode hides split controls',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => CurrencyProvider(),
        child: const MaterialApp(
          home: Scaffold(
            body: FriendQuickActionModal(
              friend: {'id': 'you', 'full_name': 'Personal'},
              isPersonal: true,
              initialDescription: 'Coffee',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Personal Expense'), findsOneWidget);
    expect(find.text('Add Personal Expense'), findsOneWidget);
    expect(find.text('Paid by:'), findsNothing);
    expect(find.text('50 / 50'), findsNothing);
  });

  testWidgets('DraftExpenseCard and PaidBreakdownPieCard render cleanly',
      (WidgetTester tester) async {
    bool resumed = false;
    bool discarded = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                DraftExpenseCard(
                  draft: ExpenseDraft(
                    description: 'Groceries',
                    totalAmount: 250.0,
                  ),
                  formattedAmount: '₹250.00',
                  onResume: () => resumed = true,
                  onDiscard: () => discarded = true,
                ),
                PaidBreakdownPieCard(
                  totalExpensesCount: 2,
                  totalAmount: 500.0,
                  formatAmount: (v) => '₹${v.toStringAsFixed(0)}',
                  slices: const [
                    PaidSlice(label: 'You', amount: 300, color: Colors.green),
                    PaidSlice(label: 'Bob', amount: 200, color: Colors.blue),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('DRAFT'), findsOneWidget);
    expect(find.text('Groceries'), findsOneWidget);
    expect(find.text('₹250.00'), findsOneWidget);
    expect(find.text('Who Paid'), findsOneWidget);

    await tester.tap(find.text('Resume'));
    await tester.tap(find.byTooltip('Discard draft'));
    await tester.pump();
    expect(resumed, isTrue);
    expect(discarded, isTrue);
  });

  test('PinnedWidgetFriend includes light/dark profile colors and solo expense yields zero balances',
      () {
    final friend = PinnedWidgetFriend.fromFriendMap(
      {'id': 'friend-123', 'full_name': 'Alice Smith', 'net_balance': 50.0},
      'INR',
    );
    final json = friend.toJson();
    expect(json['avatarBgLight'], isA<int>());
    expect(json['avatarFgLight'], isA<int>());
    expect(json['avatarBgDark'], isA<int>());
    expect(json['avatarFgDark'], isA<int>());
    expect(json['avatarBgLight'], isNot(equals(json['avatarBgDark'])));

    // 1-participant personal expense should never affect counterparty nets.
    final nets = BalanceService.computeNets(
      currentUserId: 'u1',
      myRows: const [
        ParticipantRow(
          expenseId: 99,
          userId: 'u1',
          shareAmount: 180.0,
          paidAmount: 180.0,
        ),
      ],
      allParticipants: const [
        ParticipantRow(
          expenseId: 99,
          userId: 'u1',
          shareAmount: 180.0,
          paidAmount: 180.0,
        ),
      ],
      expenses: const [
        ExpenseAmount(id: 99, totalAmount: 180.0, currency: 'INR'),
      ],
      payments: const [],
      fallbackCurrency: 'INR',
    );
    expect(nets, isEmpty);
  });

  testWidgets('ReceiptScannerSection proportional extras toggle and HomeQuickAccessRow personal button work',
      (WidgetTester tester) async {
    bool proportional = true;
    bool personalTapped = false;

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => CurrencyProvider(),
        child: MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    HomeQuickAccessRow(
                      friendBalanceCurrency: (_) => 'INR',
                      onTapPersonal: () => personalTapped = true,
                    ),
                    ReceiptScannerSection(
                      billEntries: [
                        BillEntry(
                          description: 'Pasta',
                          amount: 300,
                          assignedTo: const ['You'],
                        ),
                        BillEntry(
                          description: 'GST',
                          amount: 40,
                          assignedTo: const ['You', 'Bob'],
                          type: BillEntryType.tax,
                        ),
                      ],
                      proportionalExtras: proportional,
                      onProportionalExtrasChanged: (val) =>
                          setState(() => proportional = val),
                      onBatchAssign: () {},
                      onEditItem: (_, __) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('+ Personal'), findsOneWidget);
    expect(find.text('Tax & discount split'), findsOneWidget);
    expect(find.text('By order %'), findsOneWidget);
    expect(find.text('· by order %'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('qa_personal_btn')));
    await tester.tap(find.text('Equal'));
    await tester.pump();

    expect(personalTapped, isTrue);
    expect(proportional, isFalse);
    expect(find.text('· by order %'), findsNothing);
  });

  testWidgets('ContactSelectorSection lists events and invokes onContactSelected',
      (WidgetTester tester) async {
    final searchCtrl = TextEditingController();
    Map<String, dynamic>? picked;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ContactSelectorSection(
            searchController: searchCtrl,
            searchQuery: '',
            availableContacts: const [
              {
                'id': 42,
                'name': 'Goa Trip',
                'group_id': 7,
                'group_name': 'Flatmates',
                'emoji': '🏖',
                'isEvent': true,
                'isGroup': false,
              },
            ],
            selectedContacts: const [],
            onContactSelected: (c) => picked = c,
            onContactRemoved: (_) {},
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();

    expect(find.text('Goa Trip'), findsOneWidget);
    expect(find.text('Event · Flatmates'), findsOneWidget);

    await tester.tap(find.text('Goa Trip'));
    await tester.pump();
    expect(picked?['id'], 42);
    expect(picked?['isEvent'], isTrue);
    searchCtrl.dispose();
  });
}
