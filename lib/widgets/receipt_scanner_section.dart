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
  final void Function(int index, BillEntry updated)? onUpdateItem;
  final VoidCallback? onDownloadPdf;

  /// Adds a row typed into the inline "add" line at the end of the list.
  final void Function(String description, double amount, BillEntryType type)?
      onAddEntry;
  final void Function(String description, double amount, BillEntryType type,
      List<String> assignedTo)? onAddEntryWithAssignees;
  final Function(int index)? onDeleteItem;
  final Function(int index)? onAssignAllToItem;
  final File? receiptImageFile;
  final String? receiptImageUrl;
  final VoidCallback? onRemoveReceipt;
  final VoidCallback? onScanReceipt;
  final bool showNoItemsWarning;
  final List<String> availableAssignees;
  final GlobalKey<InlineAddEntryRowState>? inlineRowKey;
  final bool proportionalExtras;
  final ValueChanged<bool>? onProportionalExtrasChanged;

  const ReceiptScannerSection({
    super.key,
    required this.billEntries,
    required this.onBatchAssign,
    required this.onEditItem,
    this.onUpdateItem,
    this.onDownloadPdf,
    this.onAddEntry,
    this.onAddEntryWithAssignees,
    this.onDeleteItem,
    this.onAssignAllToItem,
    this.receiptImageFile,
    this.receiptImageUrl,
    this.onRemoveReceipt,
    this.onScanReceipt,
    this.showNoItemsWarning = false,
    this.availableAssignees = const [],
    this.inlineRowKey,
    this.proportionalExtras = true,
    this.onProportionalExtrasChanged,
  });

  @override
  Widget build(BuildContext context) {
    final hasAttachedBill = receiptImageFile != null ||
        (receiptImageUrl != null && receiptImageUrl!.isNotEmpty);

    if (billEntries.isEmpty) {
      if (onAddEntry == null &&
          onAddEntryWithAssignees == null &&
          !hasAttachedBill &&
          !showNoItemsWarning) {
        return const SizedBox.shrink();
      }
      final theme = Theme.of(context);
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
                    Icons.receipt_long_outlined,
                    size: 20,
                    color: AppSemanticColors.positive(context),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Itemize or Scan Receipt',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (onScanReceipt != null)
                    TextButton.icon(
                      onPressed: onScanReceipt,
                      icon: const Icon(Icons.document_scanner_outlined,
                          size: 18),
                      label: const Text('Scan'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                    ),
                ],
              ),
              if (hasAttachedBill) ...[
                const SizedBox(height: 10),
                _buildAttachedBillCard(context),
              ],
              if (showNoItemsWarning) ...[
                const SizedBox(height: 10),
                _buildNoItemsWarningCard(context),
              ],
              if (onAddEntry != null || onAddEntryWithAssignees != null) ...[
                const SizedBox(height: 12),
                InlineAddEntryRow(
                  key: inlineRowKey,
                  onAdd: onAddEntry ?? (d, a, t) {},
                  onAddWithAssignees: onAddEntryWithAssignees,
                  availableAssignees: availableAssignees,
                ),
              ],
            ],
          ),
        ),
      );
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currencyProvider = Provider.of<CurrencyProvider>(context);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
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
            // Section Title with Item Count & quick actions
            Row(
              children: [
                Icon(
                  Icons.receipt_long_outlined,
                  size: 20,
                  color: AppSemanticColors.positive(context),
                ),
                const SizedBox(width: 8),
                Text(
                  'Receipt Items',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${billEntries.length}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
                const Spacer(),
                if (onBatchAssign != null)
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.people_outline, size: 15),
                    label: const Text('Batch Assign',
                        style: TextStyle(fontSize: 12)),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                    ),
                    onPressed: onBatchAssign,
                  ),
              ],
            ),
            const SizedBox(height: 12),

            if (billEntries.any((e) => e.type != BillEntryType.item) &&
                onProportionalExtrasChanged != null) ...[
              Row(
                children: [
                  Icon(
                    Icons.percent_rounded,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Tax & discount split',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment<bool>(
                        value: true,
                        label: Text('By order %', style: TextStyle(fontSize: 11)),
                      ),
                      ButtonSegment<bool>(
                        value: false,
                        label: Text('Equal', style: TextStyle(fontSize: 11)),
                      ),
                    ],
                    selected: {proportionalExtras},
                    showSelectedIcon: false,
                    onSelectionChanged: (sel) =>
                        onProportionalExtrasChanged!(sel.first),
                    style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],

            // Bill items list inside an outlined container
            Container(
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: theme.dividerColor),
              ),
              child: ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: billEntries.length,
                separatorBuilder: (_, __) =>
                    Divider(height: 1, color: theme.dividerColor),
                itemBuilder: (context, index) {
                  final item = billEntries[index];
                  return _buildItemRow(
                    context,
                    item: item,
                    index: index,
                    currencyProvider: currencyProvider,
                  );
                },
              ),
            ),

            if (onAddEntry != null || onAddEntryWithAssignees != null) ...[
              const SizedBox(height: 12),
              InlineAddEntryRow(
                key: inlineRowKey,
                onAdd: onAddEntry ?? (d, a, t) {},
                onAddWithAssignees: onAddEntryWithAssignees,
                availableAssignees: availableAssignees,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildItemRow(
    BuildContext context, {
    required BillEntry item,
    required int index,
    required CurrencyProvider currencyProvider,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return InkWell(
      onTap: () => _handleEditTap(context, item, index),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (item.type == BillEntryType.discount)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: AppSemanticColors.positive(context)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Discount',
                      style: TextStyle(
                        color: AppSemanticColors.positive(context),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                else if (item.type == BillEntryType.tax)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Tax/Fee',
                      style: TextStyle(
                        color: colorScheme.onSecondaryContainer,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                Expanded(
                  child: Text(
                    item.description,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${item.type == BillEntryType.discount ? "-" : ""}${currencyProvider.format(item.amount)}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: item.type == BillEntryType.discount
                        ? AppSemanticColors.positive(context)
                        : null,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (item.assignedTo.isEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: colorScheme.errorContainer
                                .withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Unassigned',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onErrorContainer,
                            ),
                          ),
                        )
                      else ...[
                        for (final name in item.assignedTo)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              name,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ),
                        if (item.type != BillEntryType.item &&
                            proportionalExtras &&
                            item.assignedTo.length > 1)
                          Text(
                            '· by order %',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: AppSemanticColors.positive(context),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                if (onAssignAllToItem != null)
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => onAssignAllToItem!(index),
                    child: const Text('All', style: TextStyle(fontSize: 12)),
                  ),
                IconButton(
                  icon: Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Assign people',
                  onPressed: () => _handleEditTap(context, item, index),
                ),
                if (onDeleteItem != null)
                  IconButton(
                    icon: Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: AppSemanticColors.negative(context),
                    ),
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Remove',
                    onPressed: () => onDeleteItem!(index),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _handleEditTap(BuildContext context, BillEntry item, int index) {
    if (onUpdateItem == null) {
      onEditItem(item, index);
      return;
    }

    final names = availableAssignees.isNotEmpty
        ? availableAssignees
        : <String>{'You', ...item.assignedTo}.toList();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => EditBillEntrySheet(
        entry: item,
        allNames: names,
        onSave: (updated) => onUpdateItem!(index, updated),
      ),
    );
  }

  Widget _buildAttachedBillCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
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

class EditBillEntrySheet extends StatefulWidget {
  final BillEntry entry;
  final List<String> allNames;
  final ValueChanged<BillEntry> onSave;

  const EditBillEntrySheet({
    super.key,
    required this.entry,
    required this.allNames,
    required this.onSave,
  });

  @override
  State<EditBillEntrySheet> createState() => _EditBillEntrySheetState();
}

class _EditBillEntrySheetState extends State<EditBillEntrySheet> {
  late final TextEditingController _descController;
  late final TextEditingController _amountController;
  final _amountFocus = FocusNode();
  late BillEntryType _type;
  late List<String> _selectedNames;
  String? _error;

  @override
  void initState() {
    super.initState();
    _descController = TextEditingController(text: widget.entry.description);
    _amountController =
        TextEditingController(text: widget.entry.amount.toStringAsFixed(2));
    _type = widget.entry.type;
    _selectedNames = List<String>.from(widget.entry.assignedTo);
    _amountFocus.addListener(() {
      if (!_amountFocus.hasFocus) {
        AmountCalculator.resolveController(_amountController);
      }
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _descController.dispose();
    _amountController.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  void _save() {
    final amount = AmountCalculator.evaluate(_amountController.text);
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter an amount greater than 0');
      return;
    }
    final desc = _descController.text.trim();
    widget.onSave(BillEntry(
      description: desc.isEmpty ? widget.entry.description : desc,
      amount: amount,
      assignedTo: _selectedNames,
      type: _type,
    ));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String? currencySymbol;
    try {
      currencySymbol =
          Provider.of<CurrencyProvider>(context, listen: false).currencySymbol;
    } catch (_) {}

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
                'Edit Item',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 14),
              SegmentedButton<BillEntryType>(
                segments: const [
                  ButtonSegment(value: BillEntryType.item, label: Text('Item')),
                  ButtonSegment(
                      value: BillEntryType.tax, label: Text('Tax/Fee')),
                  ButtonSegment(
                      value: BillEntryType.discount, label: Text('Discount')),
                ],
                selected: {_type},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _type = s.first),
                style: SegmentedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Item name',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextFieldTapRegion(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _amountController,
                      focusNode: _amountFocus,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [AmountCalculator.inputFormatter],
                      decoration: InputDecoration(
                        labelText: 'Amount',
                        prefixText:
                            _type == BillEntryType.discount ? '- ' : null,
                        errorText: _error,
                        isDense: true,
                      ),
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                    ),
                    if (_amountFocus.hasFocus)
                      AmountCalculatorBar(
                        controller: _amountController,
                        focusNode: _amountFocus,
                        currencySymbol: currencySymbol,
                        onChanged: () => setState(() {}),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Shared by', style: theme.textTheme.titleSmall),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        if (_selectedNames.length == widget.allNames.length) {
                          _selectedNames.clear();
                        } else {
                          _selectedNames = List<String>.from(widget.allNames);
                        }
                      });
                    },
                    child: Text(
                      _selectedNames.length == widget.allNames.length
                          ? 'Clear all'
                          : 'Select all',
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final name in widget.allNames)
                    FilterChip(
                      label: Text(name),
                      selected: _selectedNames.contains(name),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            if (!_selectedNames.contains(name)) {
                              _selectedNames.add(name);
                            }
                          } else {
                            _selectedNames.remove(name);
                          }
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: _save,
                child: const Text('Save item'),
              ),
            ],
          ),
        ),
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
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () {
            FocusManager.instance.primaryFocus?.unfocus();
            widget.onSave(selectedNames);
            Navigator.pop(context);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Inline insert row for itemized entries: type selector, name, amount (with
/// expression calculator), optional quick assignee chips, and explicit Add CTA.
class InlineAddEntryRow extends StatefulWidget {
  final void Function(String description, double amount, BillEntryType type)
      onAdd;
  final void Function(String description, double amount, BillEntryType type,
      List<String> assignedTo)? onAddWithAssignees;
  final List<String> availableAssignees;

  const InlineAddEntryRow({
    super.key,
    required this.onAdd,
    this.onAddWithAssignees,
    this.availableAssignees = const [],
  });

  @override
  State<InlineAddEntryRow> createState() => InlineAddEntryRowState();
}

class InlineAddEntryRowState extends State<InlineAddEntryRow> {
  final _nameController = TextEditingController();
  final _amountController = TextEditingController();
  final _nameFocus = FocusNode();
  final _amountFocus = FocusNode();
  BillEntryType _type = BillEntryType.item;
  String? _error;
  List<String>? _customAssignees;

  bool get hasPendingInput =>
      _nameController.text.trim().isNotEmpty ||
      _amountController.text.trim().isNotEmpty;

  /// Commits any valid pending entry when the parent saves the expense.
  /// Returns true if an entry was committed, false if nothing valid was pending.
  bool tryCommitPending() {
    final amount = AmountCalculator.evaluate(_amountController.text);
    if (amount == null || amount <= 0) return false;
    final name = _nameController.text.trim().isEmpty
        ? _defaultName(_type)
        : _nameController.text.trim();
    final assignees = _effectiveAssignees;
    if (widget.onAddWithAssignees != null && assignees != null) {
      widget.onAddWithAssignees!(name, amount, _type, assignees);
    } else {
      widget.onAdd(name, amount, _type);
    }
    _clearFields();
    return true;
  }

  List<String>? get _effectiveAssignees {
    if (widget.availableAssignees.isEmpty) return null;
    if (_customAssignees == null) {
      return List<String>.from(widget.availableAssignees);
    }
    final valid = _customAssignees!
        .where((n) => widget.availableAssignees.contains(n))
        .toList();
    return valid;
  }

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

  void _clearFields() {
    setState(() {
      _nameController.clear();
      _amountController.clear();
      _type = BillEntryType.item;
      _customAssignees = null;
      _error = null;
    });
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
    final assignees = _effectiveAssignees;
    if (widget.onAddWithAssignees != null && assignees != null) {
      widget.onAddWithAssignees!(name, amount, _type, assignees);
    } else {
      widget.onAdd(name, amount, _type);
    }
    _clearFields();
    _nameFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDiscount = _type == BillEntryType.discount;
    String? currencySymbol;
    try {
      currencySymbol =
          Provider.of<CurrencyProvider>(context, listen: false).currencySymbol;
    } catch (_) {}

    final assignees = _effectiveAssignees;

    return TextFieldTapRegion(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: (_nameFocus.hasFocus || _amountFocus.hasFocus)
                ? colorScheme.primary
                : theme.dividerColor,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Always-visible compact type chips — no sudden height jump
            Wrap(
              spacing: 6,
              children: [
                for (final t in BillEntryType.values)
                  ChoiceChip(
                    label: Text(
                      _defaultName(t),
                      style: const TextStyle(fontSize: 12),
                    ),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    showCheckmark: false,
                    selected: _type == t,
                    onSelected: (_) => setState(() => _type = t),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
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
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 104,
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
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  icon: Icon(Icons.add, color: colorScheme.onPrimaryContainer),
                  style: IconButton.styleFrom(
                    backgroundColor: colorScheme.primaryContainer,
                  ),
                  tooltip: 'Add',
                  onPressed: _submit,
                ),
              ],
            ),
            if (_amountFocus.hasFocus)
              Padding(
                padding: const EdgeInsets.only(top: 4),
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
            if (widget.availableAssignees.isNotEmpty &&
                (_nameFocus.hasFocus ||
                    _amountFocus.hasFocus ||
                    hasPendingInput)) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Text(
                      'For: ',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 4),
                    for (final name in widget.availableAssignees)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          label:
                              Text(name, style: const TextStyle(fontSize: 11)),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          showCheckmark: false,
                          selected: assignees?.contains(name) ?? true,
                          onSelected: (selected) {
                            setState(() {
                              final current = List<String>.from(
                                _customAssignees ?? widget.availableAssignees,
                              );
                              if (selected) {
                                if (!current.contains(name)) current.add(name);
                              } else {
                                current.remove(name);
                              }
                              _customAssignees = current;
                            });
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _error!,
                  style: TextStyle(color: colorScheme.error, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
