import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/money.dart';

class CurrencyProvider extends ChangeNotifier {
  CurrencyProvider() : _isHome = true;

  /// A provider for one expense's currency (e.g. scoped around the
  /// add-expense form). It never changes the user's [homeCode].
  CurrencyProvider.fixed(String code) : _isHome = false {
    if (availableCurrencies.containsKey(code)) {
      _currencyCode = code;
      _currencySymbol = availableCurrencies[code]!;
    }
  }

  final bool _isHome;

  // Default currency is Indian Rupee
  String _currencySymbol = '₹';
  String _currencyCode = 'INR';

  /// The signed-in user's chosen currency, readable outside the widget tree
  /// (providers use it to decide which balance to headline).
  static String homeCode = 'INR';

  // Common currency symbols
  static const Map<String, String> availableCurrencies = {
    'INR': '₹', // Indian Rupee (default)
    'USD': '\$', // US Dollar
    'EUR': '€', // Euro
    'GBP': '£', // British Pound
    'JPY': '¥', // Japanese Yen
    'AUD': 'A\$', // Australian Dollar
    'CAD': 'C\$', // Canadian Dollar
  };

  String get currencySymbol => _currencySymbol;
  String get currencyCode => _currencyCode;

  void setCurrency(String currencyCode) {
    if (availableCurrencies.containsKey(currencyCode)) {
      _currencySymbol = availableCurrencies[currencyCode]!;
      _currencyCode = currencyCode;
      if (_isHome) homeCode = currencyCode;
      notifyListeners();
    }
  }

  /// Adopts the currency saved on the user's profile (no-op when unchanged).
  void syncFromProfile(String? code) {
    if (code == null || code == _currencyCode) return;
    if (!availableCurrencies.containsKey(code)) return;
    _currencySymbol = availableCurrencies[code]!;
    _currencyCode = code;
    if (_isHome) homeCode = code;
    // Called from a ProxyProvider update during build: notify after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => notifyListeners());
  }

  /// Symbol for any currency code; unknown codes show as "XYZ ".
  static String symbolFor(String? code) {
    final c = (code == null || code.isEmpty) ? homeCode : code;
    return availableCurrencies[c] ?? '$c ';
  }

  /// "₹1,487.00" / "-₹2,249.69": sign before the symbol, thousands grouping
  /// (lakh grouping for INR), always two decimals.
  static String _formatWithSymbol(double amount, String symbol, String? code) {
    final resolved = (code == null || code.isEmpty) ? homeCode : code;
    final fmt = NumberFormat('#,##0.00', resolved == 'INR' ? 'en_IN' : 'en_US');
    final rounded = (amount.abs() * 100).round() / 100;
    final sign = (amount < 0 && rounded > 0) ? '-' : '';
    return '$sign$symbol${fmt.format(rounded)}';
  }

  static String formatAmountIn(double amount, String? code) =>
      _formatWithSymbol(amount, symbolFor(code), code);

  /// Format an amount in the user's currency. Use [formatIn] for amounts
  /// that belong to a specific expense or balance.
  String format(double amount) =>
      _formatWithSymbol(amount, _currencySymbol, _currencyCode);

  /// Format an amount in the given currency (falls back to the user's).
  String formatIn(double amount, String? code) => formatAmountIn(amount, code);

  /// Absolute values of every non-zero balance, headline currency first:
  /// "₹500.00 + \$20.00". Empty string when everything is settled.
  String formatNets(Map<String, double> nets, {String? primaryCode}) {
    final primary = primaryCode ?? CurrencyBalances.primary(nets, _currencyCode);
    final clean = CurrencyBalances.cleaned(nets);
    final parts = <String>[
      if (clean.containsKey(primary)) formatIn(clean[primary]!.abs(), primary),
      for (final e in CurrencyBalances.others(nets, primary))
        formatIn(e.value.abs(), e.key),
    ];
    return parts.join(' + ');
  }

  /// "+ \$20.00 owed to you · + €5.00 you owe" for the currencies other
  /// than [primaryCode]; empty when there are none.
  String otherCurrenciesLabel(Map<String, double> nets, String primaryCode) {
    final others = CurrencyBalances.others(nets, primaryCode);
    return others
        .map((e) =>
            '${formatIn(e.value.abs(), e.key)} ${e.value > 0 ? 'owed to you' : 'you owe'}')
        .join(' · ');
  }
}
