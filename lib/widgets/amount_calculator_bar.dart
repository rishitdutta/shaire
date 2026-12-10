import 'package:flutter/material.dart';
import '../services/amount_calculator.dart';

/// Compact arithmetic operator toolbar (`+`, `-`, `×`, `÷`, `(`, `)`) and
/// live `= result` pill for amount inputs.
///
/// Designed to sit inside a [TextFieldTapRegion] alongside the active amount
/// field so tapping operators keeps the soft keyboard and focus intact.
class AmountCalculatorBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? currencySymbol;
  final VoidCallback? onChanged;

  const AmountCalculatorBar({
    super.key,
    required this.controller,
    this.focusNode,
    this.currencySymbol,
    this.onChanged,
  });

  static const _operators = <(String label, String token)>[
    ('+', '+'),
    ('-', '-'),
    ('×', '*'),
    ('÷', '/'),
    ('(', '('),
    (')', ')'),
  ];

  void _insert(String token) {
    AmountCalculator.insertToken(controller, token);
    focusNode?.requestFocus();
    onChanged?.call();
  }

  void _resolve() {
    if (AmountCalculator.resolveController(controller)) {
      onChanged?.call();
    }
    focusNode?.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return GestureDetector(
      // Swallow stray taps between buttons so ancestor unfocus detectors
      // don't dismiss the keyboard while using the calculator bar.
      onTap: () => focusNode?.requestFocus(),
      behavior: HitTestBehavior.opaque,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          final isExpr = AmountCalculator.isExpression(value.text);
          final evaluated =
              isExpr ? AmountCalculator.evaluate(value.text) : null;
          final symbol = currencySymbol ?? '';

          return Padding(
            padding: const EdgeInsets.only(top: 6.0),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (label, token) in _operators)
                    Padding(
                      padding: const EdgeInsets.only(right: 6.0),
                      child: Material(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => _insert(token),
                          child: Container(
                            constraints: const BoxConstraints(
                              minWidth: 36,
                              minHeight: 32,
                            ),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (evaluated != null)
                    Material(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: _resolve,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 32),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            '= $symbol${AmountCalculator.formatAmount(evaluated)}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
