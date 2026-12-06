import 'num_parse.dart';

/// Pure debt calculation and minimum-cash-flow simplification for groups.
///
/// Debts are computed and simplified separately per currency: a debt in USD
/// is never netted against one in INR.
class DebtEdge {
  final String fromUserId;
  final String toUserId;
  final double amount;

  /// Currency code of [amount] ('' when unknown, e.g. in older tests).
  final String currency;

  const DebtEdge({
    required this.fromUserId,
    required this.toUserId,
    required this.amount,
    this.currency = '',
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DebtEdge &&
          fromUserId == other.fromUserId &&
          toUserId == other.toUserId &&
          currency == other.currency &&
          (amount - other.amount).abs() < 0.01;

  @override
  int get hashCode =>
      Object.hash(fromUserId, toUserId, currency, amount.round());
}

class DebtSimplificationResult {
  /// Edges in every currency; check [DebtEdge.currency].
  final List<DebtEdge> pairwiseDebts;
  final List<DebtEdge> simplifiedDebts;

  /// Per-member net balance in [primaryCurrency] only.
  final Map<String, double> netBalances;

  /// currency -> member -> net balance.
  final Map<String, Map<String, double>> netBalancesByCurrency;

  /// The currency [netBalances] is in ('' when there are no debts).
  final String primaryCurrency;

  const DebtSimplificationResult({
    required this.pairwiseDebts,
    required this.simplifiedDebts,
    required this.netBalances,
    this.netBalancesByCurrency = const {},
    this.primaryCurrency = '',
  });

  /// Combines per-currency results, headlining [preferredCurrency] when it
  /// has debts, otherwise the currency with the most outstanding.
  factory DebtSimplificationResult.merge(
      Map<String, DebtSimplificationResult> byCurrency,
      {String preferredCurrency = ''}) {
    final pairwise = <DebtEdge>[];
    final simplified = <DebtEdge>[];
    final nets = <String, Map<String, double>>{};
    final volume = <String, double>{};
    byCurrency.forEach((code, r) {
      pairwise.addAll(r.pairwiseDebts);
      simplified.addAll(r.simplifiedDebts);
      if (r.netBalances.isNotEmpty) nets[code] = r.netBalances;
      volume[code] = r.pairwiseDebts.fold(0.0, (s, e) => s + e.amount);
    });
    pairwise.sort((a, b) => b.amount.compareTo(a.amount));
    simplified.sort((a, b) => b.amount.compareTo(a.amount));
    String primary = preferredCurrency;
    if (!nets.containsKey(preferredCurrency) && nets.isNotEmpty) {
      primary = (volume.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value)))
          .first
          .key;
    }
    return DebtSimplificationResult(
      pairwiseDebts: pairwise,
      simplifiedDebts: simplified,
      netBalances: nets[primary] ?? const {},
      netBalancesByCurrency: nets,
      primaryCurrency: primary,
    );
  }

  int get transactionsSaved =>
      (pairwiseDebts.length - simplifiedDebts.length).clamp(0, 9999);
}

class DebtSimplificationService {
  static const double _epsilon = 0.01;

  /// Computes net pairwise debts, per-user net balances, and minimum-cash-flow
  /// simplified debts from a group's expenses, participants, and recorded
  /// group settlements.
  static DebtSimplificationResult compute({
    required List<Map<String, dynamic>> expenses,
    required Map<int, List<Map<String, dynamic>>> expenseParticipants,
    List<Map<String, dynamic>> groupPayments = const [],
    String preferredCurrency = '',
  }) {
    String codeOf(Map<String, dynamic> row) {
      final c = row['currency']?.toString() ?? '';
      return c.isEmpty ? preferredCurrency : c;
    }

    final expensesByCurrency = <String, List<Map<String, dynamic>>>{};
    for (final e in expenses) {
      expensesByCurrency.putIfAbsent(codeOf(e), () => []).add(e);
    }
    final paymentsByCurrency = <String, List<Map<String, dynamic>>>{};
    for (final p in groupPayments) {
      paymentsByCurrency.putIfAbsent(codeOf(p), () => []).add(p);
    }
    final codes = {...expensesByCurrency.keys, ...paymentsByCurrency.keys};
    if (codes.isEmpty) codes.add(preferredCurrency);

    return DebtSimplificationResult.merge({
      for (final code in codes)
        code: _computeSingleCurrency(
          currency: code,
          expenses: expensesByCurrency[code] ?? const [],
          expenseParticipants: expenseParticipants,
          groupPayments: paymentsByCurrency[code] ?? const [],
        ),
    }, preferredCurrency: preferredCurrency);
  }

  static DebtSimplificationResult _computeSingleCurrency({
    required String currency,
    required List<Map<String, dynamic>> expenses,
    required Map<int, List<Map<String, dynamic>>> expenseParticipants,
    required List<Map<String, dynamic>> groupPayments,
  }) {
    // Key: '$debtor->$creditor'
    final Map<String, double> directed = {};

    for (final exp in expenses) {
      final expId = exp['id'] as int;
      final parts = expenseParticipants[expId] ?? const [];
      final totalExpAmount = asDouble(exp['total_amount']);
      if (totalExpAmount <= 0) continue;

      for (final payer in parts) {
        final payerId = payer['user_id'] as String?;
        final paid = asDouble(payer['paid_amount']);
        if (payerId == null || paid <= _epsilon) continue;

        final ratio = (paid / totalExpAmount).clamp(0.0, 1.0);
        for (final participant in parts) {
          final partId = participant['user_id'] as String?;
          final share = asDouble(participant['share_amount']);
          if (partId == null || partId == payerId || share <= _epsilon) {
            continue;
          }
          final key = '$partId->$payerId';
          directed[key] = (directed[key] ?? 0.0) + share * ratio;
        }
      }
    }

    // Apply recorded group settlements: a payment from A to B reduces A's debt
    // to B (equivalent to adding B->A credit).
    for (final payment in groupPayments) {
      final fromId = payment['from_user_id'] as String?;
      final toId = payment['to_user_id'] as String?;
      final rawAmt = payment['amount'];
      final amount = rawAmt is num ? rawAmt.toDouble() : (double.tryParse(rawAmt?.toString() ?? '') ?? 0.0);
      if (fromId == null || toId == null || fromId == toId || amount <= 0) {
        continue;
      }
      final key = '$toId->$fromId';
      directed[key] = (directed[key] ?? 0.0) + amount;
    }

    // Net opposite directions (A->B vs B->A) into canonical pairwise debts.
    final Set<String> visitedPairs = {};
    final List<DebtEdge> pairwiseDebts = [];
    final Map<String, double> netBalances = {};

    for (final entry in directed.entries) {
      final parts = entry.key.split('->');
      final a = parts[0];
      final b = parts[1];
      final pairKey = a.compareTo(b) < 0 ? '$a|$b' : '$b|$a';
      if (!visitedPairs.add(pairKey)) continue;

      final aToB = directed['$a->$b'] ?? 0.0;
      final bToA = directed['$b->$a'] ?? 0.0;
      final diff = aToB - bToA;

      if (diff > _epsilon) {
        final rounded = _round2(diff);
        pairwiseDebts.add(DebtEdge(
            fromUserId: a, toUserId: b, amount: rounded, currency: currency));
        netBalances[a] = (netBalances[a] ?? 0.0) - rounded;
        netBalances[b] = (netBalances[b] ?? 0.0) + rounded;
      } else if (diff < -_epsilon) {
        final rounded = _round2(-diff);
        pairwiseDebts.add(DebtEdge(
            fromUserId: b, toUserId: a, amount: rounded, currency: currency));
        netBalances[b] = (netBalances[b] ?? 0.0) - rounded;
        netBalances[a] = (netBalances[a] ?? 0.0) + rounded;
      }
    }

    pairwiseDebts.sort((a, b) => b.amount.compareTo(a.amount));
    final simplifiedDebts =
        simplifyFromNetBalances(netBalances, currency: currency);

    return DebtSimplificationResult(
      pairwiseDebts: pairwiseDebts,
      simplifiedDebts: simplifiedDebts,
      netBalances: netBalances,
      netBalancesByCurrency: {if (netBalances.isNotEmpty) currency: netBalances},
      primaryCurrency: currency,
    );
  }

  /// Greedy minimum-cash-flow simplification from per-user net balances.
  /// Positive balance = creditor (is owed money). Negative = debtor (owes).
  static List<DebtEdge> simplifyFromNetBalances(
      Map<String, double> netBalances,
      {String currency = ''}) {
    final List<MapEntry<String, double>> creditors = [];
    final List<MapEntry<String, double>> debtors = [];

    for (final entry in netBalances.entries) {
      if (entry.value > _epsilon) {
        creditors.add(MapEntry(entry.key, entry.value));
      } else if (entry.value < -_epsilon) {
        debtors.add(MapEntry(entry.key, -entry.value));
      }
    }

    creditors.sort((a, b) => b.value.compareTo(a.value));
    debtors.sort((a, b) => b.value.compareTo(a.value));

    final List<DebtEdge> result = [];
    int i = 0;
    int j = 0;

    while (i < debtors.length && j < creditors.length) {
      final debtor = debtors[i];
      final creditor = creditors[j];
      final amount =
          debtor.value < creditor.value ? debtor.value : creditor.value;

      if (amount > _epsilon) {
        result.add(DebtEdge(
          fromUserId: debtor.key,
          toUserId: creditor.key,
          amount: _round2(amount),
          currency: currency,
        ));
      }

      final remDebtor = debtor.value - amount;
      final remCreditor = creditor.value - amount;

      if (remDebtor <= _epsilon) {
        i++;
      } else {
        debtors[i] = MapEntry(debtor.key, remDebtor);
      }

      if (remCreditor <= _epsilon) {
        j++;
      } else {
        creditors[j] = MapEntry(creditor.key, remCreditor);
      }
    }

    return result;
  }

  /// Builds net balances and minimum-cash-flow simplified debts from
  /// server-computed canonical pairwise debts.
  static DebtSimplificationResult fromPairwiseDebts(
      List<DebtEdge> pairwiseDebts,
      {String preferredCurrency = ''}) {
    final byCurrency = <String, List<DebtEdge>>{};
    for (final e in pairwiseDebts) {
      byCurrency.putIfAbsent(e.currency, () => []).add(e);
    }
    if (byCurrency.length > 1) {
      return DebtSimplificationResult.merge({
        for (final entry in byCurrency.entries)
          entry.key: fromPairwiseDebts(entry.value),
      }, preferredCurrency: preferredCurrency);
    }
    final currency = byCurrency.keys.isEmpty ? '' : byCurrency.keys.first;
    final cleaned = pairwiseDebts
        .where((e) => e.amount > _epsilon && e.fromUserId != e.toUserId)
        .map((e) => DebtEdge(
              fromUserId: e.fromUserId,
              toUserId: e.toUserId,
              amount: _round2(e.amount),
              currency: e.currency,
            ))
        .toList()
      ..sort((a, b) => b.amount.compareTo(a.amount));

    final Map<String, double> netBalances = {};
    for (final edge in cleaned) {
      netBalances[edge.fromUserId] =
          (netBalances[edge.fromUserId] ?? 0.0) - edge.amount;
      netBalances[edge.toUserId] =
          (netBalances[edge.toUserId] ?? 0.0) + edge.amount;
    }

    return DebtSimplificationResult(
      pairwiseDebts: cleaned,
      simplifiedDebts:
          simplifyFromNetBalances(netBalances, currency: currency),
      netBalances: netBalances,
      netBalancesByCurrency: {if (netBalances.isNotEmpty) currency: netBalances},
      primaryCurrency: currency,
    );
  }

  /// Computes pairwise & simplified debts restricted strictly to edges between
  /// the selected [memberIds].
  static DebtSimplificationResult simplifyForMembers({
    required List<DebtEdge> pairwiseDebts,
    required Set<String> memberIds,
    String preferredCurrency = '',
  }) {
    if (memberIds.length < 2) {
      return const DebtSimplificationResult(
        pairwiseDebts: [],
        simplifiedDebts: [],
        netBalances: {},
      );
    }
    final filtered = pairwiseDebts
        .where((e) =>
            memberIds.contains(e.fromUserId) && memberIds.contains(e.toUserId))
        .toList();
    return fromPairwiseDebts(filtered, preferredCurrency: preferredCurrency);
  }


  static double _round2(double v) => (v * 100).roundToDouble() / 100.0;
}
