import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/services/money.dart';
import 'package:shaire/services/split_calculator.dart';
import 'package:shaire/widgets/split_options_widget.dart' show SplitType;

int _sum(Map<String, int> m) => m.values.fold(0, (s, v) => s + v);

void main() {
  group('Money.allocate', () {
    test('always sums to the total', () {
      for (final total in [1, 2, 99, 100, 10000, 33333]) {
        for (final n in [1, 2, 3, 7]) {
          final parts = Money.allocate(total, List.filled(n, 1));
          expect(parts.fold<int>(0, (s, v) => s + v), total);
          expect(parts.reduce((a, b) => a > b ? a : b) -
                  parts.reduce((a, b) => a < b ? a : b),
              lessThanOrEqualTo(1));
        }
      }
    });

    test('is proportional to weights', () {
      expect(Money.allocate(1000, [50, 30, 20]), [500, 300, 200]);
      expect(Money.allocate(100, [1, 1, 1]), [34, 33, 33]);
    });
  });

  group('SplitCalculator', () {
    const keys = ['you', 'a', 'b'];

    test('equal split of 100 three ways sums to exactly 100.00', () {
      final r = SplitCalculator.compute(
          totalCents: 10000, keys: keys, splitType: SplitType.equal);
      expect(_sum(r.shareCents), 10000);
      expect(r.shareCents.values.toSet(), {3334, 3333});
      expect(r.paidCents['you'], 10000);
      expect(_sum(r.paidCents), 10000);
    });

    test('manual split must add up to the total', () {
      expect(
        () => SplitCalculator.compute(
          totalCents: 10000,
          keys: keys,
          splitType: SplitType.manual,
          manualInputs: {'you': '50', 'a': '30', 'b': ''},
        ),
        throwsA(isA<SplitValidationException>()),
      );
      final ok = SplitCalculator.compute(
        totalCents: 10000,
        keys: keys,
        splitType: SplitType.manual,
        manualInputs: {'you': '50', 'a': '30', 'b': '20.00'},
      );
      expect(ok.shareCents, {'you': 5000, 'a': 3000, 'b': 2000});
    });

    test('percentage split must total 100 and rounds to exact cents', () {
      expect(
        () => SplitCalculator.compute(
          totalCents: 10000,
          keys: keys,
          splitType: SplitType.percentage,
          percentInputs: {'you': '50', 'a': '30', 'b': '10'},
        ),
        throwsA(isA<SplitValidationException>()),
      );
      final r = SplitCalculator.compute(
        totalCents: 1000,
        keys: keys,
        splitType: SplitType.percentage,
        percentInputs: {'you': '33.33', 'a': '33.33', 'b': '33.34'},
      );
      expect(_sum(r.shareCents), 1000);
    });

    test('zero amount and solo expenses are rejected', () {
      expect(
        () => SplitCalculator.compute(
            totalCents: 0, keys: keys, splitType: SplitType.equal),
        throwsA(isA<SplitValidationException>()),
      );
      expect(
        () => SplitCalculator.compute(
            totalCents: 500, keys: const ['you'], splitType: SplitType.equal),
        throwsA(isA<SplitValidationException>()),
      );
    });

    test('multiple payers must cover the total', () {
      expect(
        () => SplitCalculator.compute(
          totalCents: 10000,
          keys: keys,
          splitType: SplitType.equal,
          multiPayerAmounts: {'you': 60, 'a': 30},
        ),
        throwsA(isA<SplitValidationException>()),
      );
      final r = SplitCalculator.compute(
        totalCents: 10000,
        keys: keys,
        splitType: SplitType.equal,
        multiPayerAmounts: {'you': 60, 'a': 40},
      );
      expect(r.paidCents, {'you': 6000, 'a': 4000, 'b': 0});
    });

    test('single payer other than you', () {
      final r = SplitCalculator.compute(
        totalCents: 900,
        keys: keys,
        splitType: SplitType.equal,
        payerKey: 'b',
      );
      expect(r.paidCents, {'you': 0, 'a': 0, 'b': 900});
    });
  });

  group('CurrencyBalances', () {
    test('primary prefers home currency, else the largest', () {
      expect(CurrencyBalances.primary({'USD': 20, 'INR': 5}, 'INR'), 'INR');
      expect(CurrencyBalances.primary({'USD': 20, 'EUR': -50}, 'INR'), 'EUR');
      expect(CurrencyBalances.primary({}, 'INR'), 'INR');
      expect(CurrencyBalances.primary({'INR': 0.001, 'USD': 3}, 'INR'), 'USD');
    });
  });
}
