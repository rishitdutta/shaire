import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/providers/group_provider.dart';
import 'package:shaire/widgets/rounded_donut_chart.dart';

void main() {
  group('GroupProvider.computePaidByMember', () {
    test('sums paid amounts across all members including other-created expenses', () {
      final expenses = [
        {'id': 143, 'currency': 'INR', 'kind': 'expense', 'total_amount': 45.0},
        {'id': 148, 'currency': 'INR', 'kind': 'expense', 'total_amount': 35.0},
        {'id': 152, 'currency': 'INR', 'kind': 'expense', 'total_amount': 7.0},
        // Expense created by chiragrana inside Tawang event: must be counted
        {'id': 188, 'currency': 'INR', 'kind': 'expense', 'total_amount': 2148.0},
        // Settlement should be excluded from who-paid totals
        {'id': 181, 'currency': 'INR', 'kind': 'settlement', 'total_amount': 293.83},
        // Different currency should be excluded
        {'id': 200, 'currency': 'USD', 'kind': 'expense', 'total_amount': 50.0},
      ];

      final participants = <int, List<Map<String, dynamic>>>{
        143: [
          {'user_id': 'chirag', 'paid_amount': 45.0, 'share_amount': 0.0},
          {'user_id': 'rishit', 'paid_amount': 0.0, 'share_amount': 45.0},
        ],
        148: [
          {'user_id': 'chirag', 'paid_amount': 35.0, 'share_amount': 0.0},
          {'user_id': 'rishit', 'paid_amount': 0.0, 'share_amount': 35.0},
        ],
        152: [
          {'user_id': 'chirag', 'paid_amount': 7.0, 'share_amount': 0.0},
          {'user_id': 'rishit', 'paid_amount': 0.0, 'share_amount': 7.0},
        ],
        188: [
          {'user_id': 'chirag', 'paid_amount': 2148.0, 'share_amount': 306.86},
          {'user_id': 'rishit', 'paid_amount': 0.0, 'share_amount': 306.86},
          {'custom_friend_id': 'anuj', 'paid_amount': 10.0, 'share_amount': 306.85},
        ],
        181: [
          {'user_id': 'chirag', 'paid_amount': 293.83, 'share_amount': 0.0},
          {'user_id': 'rishit', 'paid_amount': 0.0, 'share_amount': 293.83},
        ],
        200: [
          {'user_id': 'chirag', 'paid_amount': 50.0, 'share_amount': 25.0},
        ],
      };

      final paid = GroupProvider.computePaidByMember(
        expenses: expenses,
        expenseParticipants: participants,
        chartCurrency: 'INR',
      );

      expect(paid['chirag'], closeTo(2235.0, 0.001));
      expect(paid['anuj'], closeTo(10.0, 0.001));
      expect(paid.containsKey('rishit'), isFalse);
    });
  });

  group('computeDonutSliceLayouts', () {
    test('keeps uniform gaps and zero overlap when tiny slices sit next to large ones', () {
      const slices = [
        RoundedDonutSlice(value: 15000, color: Colors.green),
        RoundedDonutSlice(value: 87, color: Colors.blue),
        RoundedDonutSlice(value: 3000, color: Colors.orange),
        RoundedDonutSlice(value: 1, color: Colors.red),
      ];

      final layouts = computeDonutSliceLayouts(
        slices: slices,
        midRadius: 62,
        sectionSpace: 4,
      );

      expect(layouts.length, 4);

      // Every gap between consecutive slices (including wrap-around) must be equal.
      final gaps = <double>[];
      for (int i = 0; i < layouts.length; i++) {
        final curEnd = layouts[i].startAngle + layouts[i].sweepAngle;
        final nextStart = i + 1 < layouts.length
            ? layouts[i + 1].startAngle
            : layouts.first.startAngle + 2 * math.pi;
        gaps.add(nextStart - curEnd);
      }

      for (final gap in gaps) {
        expect(gap, greaterThan(0.05));
        expect(gap, closeTo(gaps.first, 1e-9));
      }

      // Tiny slices are boosted cleanly to at least a readable minimum sweep.
      expect(layouts[1].sweepAngle, greaterThanOrEqualTo(0.064));
      expect(layouts[3].sweepAngle, greaterThanOrEqualTo(0.064));
      // Reported fraction still reflects the true data value.
      expect(layouts[1].fraction, closeTo(87 / 18088, 1e-9));
    });

    test('handles many small slices without overflowing 2*pi', () {
      final slices = List.generate(
        20,
        (i) => RoundedDonutSlice(value: i == 0 ? 1000 : 1, color: Colors.teal),
      );
      final layouts = computeDonutSliceLayouts(
        slices: slices,
        midRadius: 62,
        sectionSpace: 4,
      );

      final totalArc = layouts.fold<double>(0.0, (s, l) => s + l.sweepAngle);
      expect(totalArc, lessThan(2 * math.pi));
      for (int i = 0; i < layouts.length; i++) {
        final curEnd = layouts[i].startAngle + layouts[i].sweepAngle;
        final nextStart = i + 1 < layouts.length
            ? layouts[i + 1].startAngle
            : layouts.first.startAngle + 2 * math.pi;
        expect(nextStart - curEnd, greaterThan(0.01));
      }
    });
  });
}
