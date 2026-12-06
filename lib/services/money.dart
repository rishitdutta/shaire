/// Money helpers.
///
/// Split arithmetic is done in integer minor units ("cents") so that shares
/// always add up to the bill exactly. Balances are kept per currency: a
/// `Map<String, double>` from currency code to net amount, where a positive
/// value means the other side owes *you*.
class Money {
  Money._();

  static int toCents(double value) => (value * 100).round();

  static double fromCents(int cents) => cents / 100.0;

  static double round2(double value) => (value * 100).roundToDouble() / 100.0;

  /// Parses user input ("12.5", " 3 ", "") into cents; null when not a number.
  static int? parseCents(String? raw) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) return null;
    final value = double.tryParse(text);
    if (value == null || value.isNaN || value.isInfinite) return null;
    return toCents(value);
  }

  /// Splits [totalCents] in proportion to [weights] using the largest
  /// remainder method, so the parts always sum to [totalCents] exactly.
  /// Ties go to the earliest entry, which keeps results deterministic.
  static List<int> allocate(int totalCents, List<num> weights) {
    if (weights.isEmpty) return const [];
    final double weightSum =
        weights.fold<double>(0, (sum, w) => sum + (w > 0 ? w.toDouble() : 0));
    if (weightSum <= 0) {
      return allocate(totalCents, List<num>.filled(weights.length, 1));
    }
    final parts = <int>[];
    final remainders = <MapEntry<int, double>>[];
    int assigned = 0;
    for (var i = 0; i < weights.length; i++) {
      final w = weights[i] > 0 ? weights[i].toDouble() : 0.0;
      final exact = totalCents * w / weightSum;
      final floor = exact.floor();
      parts.add(floor);
      assigned += floor;
      remainders.add(MapEntry(i, exact - floor));
    }
    remainders.sort((a, b) {
      final cmp = b.value.compareTo(a.value);
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });
    var left = totalCents - assigned;
    var idx = 0;
    while (left > 0 && remainders.isNotEmpty) {
      parts[remainders[idx % remainders.length].key] += 1;
      left--;
      idx++;
    }
    return parts;
  }
}

/// Helpers for per-currency net balances (`currency code -> net`).
class CurrencyBalances {
  CurrencyBalances._();

  /// Amounts smaller than this are treated as settled.
  static const double epsilon = 0.005;

  static void add(Map<String, double> nets, String currency, double delta) {
    final code = currency.isEmpty ? 'INR' : currency;
    nets[code] = (nets[code] ?? 0.0) + delta;
  }

  /// Rounded to cents, with settled (near-zero) currencies removed.
  static Map<String, double> cleaned(Map<String, double> nets) {
    final out = <String, double>{};
    nets.forEach((code, value) {
      final rounded = Money.round2(value);
      if (rounded.abs() >= 0.01) out[code] = rounded;
    });
    return out;
  }

  static bool isSettled(Map<String, double> nets) => cleaned(nets).isEmpty;

  /// The currency to headline: [preferred] when it has a balance, otherwise
  /// the currency with the largest balance, otherwise [preferred].
  static String primary(Map<String, double> nets, String preferred) {
    final clean = cleaned(nets);
    if (clean.containsKey(preferred) || clean.isEmpty) return preferred;
    final sorted = clean.entries.toList()
      ..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
    return sorted.first.key;
  }

  /// Non-zero balances other than [primaryCode], largest first.
  static List<MapEntry<String, double>> others(
      Map<String, double> nets, String primaryCode) {
    return cleaned(nets)
        .entries
        .where((e) => e.key != primaryCode)
        .toList()
      ..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
  }

  /// The legacy `{youOwe, youAreOwed}` pair for one currency.
  static Map<String, double> owePair(double net) => {
        'youOwe': net < -epsilon ? Money.round2(-net) : 0.0,
        'youAreOwed': net > epsilon ? Money.round2(net) : 0.0,
      };
}
