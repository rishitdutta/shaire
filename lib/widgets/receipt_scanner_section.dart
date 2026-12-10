import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/currency_provider.dart';
import '../services/amount_calculator.dart';
import '../theme/theme.dart';
import 'amount_calculator_bar.dart';

enum BillEntryType { item, tax, discount }

class BillEntry {
  final String description;
  final double amount;
  final List<String> assignedTo;
  final BillEntryType type;

  BillEntry({
    required this.description,
    required this.amount,
    required this.assignedTo,
    this.type = BillEntryType.item,
  });
}

class ReceiptScannerSection extends StatelessWidget {
  final List<BillEntry> billEntries;
  final VoidCallback? onBatchAssign;
  final Function(BillEntry item, int index) onEditItem;
  final VoidCallback? onDownloadPdf;

  /// Adds a row typed into the inline "add" line at the end of the list.
  final void Function(String description, double amount, BillEntryType type)?
      onAddEntry;
  final Function(int index)? onDeleteItem;
  final Function(int index)? onAssignAllToItem;
  final File? receiptImageFile;
  final String? receiptImageUrl;
  final VoidCallback? onRemoveReceipt;
  final VoidCallback? onScanReceipt;
  final bool showNoItemsWarning;

  const ReceiptScannerSection({
    super.key,
    required this.billEntries,
    required this.onBatchAssign,
    required this.onEditItem,
    this.onDownloadPdf,
    this.onAddEntry,
    this.onDeleteItem,
    this.onAssignAllToItem,
    this.receiptImageFile,
    this.receiptImageUrl,
    this.onRemoveReceipt,
    this.onScanReceipt,
    this.showNoItemsWarning = false,
  });

  @override
  Widget build(BuildContext context) {
    final hasAttachedBill = receiptImageFile != null ||
        (receiptImageUrl != null && receiptImageUrl!.isNotEmpty);

    if (billEntries.isEmpty) {
      if (onAddEntry == null && !hasAttachedBill && !showNoItemsWarning) {
        return const SizedBox.shrink();
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasAttachedBill) ...[
              _buildAttachedBillCard(context),
              const SizedBox(height: 8),
            ],
            if (showNoItemsWarning) ...[
              _buildNoItemsWarningCard(context),
              const SizedBox(height: 8),
            ],
            if (onAddEntry != null) InlineAddEntryRow(onAdd: onAddEntry!),
          ],
        ),
      );
    }

    final currencyProvider = Provider.of<CurrencyProvider>(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasAttachedBill) ...[
          _buildAttachedBillCard(context),
          const SizedBox(height: 12),
        ],
        if (showNoItemsWarning) ...[
          _buildNoItemsWarningCard(context),
          const SizedBox(height: 12),
        ],
        // Section Title with Item Count
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Text(
                  'Receipt Items',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${billEntries.length}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (onBatchAssign != null) ...[
          OutlinedButton.icon(
            icon: const Icon(Icons.people_outline, size: 16),
            label: const Text('Batch Assign'),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            onPressed: onBatchAssign,
          ),
          const SizedBox(height: 12),
        ],

        // Bill items list
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: billEntries.length,
          itemBuilder: (context, index) {
            final item = billEntries[index];

            return Card(
              margin: const EdgeInsets.only(bottom: 8.0),
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (item.type == BillEntryType.discount)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                              color: AppSemanticColors.positive(context)
                                  .withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text('Discount',
                                style: TextStyle(
                                    color: AppSemanticColors.positive(context),
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold)),
                          )
                        else if (item.type == BillEntryType.tax)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                              color: Colors.blue.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text('Tax/Fee',
                                style: TextStyle(
                                    color: Colors.blue,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold)),
                          ),
                        Expanded(
                          child: Text(
                            item.description,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        Text(
                          '${item.type == BillEntryType.discount ? "-" : ""}${currencyProvider.format(item.amount)}',
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    color: item.type == BillEntryType.discount
                                        ? AppSemanticColors.positive(context)
                                        : null,
                                    fontWeight: FontWeight.bold,
                                  ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Text('Assigned: ',
                            style: TextStyle(fontSize: 13, color: Colors.grey)),
                        Expanded(
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              if (item.assignedTo.isEmpty)
                                const Chip(
                                    label: Text('No one'),
                                    visualDensity: VisualDensity.compact),
                              ...item.assignedTo.map((name) => Chip(
                                    label: Text(name),
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  )),
                            ],
                          ),
                        ),
                        if (onAssignAllToItem != null)
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            onPressed: () => onAssignAllToItem!(index),
                            child: const Text('All'),
                          ),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 20),
                          tooltip: 'Assign people',
                          onPressed: () => onEditItem(item, index),
                        ),
                        if (onDeleteItem != null)
                          IconButton(
                            icon: const Icon(Icons.delete_outline,
                                size: 20, color: Colors.redAccent),
                            tooltip: 'Remove',
                            onPressed: () => onDeleteItem!(index),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),

        if (onAddEntry != null) InlineAddEntryRow(onAdd: onAddEntry!),

        const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildAttachedBillCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Card(
      color: colorScheme.primaryContainer.withValues(alpha: 0.35),
      child: ListTile(
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: receiptImageFile != null
              ? Image.file(
                  receiptImageFile!,
                  width: 44,
                  height: 44,
                  fit: BoxFit.cover,
                )
              : Image.network(
                  receiptImageUrl!,
                  width: 44,
                  height: 44,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.receipt_long_outlined),
                ),
        ),
        title: const Text(
          'Bill attached',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: const Text('Tap to preview receipt'),
        onTap: () {
          showDialog(
            context: context,
            builder: (_) => Dialog(
              child: InteractiveViewer(
                child: receiptImageFile != null
                    ? Image.file(receiptImageFile!, fit: BoxFit.contain)
                    : Image.network(receiptImageUrl!, fit: BoxFit.contain),
              ),
            ),
          );
        },
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onScanReceipt != null)
              IconButton(
                icon: const Icon(Icons.add_a_photo_outlined, size: 20),
                tooltip: 'Scan another bill',
                onPressed: onScanReceipt,
              ),
            if (onRemoveReceipt != null)
              IconButton(
                icon: const Icon(Icons.close, size: 20),
                tooltip: 'Remove attached bill',
                onPressed: onRemoveReceipt,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoItemsWarningCard(BuildContext context) {
    final warningColor = AppSemanticColors.warning(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: warningColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: warningColor.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.warning_amber_rounded, color: warningColor, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'No items extracted. Try again with a clearer photo or better lighting.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
          if (onScanReceipt != null) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: onScanReceipt,
              style: TextButton.styleFrom(
                foregroundColor: warningColor,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('Try Again'),
            ),
          ],
        ],
      ),
    );
  }
}

class AssignItemDialog extends StatefulWidget {
  final String itemDescription;
  final List<String> allNames;
  final List<String> initialSelectedNames;
  final Function(List<String>) onSave;

  const AssignItemDialog({
    super.key,
    required this.itemDescription,
    required this.allNames,
    required this.initialSelectedNames,
    required this.onSave,
  });

  @override
  State<AssignItemDialog> createState() => _AssignItemDialogState();
}

class _AssignItemDialogState extends State<AssignItemDialog> {
  late List<String> selectedNames;

  @override
  void initState() {
    super.initState();
    selectedNames = List<String>.from(widget.initialSelectedNames);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Assign "${widget.itemDescription}"'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: widget.allNames.length,
          itemBuilder: (context, i) {
            final name = widget.allNames[i];
            return CheckboxListTile(
              title: Text(name),
              value: selectedNames.contains(name),
              onChanged: (bool? value) {
                setState(() {
                  if (value == true) {
                    if (!selectedNames.contains(name)) {
                      selectedNames.add(name);
                    }
                  } else {
                    selectedNames.remove(name);
                  }
                });
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            FocusManager.instance.primaryFocus?.unfocus();
            Navigator.pop(context);
          },
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          onPressed: () {
            FocusManager.instance.primaryFocus?.unfocus();
            widget.onSave(selectedNames);
            Navigator.pop(context);
          },
          child: const Text('SAVE'),
        ),
      ],
    );
  }
}

/// The last line of the items list: a "+" button and two blank fields
/// (name, amount). Focusing either field reveals the type choice
/// (Item by default, Tax/Fee, Discount). Tapping "+" or pressing done on the
/// amount adds the row and clears the line for the next one.
class InlineAddEntryRow extends StatefulWidget {
  final void Function(String description, double amount, BillEntryType type)
      onAdd;

  const InlineAddEntryRow({super.key, required this.onAdd});

  @override
  State<InlineAddEntryRow> createState() => _InlineAddEntryRowState();
}

class _InlineAddEntryRowState extends State<InlineAddEntryRow> {
  final _nameController = TextEditingController();
  final _amountController = TextEditingController();
  final _nameFocus = FocusNode();
  final _amountFocus = FocusNode();
  BillEntryType _type = BillEntryType.item;
  String? _error;

  bool get _expanded =>
      _nameFocus.hasFocus ||
      _amountFocus.hasFocus ||
      _nameController.text.isNotEmpty ||
      _amountController.text.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(_refresh);
    _amountFocus.addListener(_onAmountFocusChanged);
  }

  void _onAmountFocusChanged() {
    if (!_amountFocus.hasFocus) {
      AmountCalculator.resolveController(_amountController);
    }
    _refresh();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _nameFocus.removeListener(_refresh);
    _amountFocus.removeListener(_onAmountFocusChanged);
    _nameController.dispose();
    _amountController.dispose();
    _nameFocus.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  String _defaultName(BillEntryType type) {
    switch (type) {
      case BillEntryType.item:
        return 'Item';
      case BillEntryType.tax:
        return 'Tax/Fee';
      case BillEntryType.discount:
        return 'Discount';
    }
  }

  void _submit() {
    final amount = AmountCalculator.evaluate(_amountController.text);
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter an amount greater than 0');
      _amountFocus.requestFocus();
      return;
    }
    final name = _nameController.text.trim().isEmpty
        ? _defaultName(_type)
        : _nameController.text.trim();
    widget.onAdd(name, amount, _type);
    setState(() {
      _nameController.clear();
      _amountController.clear();
      _type = BillEntryType.item;
      _error = null;
    });
    // Ready for the next row straight away.
    _nameFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDiscount = _type == BillEntryType.discount;
    String? currencySymbol;
    try {
      currencySymbol =
          Provider.of<CurrencyProvider>(context, listen: false).currencySymbol;
    } catch (_) {}

    // One tap region for the whole line, so tapping a type chip or
    // calculator operator doesn't count as tapping outside the text field.
    return TextFieldTapRegion(
      child: Card(
        margin: const EdgeInsets.only(bottom: 8.0),
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.add_circle, color: colorScheme.primary),
                    tooltip: 'Add',
                    onPressed: _submit,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _nameController,
                      focusNode: _nameFocus,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => _refresh(),
                      onSubmitted: (_) => _amountFocus.requestFocus(),
                      decoration: InputDecoration(
                        hintText: 'Add ${_defaultName(_type).toLowerCase()}',
                        border: InputBorder.none,
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 112,
                    child: TextField(
                      controller: _amountController,
                      focusNode: _amountFocus,
                      textAlign: TextAlign.end,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [
                        AmountCalculator.inputFormatter,
                      ],
                      textInputAction: TextInputAction.done,
                      onChanged: (_) {
                        if (_error != null) _error = null;
                        _refresh();
                      },
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        hintText: '0.00',
                        prefixText: isDiscount ? '- ' : null,
                        border: InputBorder.none,
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              if (_amountFocus.hasFocus)
                Padding(
                  padding: const EdgeInsets.only(left: 12, bottom: 6),
                  child: AmountCalculatorBar(
                    controller: _amountController,
                    focusNode: _amountFocus,
                    currencySymbol: currencySymbol,
                    onChanged: () {
                      if (_error != null) _error = null;
                      _refresh();
                    },
                  ),
                ),
              if (_expanded)
                Padding(
                  padding: const EdgeInsets.only(left: 12, bottom: 6),
                  child: Wrap(
                    spacing: 6,
                    children: [
                      for (final t in BillEntryType.values)
                        ChoiceChip(
                          label: Text(_defaultName(t),
                              style: const TextStyle(fontSize: 12)),
                          visualDensity: VisualDensity.compact,
                          selected: _type == t,
                          onSelected: (_) => setState(() => _type = t),
                        ),
                    ],
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(left: 12, bottom: 6),
                  child: Text(_error!,
                      style: TextStyle(color: colorScheme.error, fontSize: 12)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
