import '../widgets/split_options_widget.dart' show SplitType;
import 'money.dart';

/// Thrown when a split cannot be saved as entered. [message] is shown to the
/// user as-is.
class SplitValidationException implements Exception {
  final String message;
  const SplitValidationException(this.message);

  @override
  String toString() => message;
}

/// The result of a split: per-participant share and paid amounts in cents.
/// Both maps always sum to [totalCents] exactly.
class SplitResult {
  final int totalCents;
  final Map<String, int> shareCents;
  final Map<String, int> paidCents;

  const SplitResult({
    required this.totalCents,
    required this.shareCents,
    required this.paidCents,
  });

  double share(String key) => Money.fromCents(shareCents[key] ?? 0);
  double paid(String key) => Money.fromCents(paidCents[key] ?? 0);
}

/// Pure, testable split arithmetic for the add-expense screen.
///
/// Participants are identified by opaque keys (the screen uses `'you'` and
/// contact ids). Every amount is handled in integer cents so shares add up to
/// the bill exactly; blank inputs count as zero, and a split that does not add
/// up is rejected rather than saved.
class SplitCalculator {
  SplitCalculator._();

  /// Percentages may be off by at most this much (e.g. 33.33 × 3 = 99.99).
  static const double percentTolerance = 0.011;

  /// Sum of the entered manual amounts, in cents (blank = 0).
  static int enteredManualCents(
      List<String> keys, Map<String, String> manualInputs) {
    var sum = 0;
    for (final k in keys) {
      sum += Money.parseCents(manualInputs[k]) ?? 0;
    }
    return sum;
  }

  /// Sum of the entered percentages (blank = 0).
  static double enteredPercent(
      List<String> keys, Map<String, String> percentInputs) {
    var sum = 0.0;
    for (final k in keys) {
      sum += double.tryParse(percentInputs[k]?.trim() ?? '') ?? 0.0;
    }
    return sum;
  }

  /// Equal shares of [totalCents] across [keys]; leftover cents go to the
  /// first keys in order.
  static Map<String, int> equalShares(int totalCents, List<String> keys) {
    final parts = Money.allocate(totalCents, List<num>.filled(keys.length, 1));
    return {for (var i = 0; i < keys.length; i++) keys[i]: parts[i]};
  }

  static SplitResult compute({
    required int totalCents,
    required List<String> keys,
    required SplitType splitType,
    Map<String, String> manualInputs = const {},
    Map<String, String> percentInputs = const {},
    String payerKey = 'you',
    Map<String, double>? multiPayerAmounts,
  }) {
    if (totalCents <= 0) {
      throw const SplitValidationException(
          'Enter an amount greater than zero.');
    }
    final uniqueKeys = <String>[];
    for (final k in keys) {
      if (!uniqueKeys.contains(k)) uniqueKeys.add(k);
    }
    if (uniqueKeys.length < 2) {
      throw const SplitValidationException(
          'Add at least one other person to split with.');
    }

    final Map<String, int> shares;
    switch (splitType) {
      case SplitType.equal:
        shares = equalShares(totalCents, uniqueKeys);
        break;
      case SplitType.manual:
        shares = {};
        for (final k in uniqueKeys) {
          final cents = Money.parseCents(manualInputs[k]) ?? 0;
          if (cents < 0) {
            throw const SplitValidationException(
                'Shares cannot be negative.');
          }
          shares[k] = cents;
        }
        final sum = shares.values.fold<int>(0, (s, v) => s + v);
        if (sum != totalCents) {
          final diff = totalCents - sum;
          final amount = Money.fromCents(diff.abs()).toStringAsFixed(2);
          throw SplitValidationException(diff > 0
              ? 'Shares are $amount short of the total. Assign the rest before saving.'
              : 'Shares are $amount over the total. Reduce them before saving.');
        }
        break;
      case SplitType.percentage:
        final pcts = <double>[];
        for (final k in uniqueKeys) {
          final p = double.tryParse(percentInputs[k]?.trim() ?? '') ?? 0.0;
          if (p < 0) {
            throw const SplitValidationException(
                'Percentages cannot be negative.');
          }
          pcts.add(p);
        }
        final pctSum = pcts.fold<double>(0, (s, v) => s + v);
        if ((pctSum - 100).abs() > percentTolerance) {
          throw SplitValidationException(
              'Percentages add up to ${pctSum.toStringAsFixed(2)}%, not 100%.');
        }
        final parts = Money.allocate(totalCents, pcts);
        shares = {
          for (var i = 0; i < uniqueKeys.length; i++) uniqueKeys[i]: parts[i]
        };
        break;
    }

    final Map<String, int> paid = {for (final k in uniqueKeys) k: 0};
    if (multiPayerAmounts != null) {
      final entries = multiPayerAmounts.entries
          .where((e) => uniqueKeys.contains(e.key))
          .map((e) => MapEntry(e.key, Money.toCents(e.value)))
          .where((e) => e.value != 0)
          .toList();
      if (entries.any((e) => e.value < 0)) {
        throw const SplitValidationException(
            'Paid amounts cannot be negative.');
      }
      if (entries.isEmpty) {
        throw const SplitValidationException('Enter who paid and how much.');
      }
      for (final e in entries) {
        paid[e.key] = e.value;
      }
      final sum = entries.fold<int>(0, (s, e) => s + e.value);
      final diff = totalCents - sum;
      // Absorb sub-cent rounding (at most one cent per payer) into the
      // largest payer; anything bigger is a real mismatch.
      if (diff != 0 && diff.abs() <= entries.length) {
        entries.sort((a, b) => b.value.compareTo(a.value));
        paid[entries.first.key] = paid[entries.first.key]! + diff;
      } else if (diff != 0) {
        final amount = Money.fromCents(diff.abs()).toStringAsFixed(2);
        throw SplitValidationException(diff > 0
            ? 'Payers cover $amount less than the total.'
            : 'Payers cover $amount more than the total.');
      }
    } else {
      final payer = uniqueKeys.contains(payerKey) ? payerKey : uniqueKeys.first;
      paid[payer] = totalCents;
    }

    return SplitResult(totalCents: totalCents, shareCents: shares, paidCents: paid);
  }
}
