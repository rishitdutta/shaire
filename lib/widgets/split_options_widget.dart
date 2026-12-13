import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/currency_provider.dart';
import '../services/amount_calculator.dart';
import '../theme/theme.dart';
import 'amount_calculator_bar.dart';

enum SplitType { equal, manual, percentage }

class SplitOptionsWidget extends StatefulWidget {
  final TabController? tabController;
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
  final String? payerSummary;
  final VoidCallback? onTapPayer;
  final bool isPersonalMode;

  const SplitOptionsWidget({
    super.key,
    this.tabController,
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
    this.payerSummary,
    this.onTapPayer,
    this.isPersonalMode = false,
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

  void _selectSplitType(SplitType type) {
    if (widget.tabController != null &&
        widget.tabController!.index != type.index) {
      widget.tabController!.animateTo(type.index);
    }
    widget.onSplitTypeChanged(type);
  }

  void _resetEqualManual() {
    final totalAmount =
        AmountCalculator.evaluate(widget.totalAmountController.text) ?? 0.0;
    final count = widget.selectedContacts.length + 1;
    if (count <= 0) return;
    final totalCents = (totalAmount * 100).round();
    final base = totalCents ~/ count;
    int rem = totalCents % count;

    final keys = <String>[
      'you',
      for (final c in widget.selectedContacts) c['id'].toString(),
    ];
    for (final k in keys) {
      final cents = base + (rem-- > 0 ? 1 : 0);
      widget.individualAmountControllers[k]?.text =
          (cents / 100.0).toStringAsFixed(2);
    }
    widget.onAmountsChanged();
    setState(() {});
  }

  void _resetEqualPercentage() {
    final count = widget.selectedContacts.length + 1;
    if (count <= 0) return;
    final basePct = (10000 ~/ count) / 100.0;
    double assigned = 0;
    final keys = <String>[
      'you',
      for (final c in widget.selectedContacts) c['id'].toString(),
    ];
    for (int i = 0; i < keys.length; i++) {
      final k = keys[i];
      final pct = (i == keys.length - 1) ? (100.0 - assigned) : basePct;
      assigned += pct;
      widget.individualPercentControllers[k]?.text =
          pct == pct.roundToDouble() ? pct.toStringAsFixed(0) : pct.toStringAsFixed(2);
    }
    widget.onAmountsChanged();
    setState(() {});
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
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

  Widget _buildAvatar(String id, String name, {bool isGroup = false}) {
    final colorScheme = Theme.of(context).colorScheme;
    final isPayer = widget.isMultiplePayers
        ? (widget.payerAmounts[id] ?? 0.0) > 0.01
        : widget.payerId == id;
    final avatarColors = AppPalette.avatarColors(context, id);

    return CircleAvatar(
      radius: 17,
      backgroundColor:
          isPayer ? colorScheme.primaryContainer : avatarColors.background,
      child: isGroup
          ? Icon(
              Icons.group,
              size: 16,
              color: isPayer
                  ? colorScheme.onPrimaryContainer
                  : avatarColors.foreground,
            )
          : (id == 'you'
              ? Icon(
                  Icons.person,
                  size: 16,
                  color: isPayer
                      ? colorScheme.onPrimaryContainer
                      : avatarColors.foreground,
                )
              : Text(
                  _initials(name),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isPayer
                        ? colorScheme.onPrimaryContainer
                        : avatarColors.foreground,
                  ),
                )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (widget.isPersonalMode) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor: colorScheme.primaryContainer,
                child: Icon(
                  Icons.person_outline,
                  size: 18,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Personal Expense',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '100% yours · Paid by You',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (widget.selectedContacts.isEmpty) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: Row(
            children: [
              Icon(
                Icons.call_split,
                size: 20,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Add friends or groups to split the expense',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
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

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.call_split,
                  size: 20,
                  color: AppSemanticColors.positive(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Split Details',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.onTapPayer != null && widget.payerSummary != null)
                  ActionChip(
                    avatar: const Icon(Icons.account_balance_wallet_outlined,
                        size: 15),
                    label: Text(
                      'Paid by ${widget.payerSummary}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onPressed: widget.onTapPayer,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            SegmentedButton<SplitType>(
              segments: const [
                ButtonSegment<SplitType>(
                  value: SplitType.equal,
                  label: Text('Equal'),
                ),
                ButtonSegment<SplitType>(
                  value: SplitType.manual,
                  label: Text('Exact'),
                ),
                ButtonSegment<SplitType>(
                  value: SplitType.percentage,
                  label: Text('Percent'),
                ),
              ],
              selected: {widget.splitType},
              showSelectedIcon: false,
              onSelectionChanged: (sel) => _selectSplitType(sel.first),
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(height: 12),
            TextFieldTapRegion(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.splitType == SplitType.equal)
                    _buildEqualSplitRows(context)
                  else if (widget.splitType == SplitType.manual)
                    _buildManualSplitRows(context)
                  else
                    _buildPercentageSplitRows(context),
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
          ],
        ),
      ),
    );
  }

  Widget _buildEqualSplitRows(BuildContext context) {
    final totalAmount =
        AmountCalculator.evaluate(widget.totalAmountController.text) ?? 0;
    final totalParticipants = widget.selectedContacts.length + 1;
    final perPersonAmount =
        totalParticipants > 0 ? totalAmount / totalParticipants : 0.0;
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final theme = Theme.of(context);

    return Column(
      children: [
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: _buildAvatar('you', 'You'),
          title: Text(
            _getPayerLabel('you', 'You', currencyProvider),
            style: const TextStyle(fontWeight: FontWeight.w500),
          ),
          trailing: Text(
            currencyProvider.format(perPersonAmount),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        for (final contact in widget.selectedContacts) ...[
          Divider(height: 1, color: theme.dividerColor),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: _buildAvatar(
              contact['id'].toString(),
              (contact['name'] ?? '').toString(),
              isGroup: contact['isGroup'] == true,
            ),
            title: Text(
              _getPayerLabel(
                contact['id'].toString(),
                (contact['name'] ?? '').toString(),
                currencyProvider,
              ),
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            trailing: Text(
              currencyProvider.format(perPersonAmount),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildManualSplitRows(BuildContext context) {
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final totalAmount =
        AmountCalculator.evaluate(widget.totalAmountController.text) ?? 0;

    final defaultPerPerson =
        (totalAmount / (widget.selectedContacts.length + 1)).toStringAsFixed(2);
    widget.individualAmountControllers['you'] ??=
        TextEditingController(text: defaultPerPerson);
    for (final c in widget.selectedContacts) {
      final id = c['id'].toString();
      widget.individualAmountControllers[id] ??=
          TextEditingController(text: defaultPerPerson);
    }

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

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (!isBalanced && totalAmount > 0)
                TextButton.icon(
                  onPressed: _resetEqualManual,
                  icon: const Icon(Icons.balance, size: 15),
                  label: const Text('Split evenly',
                      style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                )
              else
                const SizedBox.shrink(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isBalanced
                      ? AppSemanticColors.positive(context)
                          .withValues(alpha: 0.14)
                      : colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  isBalanced
                      ? 'Balanced ✓'
                      : (remaining > 0
                          ? 'Remaining: ${currencyProvider.format(remaining)}'
                          : 'Over by: ${currencyProvider.format(-remaining)}'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isBalanced
                        ? AppSemanticColors.positive(context)
                        : colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
        _buildManualRow(
          context,
          keyId: 'you',
          label: _getPayerLabel('you', 'You', currencyProvider),
          name: 'You',
          currencySymbol: currencyProvider.currencySymbol,
        ),
        for (final contact in widget.selectedContacts) ...[
          Divider(height: 1, color: theme.dividerColor),
          Builder(builder: (context) {
            final id = contact['id'].toString();
            final name = (contact['name'] ?? '').toString();
            widget.individualAmountControllers[id] ??= TextEditingController(
              text: (totalAmount / (widget.selectedContacts.length + 1))
                  .toStringAsFixed(2),
            );
            return _buildManualRow(
              context,
              keyId: id,
              label: _getPayerLabel(id, name, currencyProvider),
              name: name,
              isGroup: contact['isGroup'] == true,
              currencySymbol: currencyProvider.currencySymbol,
            );
          }),
        ],
      ],
    );
  }

  Widget _buildManualRow(
    BuildContext context, {
    required String keyId,
    required String label,
    required String name,
    required String currencySymbol,
    bool isGroup = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        children: [
          _buildAvatar(keyId, name, isGroup: isGroup),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 124,
            child: TextField(
              controller: widget.individualAmountControllers[keyId],
              focusNode: _focusNodeFor(keyId),
              textAlign: TextAlign.end,
              decoration: InputDecoration(
                prefixText: currencySymbol,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
              ),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                AmountCalculator.inputFormatter,
              ],
              onChanged: (_) => widget.onAmountsChanged(),
              onSubmitted: (_) {
                final ctrl = widget.individualAmountControllers[keyId];
                if (ctrl != null && AmountCalculator.resolveController(ctrl)) {
                  widget.onAmountsChanged();
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPercentageSplitRows(BuildContext context) {
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final totalAmount =
        AmountCalculator.evaluate(widget.totalAmountController.text) ?? 0;
    final defaultPercentage = 100 / (widget.selectedContacts.length + 1);

    final defaultPctText = defaultPercentage.toStringAsFixed(0);
    final defaultAmtText =
        ((defaultPercentage / 100) * totalAmount).toStringAsFixed(2);
    widget.individualPercentControllers['you'] ??=
        TextEditingController(text: defaultPctText);
    widget.individualAmountControllers['you'] ??=
        TextEditingController(text: defaultAmtText);
    for (final c in widget.selectedContacts) {
      final id = c['id'].toString();
      widget.individualPercentControllers[id] ??=
          TextEditingController(text: defaultPctText);
      widget.individualAmountControllers[id] ??=
          TextEditingController(text: defaultAmtText);
    }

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

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (!pctBalanced)
                TextButton.icon(
                  onPressed: _resetEqualPercentage,
                  icon: const Icon(Icons.balance, size: 15),
                  label: const Text('Split evenly',
                      style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                )
              else
                const SizedBox.shrink(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: pctBalanced
                      ? AppSemanticColors.positive(context)
                          .withValues(alpha: 0.14)
                      : colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  pctBalanced
                      ? '100% Allocated ✓'
                      : (remPct > 0
                          ? 'Remaining: ${remPct.toStringAsFixed(1)}%'
                          : 'Over by: ${(-remPct).toStringAsFixed(1)}%'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: pctBalanced
                        ? AppSemanticColors.positive(context)
                        : colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
        _buildPercentageRow(
          context,
          keyId: 'you',
          label: _getPayerLabel('you', 'You', currencyProvider),
          name: 'You',
          currencyProvider: currencyProvider,
          fallbackAmount: (defaultPercentage / 100) * totalAmount,
        ),
        for (final contact in widget.selectedContacts) ...[
          Divider(height: 1, color: theme.dividerColor),
          Builder(builder: (context) {
            final id = contact['id'].toString();
            final name = (contact['name'] ?? '').toString();
            widget.individualPercentControllers[id] ??= TextEditingController(
                text: defaultPercentage.toStringAsFixed(0));
            widget.individualAmountControllers[id] ??= TextEditingController(
              text: ((defaultPercentage / 100) * totalAmount).toStringAsFixed(2),
            );
            return _buildPercentageRow(
              context,
              keyId: id,
              label: _getPayerLabel(id, name, currencyProvider),
              name: name,
              isGroup: contact['isGroup'] == true,
              currencyProvider: currencyProvider,
              fallbackAmount: 0.0,
            );
          }),
        ],
      ],
    );
  }

  Widget _buildPercentageRow(
    BuildContext context, {
    required String keyId,
    required String label,
    required String name,
    required CurrencyProvider currencyProvider,
    required double fallbackAmount,
    bool isGroup = false,
  }) {
    final computed = AmountCalculator.evaluate(
            widget.individualAmountControllers[keyId]?.text) ??
        fallbackAmount;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        children: [
          _buildAvatar(keyId, name, isGroup: isGroup),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
                Text(
                  currencyProvider.format(computed),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 88,
            child: TextField(
              controller: widget.individualPercentControllers[keyId],
              textAlign: TextAlign.end,
              decoration: const InputDecoration(
                suffixText: '%',
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(vertical: 10, horizontal: 10),
              ),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}')),
              ],
              onChanged: (_) => widget.onAmountsChanged(),
            ),
          ),
        ],
      ),
    );
  }
}
