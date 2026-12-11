import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shaire/providers/currency_provider.dart';
import 'package:shaire/services/deep_link_service.dart';
import 'package:shaire/widgets/friend_quick_action_modal.dart';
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
}
