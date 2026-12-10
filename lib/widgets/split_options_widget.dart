import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/currency_provider.dart';
import '../services/amount_calculator.dart';
import 'amount_calculator_bar.dart';

enum SplitType { equal, manual, percentage }

class SplitOptionsWidget extends StatefulWidget {
  final TabController tabController;
  final SplitType splitType;
  final List<Map<String, dynamic>> selectedContacts;
  final TextEditingController totalAmountController;
  final Map<String, TextEditingController> individualAmountControllers;
  final Map<String, TextEditingController> individualPercentControllers;
  final ValueChanged<SplitType> onSplitTypeChanged;
  final VoidCallback onAmountsChanged;
  final String payerId;
  final bool isMultiplePayers;
  final Map<String, double> payerAmounts;

  const SplitOptionsWidget({
    super.key,
    required this.tabController,
    required this.splitType,
    required this.selectedContacts,
    required this.totalAmountController,
    required this.individualAmountControllers,
    required this.individualPercentControllers,
    required this.onSplitTypeChanged,
    required this.onAmountsChanged,
    this.payerId = 'you',
    this.isMultiplePayers = false,
    this.payerAmounts = const {},
  });

  @override
  State<SplitOptionsWidget> createState() => _SplitOptionsWidgetState();
}

class _SplitOptionsWidgetState extends State<SplitOptionsWidget> {
  final Map<String, FocusNode> _manualFocusNodes = {};
  String? _focusedManualKey;

  FocusNode _focusNodeFor(String key) {
    return _manualFocusNodes.putIfAbsent(key, () {
      final node = FocusNode();
      node.addListener(() {
        if (!mounted) return;
        if (node.hasFocus) {
          setState(() => _focusedManualKey = key);
        } else {
          final ctrl = widget.individualAmountControllers[key];
          if (ctrl != null && AmountCalculator.resolveController(ctrl)) {
            widget.onAmountsChanged();
          }
          if (_focusedManualKey == key) {
            setState(() => _focusedManualKey = null);
          }
        }
      });
      return node;
    });
  }

  @override
  void dispose() {
    for (final node in _manualFocusNodes.values) {
      node.dispose();
    }
    _manualFocusNodes.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.selectedContacts.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16.0),
        child: Center(
          child: Text('Add friends or groups to split the expense'),
        ),
      );
    }

    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final activeController = _focusedManualKey != null
        ? widget.individualAmountControllers[_focusedManualKey!]
        : null;
    final activeFocus = _focusedManualKey != null
        ? _manualFocusNodes[_focusedManualKey!]
        : null;
    final showCalcBar = widget.splitType == SplitType.manual &&
        activeController != null &&
        activeFocus != null &&
        activeFocus.hasFocus;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Split Details',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 16),

        // Split type tabs
        TabBar(
          controller: widget.tabController,
          tabs: const [
            Tab(text: 'Equal'),
            Tab(text: 'Manual'),
            Tab(text: 'Percentage'),
          ],
          dividerColor: Theme.of(context).dividerColor,
          onTap: (index) {
            widget.onSplitTypeChanged(SplitType.values[index]);
          },
        ),

        const SizedBox(height: 16),

        // Tab content + calculator bar share a tap region so tapping operators
        // keeps focus inside the active manual split field.
        TextFieldTapRegion(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: (widget.selectedContacts.length + 1) * 60.0,
                child: TabBarView(
                  controller: widget.tabController,
                  children: [
                    _buildEqualSplitTab(context),
                    _buildManualSplitTab(context),
                    _buildPercentageSplitTab(context),
                  ],
                ),
              ),
              if (showCalcBar)
                AmountCalculatorBar(
                  controller: activeController,
                  focusNode: activeFocus,
                  currencySymbol: currencyProvider.currencySymbol,
                  onChanged: widget.onAmountsChanged,
                ),
            ],
          ),
        ),

        const SizedBox(height: 20),
      ],
    );
  }

  String _getPayerLabel(
      String id, String baseName, CurrencyProvider currencyProvider) {
    if (widget.isMultiplePayers) {
      final paid = widget.payerAmounts[id] ?? 0.0;
      if (paid > 0.01) {
        return '$baseName (paid ${currencyProvider.format(paid)})';
      }
      return baseName;
    } else {
      final isPayer = (widget.payerId == id);
      return isPayer ? '$baseName (paid)' : baseName;
    }
  }

  Widget _buildEqualSplitTab(BuildContext context) {
    final totalAmount =
        AmountCalculator.evaluate(widget.totalAmountController.text) ?? 0;
    final totalParticipants = widget.selectedContacts.length + 1;
    final perPersonAmount =
        totalParticipants > 0 ? totalAmount / totalParticipants : 0.0;
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);

    return ListView(
      children: [
        // Current user (you)
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.person)),
          title: Text(_getPayerLabel('you', 'You', currencyProvider)),
          trailing: Text(
            currencyProvider.format(perPersonAmount),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),

        // Selected contacts
        ...widget.selectedContacts.map((contact) {
          final id = contact['id'].toString();
          final name = contact['name'] ?? '';
          return ListTile(
            leading: CircleAvatar(
              child:
                  Icon(contact['isGroup'] == true ? Icons.group : Icons.person),
            ),
            title: Text(_getPayerLabel(id, name, currencyProvider)),
            trailing: Text(
              currencyProvider.format(perPersonAmount),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          );
        }),
      ],
    );
  }

  Widget _buildManualSplitTab(BuildContext context) {
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final totalAmount =
        AmountCalculator.evaluate(widget.totalAmountController.text) ?? 0;

    // Ensure controller for "You" exists
    widget.individualAmountControllers['you'] ??= TextEditingController(
      text: (totalAmount / (widget.selectedContacts.length + 1))
          .toStringAsFixed(2),
    );

    double assigned = AmountCalculator.evaluate(
            widget.individualAmountControllers['you']?.text) ??
        0.0;
    for (final c in widget.selectedContacts) {
      final id = c['id'].toString();
      assigned += AmountCalculator.evaluate(
              widget.individualAmountControllers[id]?.text) ??
          0.0;
    }
    final remaining = totalAmount - assigned;
    final isBalanced = remaining.abs() < 0.01;

    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: Align(
            alignment: Alignment.centerRight,
            child: Chip(
              visualDensity: VisualDensity.compact,
              backgroundColor: isBalanced
                  ? Theme.of(context).colorScheme.primaryContainer
                  : Theme.of(context).colorScheme.errorContainer,
              label: Text(
                isBalanced
                    ? 'Balanced ✓'
                    : (remaining > 0
                        ? 'Remaining: ${currencyProvider.format(remaining)}'
                        : 'Over by: ${currencyProvider.format(-remaining)}'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isBalanced
                      ? Theme.of(context).colorScheme.onPrimaryContainer
                      : Theme.of(context).colorScheme.onErrorContainer,
                ),
              ),
            ),
          ),
        ),
        // Current user (you)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8.0),
          child: Row(
            children: [
              const CircleAvatar(child: Icon(Icons.person)),
              const SizedBox(width: 16),
              Expanded(
                  child: Text(_getPayerLabel('you', 'You', currencyProvider))),
              SizedBox(
                width: 120,
                child: TextField(
                  controller: widget.individualAmountControllers['you'],
                  focusNode: _focusNodeFor('you'),
                  decoration: InputDecoration(
                    prefixText: currencyProvider.currencySymbol,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        vertical: 10, horizontal: 12),
                  ),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    AmountCalculator.inputFormatter,
                  ],
                  onChanged: (_) => widget.onAmountsChanged(),
                  onSubmitted: (_) {
                    final ctrl = widget.individualAmountControllers['you'];
                    if (ctrl != null &&
                        AmountCalculator.resolveController(ctrl)) {
                      widget.onAmountsChanged();
                    }
                  },
                ),
              ),
            ],
          ),
        ),

        // Selected contacts
        ...widget.selectedContacts.map((contact) {
          final id = contact['id'].toString();
          final name = contact['name'] ?? '';

          widget.individualAmountControllers[id] ??= TextEditingController(
            text: (totalAmount / (widget.selectedContacts.length + 1))
                .toStringAsFixed(2),
          );

          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            child: Row(
              children: [
                CircleAvatar(
                  child: Icon(
                      contact['isGroup'] == true ? Icons.group : Icons.person),
                ),
                const SizedBox(width: 16),
                Expanded(
                    child: Text(_getPayerLabel(id, name, currencyProvider))),
                SizedBox(
                  width: 120,
                  child: TextField(
                    controller: widget.individualAmountControllers[id],
                    focusNode: _focusNodeFor(id),
                    decoration: InputDecoration(
                      prefixText: currencyProvider.currencySymbol,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          vertical: 10, horizontal: 12),
                    ),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      AmountCalculator.inputFormatter,
                    ],
                    onChanged: (_) => widget.onAmountsChanged(),
                    onSubmitted: (_) {
                      final ctrl = widget.individualAmountControllers[id];
                      if (ctrl != null &&
                          AmountCalculator.resolveController(ctrl)) {
                        widget.onAmountsChanged();
                      }
                    },
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildPercentageSplitTab(BuildContext context) {
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final totalAmount =
        AmountCalculator.evaluate(widget.totalAmountController.text) ?? 0;
    final defaultPercentage = 100 / (widget.selectedContacts.length + 1);

    widget.individualPercentControllers['you'] ??=
        TextEditingController(text: defaultPercentage.toStringAsFixed(0));
    widget.individualAmountControllers['you'] ??= TextEditingController(
      text: ((defaultPercentage / 100) * totalAmount).toStringAsFixed(2),
    );

    double totalPct = double.tryParse(
            widget.individualPercentControllers['you']?.text ?? '') ??
        0.0;
    for (final c in widget.selectedContacts) {
      final id = c['id'].toString();
      totalPct += double.tryParse(
              widget.individualPercentControllers[id]?.text ?? '') ??
          0.0;
    }
    final remPct = 100.0 - totalPct;
    final pctBalanced = remPct.abs() < 0.1;

    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: Align(
            alignment: Alignment.centerRight,
            child: Chip(
              visualDensity: VisualDensity.compact,
              backgroundColor: pctBalanced
                  ? Theme.of(context).colorScheme.primaryContainer
                  : Theme.of(context).colorScheme.errorContainer,
              label: Text(
                pctBalanced
                    ? '100% Allocated ✓'
                    : (remPct > 0
                        ? 'Remaining: ${remPct.toStringAsFixed(1)}%'
                        : 'Over by: ${(-remPct).toStringAsFixed(1)}%'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: pctBalanced
                      ? Theme.of(context).colorScheme.onPrimaryContainer
                      : Theme.of(context).colorScheme.onErrorContainer,
                ),
              ),
            ),
          ),
        ),
        // Current user (you)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8.0),
          child: Row(
            children: [
              const CircleAvatar(child: Icon(Icons.person)),
              const SizedBox(width: 16),
              Expanded(
                  child: Text(_getPayerLabel('you', 'You', currencyProvider))),
              Row(
                children: [
                  SizedBox(
                    width: 80,
                    child: TextField(
                      controller: widget.individualPercentControllers['you'],
                      decoration: const InputDecoration(
                        suffixText: '%',
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                      ),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                            RegExp(r'^\d+\.?\d{0,2}')),
                      ],
                      onChanged: (_) => widget.onAmountsChanged(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(currencyProvider.format(
                    AmountCalculator.evaluate(
                            widget.individualAmountControllers['you']?.text) ??
                        ((defaultPercentage / 100) * totalAmount),
                  )),
                ],
              ),
            ],
          ),
        ),

        // Selected contacts
        ...widget.selectedContacts.map((contact) {
          final id = contact['id'].toString();
          final name = contact['name'] ?? '';

          widget.individualPercentControllers[id] ??=
              TextEditingController(text: defaultPercentage.toStringAsFixed(0));

          widget.individualAmountControllers[id] ??= TextEditingController(
            text: ((defaultPercentage / 100) * totalAmount).toStringAsFixed(2),
          );

          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            child: Row(
              children: [
                CircleAvatar(
                  child: Icon(
                      contact['isGroup'] == true ? Icons.group : Icons.person),
                ),
                const SizedBox(width: 16),
                Expanded(
                    child: Text(_getPayerLabel(id, name, currencyProvider))),
                Row(
                  children: [
                    SizedBox(
                      width: 80,
                      child: TextField(
                        controller: widget.individualPercentControllers[id],
                        decoration: const InputDecoration(
                          suffixText: '%',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                              vertical: 10, horizontal: 12),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                              RegExp(r'^\d+\.?\d{0,2}')),
                        ],
                        onChanged: (_) => widget.onAmountsChanged(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(currencyProvider.format(AmountCalculator.evaluate(
                            widget.individualAmountControllers[id]?.text) ??
                        0.0)),
                  ],
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}
