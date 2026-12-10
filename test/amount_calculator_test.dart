import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/services/amount_calculator.dart';
import 'package:shaire/services/money.dart';
import 'package:shaire/services/split_calculator.dart';
import 'package:shaire/widgets/split_options_widget.dart' show SplitType;

void main() {
  group('AmountCalculator.evaluate', () {
    test('evaluates plain numbers and whitespace', () {
      expect(AmountCalculator.evaluate('42'), 42.0);
      expect(AmountCalculator.evaluate(' 12.50 '), 12.5);
      expect(AmountCalculator.evaluate('.75'), 0.75);
      expect(AmountCalculator.evaluate('5.'), 5.0);
    });

    test('evaluates arithmetic expressions with operator precedence', () {
      expect(AmountCalculator.evaluate('50 + 25'), 75.0);
      expect(AmountCalculator.evaluate('100 - 37.5'), 62.5);
      expect(AmountCalculator.evaluate('10 + 2 * 5'), 20.0);
      expect(AmountCalculator.evaluate('(10 + 2) * 5'), 60.0);
      expect(AmountCalculator.evaluate('100 / 4 + 25'), 50.0);
      expect(AmountCalculator.evaluate('100 ÷ 4 × 2'), 50.0);
      expect(AmountCalculator.evaluate('50 − 10'), 40.0);
      expect(AmountCalculator.evaluate('-5 + 20'), 15.0);
      expect(AmountCalculator.evaluate('-(10 + 5) + 30'), 15.0);
    });

    test('returns null for empty, malformed, incomplete, or div-by-zero', () {
      expect(AmountCalculator.evaluate(''), isNull);
      expect(AmountCalculator.evaluate('   '), isNull);
      expect(AmountCalculator.evaluate(null), isNull);
      expect(AmountCalculator.evaluate('50+'), isNull);
      expect(AmountCalculator.evaluate('(10+5'), isNull);
      expect(AmountCalculator.evaluate('10+5)'), isNull);
      expect(AmountCalculator.evaluate('()'), isNull);
      expect(AmountCalculator.evaluate('10 / 0'), isNull);
      expect(AmountCalculator.evaluate('12.3.4'), isNull);
      expect(AmountCalculator.evaluate('10 20'), isNull);
      expect(AmountCalculator.evaluate('abc'), isNull);
    });
  });

  group('AmountCalculator controller helpers', () {
    test('resolveController evaluates expressions into 2dp text', () {
      final ctrl = TextEditingController(text: '100/4 + 25');
      expect(AmountCalculator.resolveController(ctrl), isTrue);
      expect(ctrl.text, '50.00');

      // Plain number should not be rewritten.
      ctrl.text = '50';
      expect(AmountCalculator.resolveController(ctrl), isFalse);
      expect(ctrl.text, '50');
      ctrl.dispose();
    });

    test('insertToken inserts at cursor and updates selection', () {
      final ctrl = TextEditingController(text: '5025');
      ctrl.selection = const TextSelection.collapsed(offset: 2);
      AmountCalculator.insertToken(ctrl, '+');
      expect(ctrl.text, '50+25');
      expect(ctrl.selection.baseOffset, 3);
      ctrl.dispose();
    });
  });

  group('Money & SplitCalculator with expressions', () {
    test('Money.parseCents evaluates arithmetic expressions', () {
      expect(Money.parseCents('50+25.5'), 7550);
      expect(Money.parseCents('100/3'), 3333);
      expect(Money.parseCents('100+'), isNull);
    });

    test('SplitCalculator.compute accepts expressions in total and manual shares',
        () {
      final res = SplitCalculator.compute(
        totalCents: Money.parseCents('60 + 40')!,
        keys: const ['you', 'a'],
        splitType: SplitType.manual,
        manualInputs: const {'you': '30 + 10', 'a': '20 * 3'},
      );
      expect(res.totalCents, 10000);
      expect(res.shareCents, {'you': 4000, 'a': 6000});
    });
  });
}
