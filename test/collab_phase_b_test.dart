import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shaire/database/group_event.dart';
import 'package:shaire/models/expense_category.dart';
import 'package:shaire/providers/currency_provider.dart';
import 'package:shaire/theme/theme.dart';
import 'package:shaire/widgets/feedback_sheet.dart';
import 'package:shaire/widgets/home_quick_access_row.dart';

void main() {
  group('AppPalette multi-hue colors', () {
    test('avatarColorsFor yields distinct, deterministic pairs across seeds',
        () {
      const seeds = [
        'alice',
        'bob',
        'charlie',
        'dev',
        'elena',
        'farah',
        'gavin',
        'hana',
        'ivan',
        'jules',
      ];
      final lightBgs = {
        for (final s in seeds)
          AppPalette.avatarColorsFor(s, Brightness.light).background,
      };
      final darkBgs = {
        for (final s in seeds)
          AppPalette.avatarColorsFor(s, Brightness.dark).background,
      };

      expect(lightBgs.length, greaterThanOrEqualTo(4));
      expect(darkBgs.length, greaterThanOrEqualTo(4));
      expect(
        AppPalette.avatarColorsFor('Alice ', Brightness.light),
        AppPalette.avatarColorsFor('alice', Brightness.light),
      );
    });

    test('categoryColorsFor maps each category to distinct hues', () {
      final bgs = {
        for (final c in ExpenseCategory.values)
          AppPalette.categoryColorsFor(c.label, Brightness.light).background,
      };
      expect(bgs.length, ExpenseCategory.values.length);
    });
  });

  group('Theme button outline consistency', () {
    test('AppTheme uses BorderSide.none for secondary outlined buttons', () {
      expect(AppTheme.outlinedButtonBorderSide, BorderSide.none);
      final themeSrc = File('lib/theme/theme.dart').readAsStringSync();
      expect(themeSrc, contains('side: outlinedButtonBorderSide'));
    });
  });

  group('HomeQuickAccessRow emoji badge', () {
    testWidgets('renders event emoji directly without background box',
        (tester) async {
      final event = GroupEvent(
        id: 1,
        groupId: 2,
        name: 'Goa Trip',
        emoji: '🏖',
        status: GroupEvent.statusActive,
        createdBy: 'u1',
        createdAt: DateTime(2026, 12, 12),
        updatedAt: DateTime(2026, 12, 12),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => CurrencyProvider(),
          child: MaterialApp(
            home: Scaffold(
              body: HomeQuickAccessRow(
                ongoingEvent: event,
                liveEventCount: 1,
                friendBalanceCurrency: (_) => 'INR',
              ),
            ),
          ),
        ),
      );

      final emojiFinder = find.text('🏖');
      expect(emojiFinder, findsOneWidget);
      final styledContainers = tester
          .widgetList<Container>(
            find.ancestor(of: emojiFinder, matching: find.byType(Container)),
          )
          .where((c) =>
              c.decoration is BoxDecoration &&
              (c.decoration! as BoxDecoration).borderRadius ==
                  BorderRadius.circular(8));
      expect(styledContainers, isEmpty);
    });
  });

  group('FeedbackSheet UI', () {
    testWidgets('defaults logs toggle on and validates empty submission',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: FeedbackSheet()),
        ),
      );

      expect(find.text('Send Feedback'), findsWidgets);
      expect(find.text('Bug Report'), findsOneWidget);
      expect(find.text('Feature Idea'), findsOneWidget);

      final toggle =
          tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(toggle.value, isTrue);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Send Feedback'));
      await tester.pump();

      expect(find.text('Please describe your issue or idea first.'),
          findsOneWidget);
    });
  });
}
