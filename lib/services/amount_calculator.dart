import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Parses and evaluates arithmetic expressions entered into amount inputs.
///
/// Supports `+`, `-`, `*` (`×`), `/` (`÷`), parentheses `(...)`, unary `+`/`-`,
/// decimals, and whitespace with standard operator precedence.
class AmountCalculator {
  AmountCalculator._();

  static final RegExp _operatorPattern = RegExp(r'[+\-*/()×÷−]');

  /// Input formatter that allows numbers, decimals, whitespace, parentheses,
  /// and arithmetic operators.
  static final TextInputFormatter inputFormatter =
      FilteringTextInputFormatter.allow(RegExp(r'[0-9+\-*/().\s×÷−]'));

  /// Returns true when [raw] contains an arithmetic operator or parenthesis.
  static bool isExpression(String? raw) {
    if (raw == null) return false;
    return _operatorPattern.hasMatch(raw.trim());
  }

  /// Evaluates [raw] as a number or arithmetic expression.
  ///
  /// Returns `null` for empty, malformed, incomplete (e.g. `"50+"`),
  /// non-finite, or division-by-zero inputs.
  static double? evaluate(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;

    // Fast path for plain numbers.
    if (!_operatorPattern.hasMatch(trimmed)) {
      final plain = double.tryParse(trimmed);
      if (plain == null || !plain.isFinite || plain.abs() > 1e12) return null;
      return plain;
    }

    final normalized = trimmed
        .replaceAll('×', '*')
        .replaceAll('÷', '/')
        .replaceAll('−', '-');

    final parser = _ExprParser(normalized);
    final result = parser.parse();
    if (result == null || !result.isFinite || result.abs() > 1e12) {
      return null;
    }
    return result;
  }

  /// Rounds [value] to two decimal places matching cent rounding.
  static String formatAmount(double value) {
    final cents = (value * 100).round();
    return (cents / 100.0).toStringAsFixed(2);
  }

  /// Evaluates [controller.text] if it is a valid expression and replaces the
  /// field's text with the formatted result. Returns true if replaced.
  static bool resolveController(TextEditingController controller) {
    final raw = controller.text;
    if (!isExpression(raw)) return false;
    final value = evaluate(raw);
    if (value == null) return false;

    final formatted = formatAmount(value);
    controller.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    return true;
  }

  /// Inserts an operator or parenthesis [token] at the controller's current
  /// cursor/selection, or appends it when the selection is invalid.
  static void insertToken(TextEditingController controller, String token) {
    final value = controller.value;
    final text = value.text;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;

    final nextText = text.replaceRange(start, end, token);
    final nextOffset = start + token.length;
    controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
  }
}

class _ExprParser {
  final String _input;
  int _pos = 0;

  _ExprParser(this._input);

  double? parse() {
    final value = _parseExpression();
    _skipWhitespace();
    if (value == null || _pos != _input.length) return null;
    return value;
  }

  void _skipWhitespace() {
    while (_pos < _input.length && _input[_pos].trim().isEmpty) {
      _pos++;
    }
  }

  double? _parseExpression() {
    final first = _parseTerm();
    if (first == null) return null;
    double left = first;

    while (true) {
      _skipWhitespace();
      if (_pos >= _input.length) break;
      final op = _input[_pos];
      if (op != '+' && op != '-') break;
      _pos++;
      final right = _parseTerm();
      if (right == null) return null;
      left = op == '+' ? left + right : left - right;
    }
    return left;
  }

  double? _parseTerm() {
    final first = _parseFactor();
    if (first == null) return null;
    double left = first;

    while (true) {
      _skipWhitespace();
      if (_pos >= _input.length) break;
      final op = _input[_pos];
      if (op != '*' && op != '/') break;
      _pos++;
      final right = _parseFactor();
      if (right == null) return null;
      if (op == '/') {
        if (right == 0) return null;
        left = left / right;
      } else {
        left = left * right;
      }
    }
    return left;
  }

  double? _parseFactor() {
    _skipWhitespace();
    if (_pos >= _input.length) return null;

    final ch = _input[_pos];
    if (ch == '+' || ch == '-') {
      _pos++;
      final inner = _parseFactor();
      if (inner == null) return null;
      return ch == '-' ? -inner : inner;
    }

    if (ch == '(') {
      _pos++;
      final inner = _parseExpression();
      _skipWhitespace();
      if (inner == null || _pos >= _input.length || _input[_pos] != ')') {
        return null;
      }
      _pos++;
      return inner;
    }

    return _parseNumber();
  }

  double? _parseNumber() {
    _skipWhitespace();
    final start = _pos;
    var hasDigit = false;
    var hasDot = false;

    while (_pos < _input.length) {
      final code = _input.codeUnitAt(_pos);
      if (code >= 48 && code <= 57) {
        hasDigit = true;
        _pos++;
      } else if (code == 46 && !hasDot) {
        hasDot = true;
        _pos++;
      } else {
        break;
      }
    }

    if (!hasDigit) return null;
    return double.tryParse(_input.substring(start, _pos));
  }
}
