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

/// Pure line-item input for [SplitCalculator.allocateBillEntries].
class BillSplitLine {
  final int amountCents;
  final bool isTax;
  final bool isDiscount;
  final List<String> assigneeKeys;

  const BillSplitLine({
    required this.amountCents,
    required this.assigneeKeys,
    this.isTax = false,
    this.isDiscount = false,
  });

  bool get isExtraCharge => isTax || isDiscount;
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
    bool allowSingleParticipant = false,
  }) {
    if (totalCents <= 0) {
      throw const SplitValidationException(
          'Enter an amount greater than zero.');
    }
    final uniqueKeys = <String>[];
    for (final k in keys) {
      if (!uniqueKeys.contains(k)) uniqueKeys.add(k);
    }
    if (uniqueKeys.isEmpty ||
        (!allowSingleParticipant && uniqueKeys.length < 2)) {
      throw const SplitValidationException(
          'Add at least one other person to split with.');
    }

    if (uniqueKeys.length == 1 && allowSingleParticipant) {
      final only = uniqueKeys.first;
      return SplitResult(
        totalCents: totalCents,
        shareCents: {only: totalCents},
        paidCents: {only: totalCents},
      );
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

  /// Allocates itemized bill lines across [participantKeys] in integer cents.
  ///
  /// Regular items are split equally among their [BillSplitLine.assigneeKeys].
  /// When [proportionalExtras] is `true`, taxes and discounts are split
  /// proportionally to each assignee's item subtotal (e.g. if someone ordered
  /// 75% of the food, they get 75% of the tax and 75% of the discount). Falls
  /// back to equal weights if no items are assigned to those people yet.
  static Map<String, int> allocateBillEntries({
    required List<String> participantKeys,
    required List<BillSplitLine> entries,
    bool proportionalExtras = true,
  }) {
    final uniqueKeys = <String>[];
    for (final k in participantKeys) {
      if (!uniqueKeys.contains(k)) uniqueKeys.add(k);
    }
    final itemCents = <String, int>{for (final k in uniqueKeys) k: 0};
    final netCents = <String, int>{for (final k in uniqueKeys) k: 0};
    if (uniqueKeys.isEmpty || entries.isEmpty) return netCents;

    List<String> validAssignees(List<String> raw) {
      final out = <String>[];
      for (final k in raw) {
        if (uniqueKeys.contains(k) && !out.contains(k)) out.add(k);
      }
      return out;
    }

    // Pass 1: regular items (equal split among assignees).
    for (final entry in entries) {
      if (entry.isExtraCharge || entry.amountCents <= 0) continue;
      final assignees = validAssignees(entry.assigneeKeys);
      if (assignees.isEmpty) continue;
      final parts = Money.allocate(
        entry.amountCents,
        List<num>.filled(assignees.length, 1),
      );
      for (int i = 0; i < assignees.length; i++) {
        final k = assignees[i];
        itemCents[k] = (itemCents[k] ?? 0) + parts[i];
        netCents[k] = (netCents[k] ?? 0) + parts[i];
      }
    }

    // Pass 2: taxes & discounts (proportional to item subtotals, or equal).
    for (final entry in entries) {
      if (!entry.isExtraCharge || entry.amountCents <= 0) continue;
      final assignees = validAssignees(entry.assigneeKeys);
      if (assignees.isEmpty) continue;

      List<num> weights = List<num>.filled(assignees.length, 1);
      if (proportionalExtras) {
        final itemWeights = [for (final k in assignees) itemCents[k] ?? 0];
        final weightSum = itemWeights.fold<int>(0, (s, w) => s + w);
        if (weightSum > 0) {
          weights = itemWeights;
        }
      }

      final parts = Money.allocate(entry.amountCents, weights);
      for (int i = 0; i < assignees.length; i++) {
        final k = assignees[i];
        if (entry.isDiscount) {
          netCents[k] = (netCents[k] ?? 0) - parts[i];
        } else {
          netCents[k] = (netCents[k] ?? 0) + parts[i];
        }
      }
    }

    // Clamp individual shares at 0 (in case a discount exceeded one person's items).
    for (final k in uniqueKeys) {
      if ((netCents[k] ?? 0) < 0) netCents[k] = 0;
    }

    // Reconcile rounding/clamping when all entries are assigned so total matches.
    final allAssigned = entries.every((e) => validAssignees(e.assigneeKeys).isNotEmpty);
    if (allAssigned) {
      int rawTotal = 0;
      for (final e in entries) {
        rawTotal += e.isDiscount ? -e.amountCents : e.amountCents;
      }
      final target = rawTotal > 0 ? rawTotal : 0;
      final currentSum = netCents.values.fold<int>(0, (s, v) => s + v);
      int diff = target - currentSum;
      final adjustable = uniqueKeys.where((k) => (netCents[k] ?? 0) > 0).toList();
      final targets = adjustable.isNotEmpty ? adjustable : uniqueKeys;
      int idx = 0;
      while (diff != 0 && targets.isNotEmpty) {
        final k = targets[idx % targets.length];
        if (diff > 0) {
          netCents[k] = (netCents[k] ?? 0) + 1;
          diff--;
        } else if ((netCents[k] ?? 0) > 0) {
          netCents[k] = (netCents[k] ?? 0) - 1;
          diff++;
        } else {
          break;
        }
        idx++;
      }
    }

    return netCents;
  }
}
