import 'package:flutter/material.dart';
import '../services/amount_calculator.dart';
import '../theme/theme.dart';
import 'amount_calculator_bar.dart';

class PayerSelectionResult {
  final bool isMultiplePayers;
  final String payerId;
  final String payerName;
  final Map<String, double> payerAmounts;
  final double? inferredTotalAmount;

  const PayerSelectionResult({
    required this.isMultiplePayers,
    required this.payerId,
    required this.payerName,
    required this.payerAmounts,
    this.inferredTotalAmount,
  });
}

class PayerSelectionSheet extends StatefulWidget {
  final List<Map<String, dynamic>> payerOptions;
  final bool initialIsMultiple;
  final String initialPayerId;
  final Map<String, double> initialPayerAmounts;
  final double currentBillAmount;
  final String currencySymbol;
  final String Function(double) formatAmount;

  const PayerSelectionSheet({
    super.key,
    required this.payerOptions,
    required this.initialIsMultiple,
    required this.initialPayerId,
    required this.initialPayerAmounts,
    required this.currentBillAmount,
    required this.currencySymbol,
    required this.formatAmount,
  });

  static Future<PayerSelectionResult?> show(
    BuildContext context, {
    required List<Map<String, dynamic>> payerOptions,
    required bool initialIsMultiple,
    required String initialPayerId,
    required Map<String, double> initialPayerAmounts,
    required double currentBillAmount,
    required String currencySymbol,
    required String Function(double) formatAmount,
  }) {
    return showModalBottomSheet<PayerSelectionResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => PayerSelectionSheet(
        payerOptions: payerOptions,
        initialIsMultiple: initialIsMultiple,
        initialPayerId: initialPayerId,
        initialPayerAmounts: initialPayerAmounts,
        currentBillAmount: currentBillAmount,
        currencySymbol: currencySymbol,
        formatAmount: formatAmount,
      ),
    );
  }

  @override
  State<PayerSelectionSheet> createState() => _PayerSelectionSheetState();
}

class _PayerSelectionSheetState extends State<PayerSelectionSheet> {
  late bool _isMultiple;
  late String _payerId;
  late Map<String, double> _payerAmounts;
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, FocusNode> _focusNodes = {};
  String? _focusedId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _isMultiple = widget.initialIsMultiple;
    _payerId = widget.initialPayerId;
    _payerAmounts = Map<String, double>.from(widget.initialPayerAmounts);

    for (final opt in widget.payerOptions) {
      final id = opt['id'].toString();
      final val = _payerAmounts[id];
      _controllers[id] = TextEditingController(
        text: (val != null && val > 0) ? val.toStringAsFixed(2) : '',
      );
      final node = FocusNode();
      node.addListener(() {
        if (!mounted) return;
        if (node.hasFocus) {
          setState(() => _focusedId = id);
        } else {
          final ctrl = _controllers[id];
          if (ctrl != null && AmountCalculator.resolveController(ctrl)) {
            _payerAmounts[id] = AmountCalculator.evaluate(ctrl.text) ?? 0.0;
          }
          if (_focusedId == id) {
            setState(() => _focusedId = null);
          }
        }
      });
      _focusNodes[id] = node;
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final n in _focusNodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _splitEqually() {
    if (widget.currentBillAmount <= 0 || widget.payerOptions.isEmpty) return;
    final totalCents = (widget.currentBillAmount * 100).round();
    final base = totalCents ~/ widget.payerOptions.length;
    int rem = totalCents % widget.payerOptions.length;

    setState(() {
      _error = null;
      for (final opt in widget.payerOptions) {
        final id = opt['id'].toString();
        final cents = base + (rem-- > 0 ? 1 : 0);
        final amt = cents / 100.0;
        _payerAmounts[id] = amt;
        _controllers[id]?.text = amt > 0 ? amt.toStringAsFixed(2) : '';
      }
    });
  }

  void _confirmMultiple() {
    // Resolve any pending expression in focused field
    if (_focusedId != null) {
      final ctrl = _controllers[_focusedId!];
      if (ctrl != null && AmountCalculator.resolveController(ctrl)) {
        _payerAmounts[_focusedId!] =
            AmountCalculator.evaluate(ctrl.text) ?? 0.0;
      }
    }

    final currentPaid =
        _payerAmounts.values.fold<double>(0.0, (sum, val) => sum + val);
    final bill = widget.currentBillAmount;

    if (bill > 0 && (currentPaid - bill).abs() > 0.05) {
      setState(() {
        _error =
            'Total paid (${widget.formatAmount(currentPaid)}) must match bill (${widget.formatAmount(bill)})';
      });
      return;
    }

    Navigator.pop(
      context,
      PayerSelectionResult(
        isMultiplePayers: true,
        payerId: _payerId,
        payerName: 'You',
        payerAmounts: Map<String, double>.from(_payerAmounts),
        inferredTotalAmount:
            (bill == 0 && currentPaid > 0) ? currentPaid : null,
      ),
    );
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currentBill = widget.currentBillAmount;
    final currentPaid =
        _payerAmounts.values.fold<double>(0.0, (sum, val) => sum + val);
    final diff = currentBill - currentPaid;
    final isBalanced = currentBill > 0 && diff.abs() < 0.01;
    final activeCtrl = _focusedId != null ? _controllers[_focusedId] : null;
    final activeFocus = _focusedId != null ? _focusNodes[_focusedId] : null;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Who paid?',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment<bool>(
                    value: false,
                    label: Text('Single person'),
                    icon: Icon(Icons.person_outline, size: 18),
                  ),
                  ButtonSegment<bool>(
                    value: true,
                    label: Text('Multiple'),
                    icon: Icon(Icons.group_outlined, size: 18),
                  ),
                ],
                selected: {_isMultiple},
                onSelectionChanged: (s) {
                  setState(() {
                    _isMultiple = s.first;
                    _error = null;
                  });
                },
              ),
              const SizedBox(height: 14),
              if (!_isMultiple) ...[
                Container(
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.dividerColor),
                  ),
                  child: Column(
                    children: [
                      for (int i = 0; i < widget.payerOptions.length; i++) ...[
                        if (i > 0) Divider(height: 1, color: theme.dividerColor),
                        Builder(builder: (context) {
                          final option = widget.payerOptions[i];
                          final optionId = option['id'].toString();
                          final optionName = optionId == 'you'
                              ? 'You'
                              : (option['name'] ?? 'Friend').toString();
                          final isSelected = _payerId == optionId;
                          return ListTile(
                            leading: CircleAvatar(
                              radius: 17,
                              backgroundColor: isSelected
                                  ? colorScheme.primaryContainer
                                  : colorScheme.surfaceContainerHighest,
                              child: optionId == 'you'
                                  ? Icon(
                                      Icons.person,
                                      size: 18,
                                      color: isSelected
                                          ? colorScheme.onPrimaryContainer
                                          : colorScheme.onSurfaceVariant,
                                    )
                                  : Text(
                                      _initials(optionName),
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: isSelected
                                            ? colorScheme.onPrimaryContainer
                                            : colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                            ),
                            title: Text(
                              option['name'].toString(),
                              style: TextStyle(
                                fontWeight: isSelected
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                              ),
                            ),
                            trailing: isSelected
                                ? Icon(Icons.check_circle,
                                    color: colorScheme.primary)
                                : null,
                            onTap: () {
                              Navigator.pop(
                                context,
                                PayerSelectionResult(
                                  isMultiplePayers: false,
                                  payerId: optionId,
                                  payerName: optionName,
                                  payerAmounts: _payerAmounts,
                                ),
                              );
                            },
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.dividerColor),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Total Bill: ${widget.formatAmount(currentBill)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Paid: ${widget.formatAmount(currentPaid)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: isBalanced
                                  ? AppSemanticColors.positive(context)
                                  : (diff > 0.01
                                      ? AppSemanticColors.warning(context)
                                      : AppSemanticColors.negative(context)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: isBalanced
                                  ? AppSemanticColors.positive(context)
                                      .withValues(alpha: 0.14)
                                  : (diff > 0.01
                                      ? AppSemanticColors.warning(context)
                                          .withValues(alpha: 0.14)
                                      : colorScheme.errorContainer),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              currentBill <= 0
                                  ? 'Enter amounts paid'
                                  : isBalanced
                                      ? 'Amounts match ✓'
                                      : diff > 0.01
                                          ? '${widget.formatAmount(diff)} remaining'
                                          : 'Exceeds by ${widget.formatAmount(-diff)}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: isBalanced
                                    ? AppSemanticColors.positive(context)
                                    : (diff > 0.01
                                        ? AppSemanticColors.warning(context)
                                        : colorScheme.onErrorContainer),
                              ),
                            ),
                          ),
                          if (currentBill > 0)
                            TextButton.icon(
                              onPressed: _splitEqually,
                              icon: const Icon(Icons.balance, size: 14),
                              label: const Text('Split equally',
                                  style: TextStyle(fontSize: 12)),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                TextFieldTapRegion(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final option in widget.payerOptions) ...[
                        Builder(builder: (context) {
                          final optionId = option['id'].toString();
                          final name = optionId == 'you'
                              ? 'You'
                              : (option['name'] ?? 'Friend').toString();
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 16,
                                  backgroundColor:
                                      colorScheme.surfaceContainerHighest,
                                  child: optionId == 'you'
                                      ? Icon(Icons.person,
                                          size: 16,
                                          color: colorScheme.onSurfaceVariant)
                                      : Text(
                                          _initials(name),
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    name,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w500),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 120,
                                  child: TextField(
                                    controller: _controllers[optionId],
                                    focusNode: _focusNodes[optionId],
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                            decimal: true),
                                    inputFormatters: [
                                      AmountCalculator.inputFormatter,
                                    ],
                                    textAlign: TextAlign.right,
                                    decoration: InputDecoration(
                                      prefixText: widget.currencySymbol,
                                      hintText: '0.00',
                                      isDense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 10),
                                    ),
                                    onChanged: (val) {
                                      setState(() {
                                        _error = null;
                                        _payerAmounts[optionId] =
                                            AmountCalculator.evaluate(val) ??
                                                0.0;
                                      });
                                    },
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                      ],
                      if (activeCtrl != null &&
                          activeFocus != null &&
                          activeFocus.hasFocus)
                        AmountCalculatorBar(
                          controller: activeCtrl,
                          focusNode: activeFocus,
                          currencySymbol: widget.currencySymbol,
                          onChanged: () {
                            if (_focusedId != null) {
                              setState(() {
                                _error = null;
                                _payerAmounts[_focusedId!] =
                                    AmountCalculator.evaluate(
                                            activeCtrl.text) ??
                                        0.0;
                              });
                            }
                          },
                        ),
                    ],
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(color: colorScheme.error, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _confirmMultiple,
                  child: const Text('Apply payers'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
