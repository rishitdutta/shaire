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

    test('allowSingleParticipant supports personal expenses', () {
      final r = SplitCalculator.compute(
        totalCents: 2450,
        keys: const ['you'],
        splitType: SplitType.equal,
        allowSingleParticipant: true,
      );
      expect(r.shareCents, {'you': 2450});
      expect(r.paidCents, {'you': 2450});
    });
  });

  group('SplitCalculator.allocateBillEntries', () {
    test('splits taxes and discounts proportionally to order percentages (75% / 25%)', () {
      // Alice ordered 75.00 (75%) and Bob ordered 25.00 (25%).
      // Tax is 20.00 -> Alice 15.00, Bob 5.00.
      // Discount is 12.00 -> Alice -9.00, Bob -3.00.
      // Net: Alice = 75 + 15 - 9 = 81.00, Bob = 25 + 5 - 3 = 27.00 (total 108.00).
      final shares = SplitCalculator.allocateBillEntries(
        participantKeys: const ['alice', 'bob'],
        proportionalExtras: true,
        entries: const [
          BillSplitLine(amountCents: 7500, assigneeKeys: ['alice']),
          BillSplitLine(amountCents: 2500, assigneeKeys: ['bob']),
          BillSplitLine(
            amountCents: 2000,
            assigneeKeys: ['alice', 'bob'],
            isTax: true,
          ),
          BillSplitLine(
            amountCents: 1200,
            assigneeKeys: ['alice', 'bob'],
            isDiscount: true,
          ),
        ],
      );
      expect(shares['alice'], 8100);
      expect(shares['bob'], 2700);
      expect(_sum(shares), 10800);
    });

    test('splits taxes and discounts equally when proportionalExtras is false', () {
      final shares = SplitCalculator.allocateBillEntries(
        participantKeys: const ['alice', 'bob'],
        proportionalExtras: false,
        entries: const [
          BillSplitLine(amountCents: 7500, assigneeKeys: ['alice']),
          BillSplitLine(amountCents: 2500, assigneeKeys: ['bob']),
          BillSplitLine(
            amountCents: 2000,
            assigneeKeys: ['alice', 'bob'],
            isTax: true,
          ),
          BillSplitLine(
            amountCents: 1200,
            assigneeKeys: ['alice', 'bob'],
            isDiscount: true,
          ),
        ],
      );
      // Equal extras: +10.00 - 6.00 = +4.00 each -> Alice 79.00, Bob 29.00.
      expect(shares['alice'], 7900);
      expect(shares['bob'], 2900);
      expect(_sum(shares), 10800);
    });

    test('falls back to equal split when extras have assignees with zero item subtotal', () {
      final shares = SplitCalculator.allocateBillEntries(
        participantKeys: const ['alice', 'bob'],
        proportionalExtras: true,
        entries: const [
          BillSplitLine(
            amountCents: 1000,
            assigneeKeys: ['alice', 'bob'],
            isTax: true,
          ),
        ],
      );
      expect(shares, {'alice': 500, 'bob': 500});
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
