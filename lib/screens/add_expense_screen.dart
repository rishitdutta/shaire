import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shaire/database/expense.dart';
import 'package:shaire/providers/expense_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../database/receipt.dart';
import '../providers/currency_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import '../providers/user_provider.dart';
import '../services/amount_calculator.dart';
import '../services/bill_service.dart';
import '../services/expense_draft_service.dart';
import '../services/custom_friend_identity.dart';
import '../services/expense_write_service.dart';
import '../services/money.dart';
import '../services/split_calculator.dart';
import '../services/activity_log_service.dart';
import '../services/logger_service.dart';
import '../database/notifications.dart' as app_notif;
import '../services/offline_queue_service.dart';
import '../services/pdf_service.dart';
import '../theme/theme.dart';
import '../widgets/amount_calculator_bar.dart';
import '../widgets/contact_selector_section.dart';
import '../widgets/expense_summary_bar.dart';
import '../widgets/loading_spinner.dart';
import '../widgets/receipt_scanner_section.dart';
import '../widgets/split_options_widget.dart';
import '../models/expense_category.dart';
import '../services/contacts_repository.dart';
import '../services/friendly_error.dart';

class AddExpenseScreen extends StatefulWidget {
  final int? groupId;
  final String? groupName;
  final dynamic friendId;
  final String? friendName;
  final bool resumeDraft;
  final Expense? editingExpense;
  final List<Map<String, dynamic>>? initialParticipants;

  const AddExpenseScreen({
    super.key,
    this.groupId,
    this.groupName,
    this.friendId,
    this.friendName,
    this.resumeDraft = false,
    this.editingExpense,
    this.initialParticipants,
  });

  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends State<AddExpenseScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  // Form key for validation
  final _formKey = GlobalKey<FormState>();

  // Tab controller
  late TabController _tabController;

  // Selected split type
  SplitType _splitType = SplitType.equal;

  // Friends & Groups data
  var _availableContacts = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> _selectedContactsData = [];
  int? _activeGroupId;
  String? _activeGroupName;
  int _groupMemberPrefillCount = 0;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  final _supabase = Supabase.instance.client;
  final _contacts = ContactsRepository();

  // Form fields
  final TextEditingController _descriptionController = TextEditingController();
  DateTime _selectedDate = DateTime.now();
  String? _selectedCategory;
  final TextEditingController _totalAmountController = TextEditingController();
  final FocusNode _totalAmountFocusNode = FocusNode();

  // Individual amount/percentage controllers (created dynamically)
  final Map<String, TextEditingController> _individualAmountControllers = {};
  final Map<String, TextEditingController> _individualPercentControllers = {};

  // Available categories
  final List<String> _categories = ExpenseCategory.labels;

  // Bill entries from receipt scan
  final List<BillEntry> _billEntries = [];
  bool _noItemsExtractedFromScan = false;

  // Loading state
  bool _isLoading = false;
  bool _isSaving = false;
  String _loadingMessage = 'Saving expense & updating balances...';

  // Services
  final BillService _billService = BillService();
  final ReceiptService _receiptService = ReceiptService();
  int? _currentReceiptId;
  File? _receiptImageFile;

  Timer? _debounceTimer;
  String _payerId = 'you';
  String _payerName = 'You';
  bool _isMultiplePayers = false;
  Map<String, double> _payerAmounts = {};
  bool _isDiscardedOrSaved = false;

  /// Currency of this expense (defaults to the user's currency; an edited
  /// expense keeps its own).
  late String _currencyCode;

  /// Scoped over this screen so every child widget (split rows, bill items,
  /// payer dialog) shows this expense's currency, not the user's default.
  late final CurrencyProvider _expenseCurrency =
      CurrencyProvider.fixed(_currencyCode);

  /// Generated once per new expense so retries and the offline queue can
  /// never create it twice.
  final String _clientId = const Uuid().v4();

  String get _currencySymbol => CurrencyProvider.symbolFor(_currencyCode);
  String _fmt(double amount) =>
      CurrencyProvider.formatAmountIn(amount, _currencyCode);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _saveCurrentDraft();
    }
  }

  void _scheduleAutoSave() {
    if (_isDiscardedOrSaved) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 500), () {
      _saveCurrentDraft();
    });
  }

  bool get _hasMeaningfulContent {
    if (_isDiscardedOrSaved) return false;
    if (_descriptionController.text.trim().isNotEmpty) return true;
    final amt = AmountCalculator.evaluate(_totalAmountController.text) ?? 0;
    if (amt > 0) return true;
    if (_billEntries.isNotEmpty) return true;
    if (_receiptImageFile != null) return true;
    if (_isMultiplePayers && _payerAmounts.values.any((v) => v > 0)) {
      return true;
    }

    final int prefilledCount =
        _groupMemberPrefillCount + (widget.friendId != null ? 1 : 0);
    if (_selectedContactsData.length > prefilledCount) return true;

    return false;
  }

  Future<void> _saveCurrentDraft() async {
    if (_isDiscardedOrSaved) return;
    if (!_hasMeaningfulContent) {
      await ExpenseDraftService.clearDraft();
      return;
    }

    final draft = ExpenseDraft(
      description: _descriptionController.text,
      totalAmount: AmountCalculator.evaluate(_totalAmountController.text),
      category: _selectedCategory,
      date: _selectedDate,
      splitType: _getSplitTypeString(_splitType),
      selectedContacts: _selectedContactsData,
      individualAmounts:
          _individualAmountControllers.map((k, v) => MapEntry(k, v.text)),
      individualPercents:
          _individualPercentControllers.map((k, v) => MapEntry(k, v.text)),
      billEntries: _billEntries,
      receiptImagePath: _receiptImageFile?.path,
      currentReceiptId: _currentReceiptId,
      groupId: _activeGroupId,
      groupName: widget.groupName,
      friendId: widget.friendId,
      friendName: widget.friendName,
      payerId: _payerId,
      payerName: _payerName,
      isMultiplePayers: _isMultiplePayers,
      payerAmounts: _payerAmounts,
    );
    await ExpenseDraftService.saveDraft(draft);
  }

  Future<void> _checkAndLoadDraft() async {
    if (widget.resumeDraft) {
      await _loadDraftFromStorage();
    } else if (widget.groupId == null && widget.friendId == null) {
      final draft = await ExpenseDraftService.getDraft();
      if (draft != null && draft.hasContent) {
        await _applyDraft(draft);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Resumed unfinished expense draft'),
            duration: Duration(seconds: 3),
          ),
        );
      }
    }
  }

  Future<void> _loadDraftFromStorage() async {
    final draft = await ExpenseDraftService.getDraft();
    if (draft != null && mounted) {
      await _applyDraft(draft);
    }
  }

  Future<void> _applyDraft(ExpenseDraft draft) async {
    setState(() {
      _descriptionController.text = draft.description;
      if (draft.totalAmount != null && draft.totalAmount! > 0) {
        _totalAmountController.text = draft.totalAmount!.toStringAsFixed(2);
      }
      _selectedCategory = draft.category;
      _selectedDate = draft.date;
      _payerId = draft.payerId;
      _payerName = draft.payerName;
      _isMultiplePayers = draft.isMultiplePayers;
      _payerAmounts = Map<String, double>.from(draft.payerAmounts);

      if (draft.splitType == 'exact' || draft.splitType == 'manual') {
        _splitType = SplitType.manual;
        _tabController.index = 1;
      } else if (draft.splitType == 'percentage') {
        _splitType = SplitType.percentage;
        _tabController.index = 2;
      } else {
        _splitType = SplitType.equal;
        _tabController.index = 0;
      }

      _selectedContactsData.clear();
      for (final c in draft.selectedContacts) {
        _selectedContactsData.add(c);
        final id = c['id'].toString();
        _individualAmountControllers[id] = TextEditingController(
          text: draft.individualAmounts[id] ?? '0.00',
        );
        _individualPercentControllers[id] = TextEditingController(
          text: draft.individualPercents[id] ?? '0',
        );
      }

      if (draft.individualAmounts.containsKey('you')) {
        _individualAmountControllers['you'] = TextEditingController(
          text: draft.individualAmounts['you'] ?? '',
        );
      }
      if (draft.individualPercents.containsKey('you')) {
        _individualPercentControllers['you'] = TextEditingController(
          text: draft.individualPercents['you'] ?? '0',
        );
      }

      _billEntries.clear();
      _billEntries.addAll(draft.billEntries);

      if (draft.receiptImagePath != null) {
        final f = File(draft.receiptImagePath!);
        if (f.existsSync()) {
          _receiptImageFile = f;
        }
      }
      _currentReceiptId = draft.currentReceiptId;
    });

    _updateSplitAmounts();
  }

  String _getCurrentUserName() {
    try {
      final userProvider = Provider.of<UserProvider>(context, listen: false);
      final fullName = userProvider.userData?['full_name'] as String?;
      if (fullName != null && fullName.trim().isNotEmpty) {
        return fullName.trim();
      }
      final username = userProvider.userData?['username'] as String?;
      if (username != null && username.trim().isNotEmpty) {
        return username.trim();
      }
    } catch (_) {}

    final user = _supabase.auth.currentUser;
    final metaName = user?.userMetadata?['full_name'] as String? ??
        user?.userMetadata?['name'] as String?;
    if (metaName != null && metaName.trim().isNotEmpty) {
      return metaName.trim();
    }
    if (user?.email != null && user!.email!.isNotEmpty) {
      return user.email!.split('@').first;
    }
    return 'User';
  }

  Future<bool?> _showDiscardDialog() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard Expense?'),
        content: const Text(
          'You have unsaved changes. Are you sure you want to discard this expense?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep Editing'),
          ),
          TextButton(
            style: TextButton.styleFrom(
                foregroundColor: AppSemanticColors.negative(context)),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
  }

  String get _payerSummaryText {
    if (!_isMultiplePayers) {
      return _payerName;
    }
    final payersWithAmount =
        _payerAmounts.entries.where((e) => e.value > 0.01).toList();
    if (payersWithAmount.isEmpty) {
      return 'Multiple people';
    } else if (payersWithAmount.length == 1) {
      return _getPayerNameById(payersWithAmount.first.key);
    } else if (payersWithAmount.length == 2) {
      final name1 = _getPayerNameById(payersWithAmount[0].key);
      final name2 = _getPayerNameById(payersWithAmount[1].key);
      return '$name1 & $name2';
    } else {
      return '${payersWithAmount.length} people';
    }
  }

  String _getPayerNameById(String id) {
    if (id == 'you') return 'You';
    final contact = _selectedContactsData.firstWhere(
      (c) => c['id'].toString() == id,
      orElse: () => {'name': 'Friend'},
    );
    return contact['name'] as String? ?? 'Friend';
  }

  void _showPayerSelectionDialog() {
    final List<Map<String, dynamic>> payerOptions = [
      {'id': 'you', 'name': 'You (Current User)'},
      ..._selectedContactsData.where((c) => c['isGroup'] != true),
    ];

    bool tempIsMultiple = _isMultiplePayers;
    String tempPayerId = _payerId;
    final Map<String, double> tempPayerAmounts =
        Map<String, double>.from(_payerAmounts);
    final Map<String, TextEditingController> amountControllers = {};
    final Map<String, FocusNode> amountFocusNodes = {};
    String? focusedPayerId;
    bool focusListenersAttached = false;

    for (final opt in payerOptions) {
      final id = opt['id'].toString();
      final val = tempPayerAmounts[id];
      amountControllers[id] = TextEditingController(
        text: (val != null && val > 0) ? val.toStringAsFixed(2) : '',
      );
      amountFocusNodes[id] = FocusNode();
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (!focusListenersAttached) {
            focusListenersAttached = true;
            for (final id in amountFocusNodes.keys) {
              final node = amountFocusNodes[id]!;
              node.addListener(() {
                if (!ctx.mounted) return;
                if (node.hasFocus) {
                  setDialogState(() => focusedPayerId = id);
                } else {
                  final ctrl = amountControllers[id];
                  if (ctrl != null && AmountCalculator.resolveController(ctrl)) {
                    tempPayerAmounts[id] =
                        AmountCalculator.evaluate(ctrl.text) ?? 0.0;
                  }
                  if (focusedPayerId == id) {
                    setDialogState(() => focusedPayerId = null);
                  }
                }
              });
            }
          }

          final theme = Theme.of(context);
          final colorScheme = theme.colorScheme;
          final currencySymbol = _currencySymbol;
          final currentBill =
              AmountCalculator.evaluate(_totalAmountController.text) ?? 0.0;
          final currentPaid =
              tempPayerAmounts.values.fold(0.0, (sum, val) => sum + val);
          final diff = currentBill - currentPaid;
          final bool isBalanced = currentBill > 0 && diff.abs() < 0.01;
          final activeCtrl =
              focusedPayerId != null ? amountControllers[focusedPayerId] : null;
          final activeFocus =
              focusedPayerId != null ? amountFocusNodes[focusedPayerId] : null;

          return AlertDialog(
            title: const Text('Who paid for this expense?'),
            contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Mode switcher
                    Center(
                      child: SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment<bool>(
                            value: false,
                            label: Text('Single Person'),
                            icon: Icon(Icons.person_outline, size: 18),
                          ),
                          ButtonSegment<bool>(
                            value: true,
                            label: Text('Multiple People'),
                            icon: Icon(Icons.group_outlined, size: 18),
                          ),
                        ],
                        selected: {tempIsMultiple},
                        onSelectionChanged: (newSelection) {
                          setDialogState(() {
                            tempIsMultiple = newSelection.first;
                            if (tempIsMultiple && tempPayerAmounts.isEmpty) {
                              if (currentBill > 0) {
                                tempPayerAmounts[tempPayerId] = currentBill;
                                amountControllers[tempPayerId]?.text =
                                    currentBill.toStringAsFixed(2);
                              }
                            }
                          });
                        },
                      ),
                    ),
                    const SizedBox(height: 16),

                    if (!tempIsMultiple) ...[
                      // Single person list
                      ...payerOptions.map((option) {
                        final optionId = option['id'].toString();
                        final isSelected = tempPayerId == optionId;
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          leading: CircleAvatar(
                            backgroundColor: isSelected
                                ? colorScheme.primaryContainer
                                : colorScheme.surfaceContainerHighest,
                            child: Icon(
                              optionId == 'you' ? Icons.person : Icons.face,
                              color: isSelected
                                  ? colorScheme.onPrimaryContainer
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                          title: Text(
                            option['name'] as String,
                            style: TextStyle(
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                          trailing: isSelected
                              ? Icon(Icons.check_circle,
                                  color: colorScheme.primary)
                              : null,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          onTap: () {
                            setState(() {
                              _isMultiplePayers = false;
                              _payerId = optionId;
                              _payerName = optionId == 'you'
                                  ? 'You'
                                  : (option['name'] as String);
                            });
                            Navigator.pop(ctx);
                            _scheduleAutoSave();
                          },
                        );
                      }),
                    ] else ...[
                      // Multiple people mode
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: theme.dividerColor),
                        ),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Total Bill: ${_fmt(currentBill)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  'Total Paid: ${_fmt(currentPaid)}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: isBalanced
                                        ? AppSemanticColors.positive(context)
                                        : (diff > 0.01
                                            ? Colors.orange
                                            : AppSemanticColors.negative(
                                                context)),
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
                                            .withValues(alpha: 0.15)
                                        : (diff > 0.01
                                            ? Colors.orange
                                                .withValues(alpha: 0.15)
                                            : AppSemanticColors.negative(
                                                    context)
                                                .withValues(alpha: 0.15)),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    currentBill <= 0
                                        ? 'Enter bill amount'
                                        : isBalanced
                                            ? 'Amounts match ✓'
                                            : diff > 0.01
                                                ? '${_fmt(diff)} remaining'
                                                : 'Exceeds by ${_fmt(-diff)}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: isBalanced
                                          ? AppSemanticColors.positive(context)
                                          : (diff > 0.01
                                              ? Colors.orange.shade800
                                              : AppSemanticColors.negative(
                                                  context)),
                                    ),
                                  ),
                                ),
                                if (currentBill > 0)
                                  TextButton.icon(
                                    onPressed: () {
                                      setDialogState(() {
                                        final perPerson =
                                            payerOptions.isNotEmpty
                                                ? (currentBill /
                                                    payerOptions.length)
                                                : 0.0;
                                        for (final opt in payerOptions) {
                                          final id = opt['id'].toString();
                                          tempPayerAmounts[id] = perPerson;
                                          amountControllers[id]?.text =
                                              perPerson > 0
                                                  ? perPerson.toStringAsFixed(2)
                                                  : '';
                                        }
                                      });
                                    },
                                    icon: const Icon(Icons.pie_chart_outline,
                                        size: 14),
                                    label: const Text('Split equally',
                                        style: TextStyle(fontSize: 11)),
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      TextFieldTapRegion(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ...payerOptions.map((option) {
                              final optionId = option['id'].toString();
                              final name = optionId == 'you'
                                  ? 'You'
                                  : (option['name'] as String);
                              final controller = amountControllers[optionId] ??
                                  TextEditingController();

                              return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 4.0),
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 16,
                                      backgroundColor:
                                          colorScheme.surfaceContainerHighest,
                                      child: Icon(
                                        optionId == 'you'
                                            ? Icons.person
                                            : Icons.face,
                                        size: 16,
                                        color: colorScheme.onSurfaceVariant,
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
                                      width: 110,
                                      height: 40,
                                      child: TextField(
                                        controller: controller,
                                        focusNode: amountFocusNodes[optionId],
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true),
                                        inputFormatters: [
                                          AmountCalculator.inputFormatter,
                                        ],
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(fontSize: 14),
                                        decoration: InputDecoration(
                                          prefixText: currencySymbol,
                                          prefixStyle: TextStyle(
                                            fontSize: 14,
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                          hintText: '0.00',
                                          isDense: true,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 10, vertical: 8),
                                          border: OutlineInputBorder(
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            borderSide: BorderSide(
                                                color: theme.dividerColor),
                                          ),
                                          enabledBorder: OutlineInputBorder(
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            borderSide: BorderSide(
                                                color: theme.dividerColor),
                                          ),
                                        ),
                                        onChanged: (val) {
                                          setDialogState(() {
                                            final parsed =
                                                AmountCalculator.evaluate(
                                                        val) ??
                                                    0.0;
                                            tempPayerAmounts[optionId] = parsed;
                                          });
                                        },
                                        onSubmitted: (_) {
                                          if (AmountCalculator.resolveController(
                                              controller)) {
                                            setDialogState(() {
                                              tempPayerAmounts[optionId] =
                                                  AmountCalculator.evaluate(
                                                          controller.text) ??
                                                      0.0;
                                            });
                                          }
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                            if (activeCtrl != null &&
                                activeFocus != null &&
                                activeFocus.hasFocus)
                              AmountCalculatorBar(
                                controller: activeCtrl,
                                focusNode: activeFocus,
                                currencySymbol: currencySymbol,
                                onChanged: () {
                                  setDialogState(() {
                                    tempPayerAmounts[focusedPayerId!] =
                                        AmountCalculator.evaluate(
                                                activeCtrl.text) ??
                                            0.0;
                                  });
                                },
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              if (tempIsMultiple)
                ElevatedButton(
                  onPressed: () {
                    if (currentBill > 0 &&
                        (currentPaid - currentBill).abs() > 0.05) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Total paid (${_fmt(currentPaid)}) must match bill amount (${_fmt(currentBill)})',
                          ),
                          backgroundColor: AppSemanticColors.negativeFill,
                          duration: const Duration(seconds: 2),
                        ),
                      );
                      return;
                    }
                    if (currentBill == 0 && currentPaid > 0) {
                      _totalAmountController.text =
                          currentPaid.toStringAsFixed(2);
                    }
                    setState(() {
                      _isMultiplePayers = true;
                      _payerAmounts =
                          Map<String, double>.from(tempPayerAmounts);
                    });
                    Navigator.pop(ctx);
                    _scheduleAutoSave();
                  },
                  child: const Text('Done'),
                ),
            ],
          );
        },
      ),
    ).whenComplete(() {
      for (final c in amountControllers.values) {
        c.dispose();
      }
      for (final f in amountFocusNodes.values) {
        f.dispose();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_handleTabChange);
    _currencyCode = widget.editingExpense?.currency ??
        Provider.of<CurrencyProvider>(context, listen: false).currencyCode;

    _searchController.addListener(_updateSearchQuery);
    _totalAmountController.addListener(_updateSplitAmounts);
    _descriptionController.addListener(_scheduleAutoSave);
    _totalAmountController.addListener(_scheduleAutoSave);
    _totalAmountFocusNode.addListener(_onTotalAmountFocusChanged);

    _loadContactsData();

    // Pre-fill group info by expanding into individual group members so the
    // user can assign splits, payers, and bill items per member.
    if (widget.groupName != null && widget.groupId != null) {
      _activeGroupId = widget.groupId;
      _activeGroupName = widget.groupName;
      _selectGroupMembers(widget.groupId!, widget.groupName!, isPrefill: true);
    }

    // Pre-fill friend info if provided
    if (widget.friendName != null && widget.friendId != null) {
      _addSelectedContact({
        'id': widget.friendId,
        'name': widget.friendName!,
        'isGroup': false,
      });
    }

    if (widget.editingExpense != null) {
      _prefillForEdit(widget.editingExpense!);
    } else {
      _checkAndLoadDraft();
    }
  }

  void _onTotalAmountFocusChanged() {
    if (!mounted) return;
    if (!_totalAmountFocusNode.hasFocus) {
      if (AmountCalculator.resolveController(_totalAmountController)) {
        _updateSplitAmounts();
      }
    }
    setState(() {});
  }

  void _handleTabChange() {
    if (!mounted) return;
    setState(() {
      _splitType = SplitType.values[_tabController.index];
      _updateSplitAmounts();
    });
  }

  void _updateSearchQuery() {
    setState(() {
      _searchQuery = _searchController.text;
    });
  }

  void _updateSplitAmounts() {
    if (!mounted || _selectedContactsData.isEmpty) return;

    // Equal split calculation
    if (_splitType == SplitType.equal) {
      // Show the exact cent amounts that will be saved (e.g. 33.34 / 33.33 /
      // 33.33), not a rounded per-person figure that doesn't add up.
      final keys = [
        'you',
        for (final c in _selectedContactsData)
          if (c['isGroup'] != true) c['id'].toString(),
      ];
      final shares = SplitCalculator.equalShares(
          Money.parseCents(_totalAmountController.text) ?? 0, keys);
      shares.forEach((k, cents) {
        _individualAmountControllers[k]?.text =
            Money.fromCents(cents).toStringAsFixed(2);
      });
    }
    // For percentage splits, update amounts based on percentages
    else if (_splitType == SplitType.percentage) {
      final totalAmount =
          AmountCalculator.evaluate(_totalAmountController.text) ?? 0;

      for (final contact in _selectedContactsData) {
        final id = contact['id'].toString();
        final percentage =
            double.tryParse(_individualPercentControllers[id]?.text ?? '0') ??
                0;
        _individualAmountControllers[id]?.text =
            ((percentage / 100) * totalAmount).toStringAsFixed(2);
      }
    }

    setState(() {});
  }

  Future<void> _selectGroupMembers(int groupId, String groupName,
      {bool isPrefill = false}) async {
    setState(() {
      _activeGroupId = groupId;
      _activeGroupName = groupName;
    });

    try {
      final currentUserId = _supabase.auth.currentUser?.id;
      final members =
          await _contacts.groupMembers(groupId, excludeUserId: currentUserId);

      if (!mounted) return;
      int added = 0;
      for (final m in members) {
        _addSelectedContact({
          'id': m.userId,
          'name': m.name,
          'username': m.username,
          'avatar_url': m.avatarUrl,
          'is_custom': false,
          'isGroup': false,
        });
        added++;
      }
      if (isPrefill && mounted) {
        setState(() {
          _groupMemberPrefillCount = added;
        });
      }
    } catch (e) {
      LoggerService.warning('Failed to load group members: $e');
    }
  }

  void _prefillForEdit(Expense exp) {
    _descriptionController.text = exp.description;
    _totalAmountController.text = exp.totalAmount.toStringAsFixed(2);
    _selectedDate = exp.date;
    _selectedCategory = exp.categoryName;
    if (exp.groupId != null) {
      _activeGroupId = exp.groupId;
    }
    if (exp.splitType == 'manual' || exp.splitType == 'exact') {
      _splitType = SplitType.manual;
      _tabController.index = 1;
    } else if (exp.splitType == 'percentage') {
      _splitType = SplitType.percentage;
      _tabController.index = 2;
    } else {
      _splitType = SplitType.equal;
      _tabController.index = 0;
    }

    final List<Map<String, dynamic>> payers = [];
    final currentUid = _supabase.auth.currentUser?.id;

    for (final p in widget.initialParticipants ?? const []) {
      final rawId = p['id']?.toString() ?? '';
      final isYou = p['is_you'] == true ||
          (currentUid != null && rawId == currentUid) ||
          rawId == 'you';
      final share = (p['share_amount'] as num?)?.toDouble() ?? 0.0;
      final paid = (p['paid_amount'] as num?)?.toDouble() ?? 0.0;

      if (paid > 0.01) {
        payers.add({
          'id': isYou ? 'you' : rawId,
          'name': isYou ? 'You' : (p['name'] ?? 'Friend').toString(),
          'paid': paid,
        });
      }

      if (isYou) {
        _individualAmountControllers['you'] ??= TextEditingController();
        _individualAmountControllers['you']!.text = share.toStringAsFixed(2);
        if (exp.totalAmount > 0) {
          _individualPercentControllers['you'] ??= TextEditingController();
          _individualPercentControllers['you']!.text =
              ((share / exp.totalAmount) * 100).toStringAsFixed(1);
        }
        continue;
      }

      _addSelectedContact({
        'id': p['id'],
        'name': p['name'],
        'is_custom': p['is_custom'] == true,
        'isGroup': false,
      });
      _individualAmountControllers[rawId]?.text = share.toStringAsFixed(2);
      if (exp.totalAmount > 0) {
        _individualPercentControllers[rawId]?.text =
            ((share / exp.totalAmount) * 100).toStringAsFixed(1);
      }
    }

    if (payers.length == 1) {
      _isMultiplePayers = false;
      _payerId = payers.first['id'] as String;
      _payerName = payers.first['name'] as String;
      _payerAmounts.clear();
    } else if (payers.length > 1) {
      _isMultiplePayers = true;
      _payerAmounts.clear();
      for (final py in payers) {
        _payerAmounts[py['id'] as String] = py['paid'] as double;
      }
    }

    ExpenseDraftService.loadBillEntriesForExpense(exp.id).then((entries) {
      if (!mounted || entries.isEmpty) return;
      setState(() {
        _billEntries
          ..clear()
          ..addAll(entries);
      });
    });
  }

  void _addSelectedContact(Map<String, dynamic> contact) {
    final currentUid = _supabase.auth.currentUser?.id;
    final rawId = contact['id']?.toString();
    final linkedId = contact['linked_user_id']?.toString();
    final effectiveId =
        (linkedId != null && linkedId.isNotEmpty) ? linkedId : rawId;

    if (contact['isGroup'] != true &&
        currentUid != null &&
        effectiveId == currentUid) {
      return; // Never add yourself as a duplicate friend contact
    }

    if (_selectedContactsData.any((c) {
      final cRaw = c['id']?.toString();
      final cLinked = c['linked_user_id']?.toString();
      final cEff = (cLinked != null && cLinked.isNotEmpty) ? cLinked : cRaw;
      return c['isGroup'] == contact['isGroup'] &&
          (cRaw == rawId || (effectiveId != null && cEff == effectiveId));
    })) {
      return; // Already selected
    }

    setState(() {
      _selectedContactsData.add(contact);

      // Create controllers for this contact
      final id = contact['id'].toString();
      _individualAmountControllers[id] = TextEditingController();
      _individualPercentControllers[id] = TextEditingController(text: '0');

      // Set default values
      _updateSplitAmounts();
    });
  }

  void _removeSelectedContact(Map<String, dynamic> contact) {
    setState(() {
      _selectedContactsData.removeWhere((c) =>
          c['id'] == contact['id'] && c['isGroup'] == contact['isGroup']);

      // Clean up controllers
      final id = contact['id'].toString();
      _individualAmountControllers[id]?.dispose();
      _individualPercentControllers[id]?.dispose();
      _individualAmountControllers.remove(id);
      _individualPercentControllers.remove(id);
      _payerAmounts.remove(id);
      if (_payerId == id) {
        _payerId = 'you';
        _payerName = 'You';
      }

      // Recalculate splits
      _updateSplitAmounts();
    });
  }

  void _populateContactsFromProviders(
      FriendProvider friendProvider, GroupProvider groupProvider) {
    final Map<String, Map<String, dynamic>> contactMap = {};

    for (final f in friendProvider.friends) {
      final id = f['id'].toString();
      final isCustom = f['is_custom'] == true;
      contactMap[id] = {
        'id': id,
        'name': f['full_name'] ?? f['username'] ?? 'Friend',
        'username': f['username'],
        'avatar_url': f['avatar_url'],
        'is_custom': isCustom,
        'linked_user_id': f['linked_user_id']?.toString(),
        'isGroup': false,
      };
    }

    final List<Map<String, dynamic>> groups = groupProvider.groups.map((g) {
      return {
        'id': g['id'],
        'name': g['name'],
        'isGroup': true,
      };
    }).toList();

    final allFriends = contactMap.values.toList();
    _availableContacts = [...allFriends, ...groups];
  }

  Future<void> _loadContactsData() async {
    try {
      final friendProvider =
          Provider.of<FriendProvider>(context, listen: false);
      final groupProvider = Provider.of<GroupProvider>(context, listen: false);

      // If providers already have cached contacts, populate immediately with no spinner!
      final bool hasCached =
          friendProvider.friends.isNotEmpty || groupProvider.groups.isNotEmpty;
      if (hasCached) {
        setState(() {
          _populateContactsFromProviders(friendProvider, groupProvider);
        });
      } else {
        setState(() {
          _isLoading = true;
          _loadingMessage = 'Loading friends and groups...';
        });
      }

      await Future.wait([
        friendProvider.fetchFriendsAndRequests(),
        groupProvider.fetchGroups(),
      ]);

      final Map<String, Map<String, dynamic>> contactMap = {};

      // 1. Add all friends from friendProvider
      for (final f in friendProvider.friends) {
        final id = f['id'].toString();
        final isCustom = f['is_custom'] == true;
        contactMap[id] = {
          'id': id,
          'name': f['full_name'] ?? f['username'] ?? 'Friend',
          'username': f['username'],
          'avatar_url': f['avatar_url'],
          'is_custom': isCustom,
          'linked_user_id': f['linked_user_id']?.toString(),
          'isGroup': false,
        };
      }

      // 2. Also query custom_friends directly as a guaranteed fallback
      final userId = _supabase.auth.currentUser?.id;
      if (userId != null) {
        try {
          for (final c in await _contacts.customFriends(userId)) {
            contactMap.putIfAbsent(
                c.id,
                () => {
                      'id': c.id,
                      'name': c.name,
                      'username': null,
                      'avatar_url': null,
                      'is_custom': true,
                      'linked_user_id': c.linkedUserId,
                      'isGroup': false,
                    });
          }
        } catch (err) {
          LoggerService.warning('Direct custom_friends query fallback: $err');
        }
      }

      // 3. Add groups from groupProvider
      final List<Map<String, dynamic>> groups = groupProvider.groups.map((g) {
        return {
          'id': g['id'],
          'name': g['name'],
          'isGroup': true,
        };
      }).toList();

      final allFriends = contactMap.values.toList();

      if (!mounted) return;
      setState(() {
        _availableContacts = [...allFriends, ...groups];
        _isLoading = false;
      });

      LoggerService.debug(
          'Loaded ${_availableContacts.length} contacts (${allFriends.length} friends, ${groups.length} groups)');
    } catch (e) {
      LoggerService.error('Error loading contacts', e);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Could not load contacts: ${friendlyError(e)}')),
        );
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounceTimer?.cancel();
    _expenseCurrency.dispose();

    _searchController.removeListener(_updateSearchQuery);
    _totalAmountController.removeListener(_updateSplitAmounts);
    _descriptionController.removeListener(_scheduleAutoSave);
    _totalAmountController.removeListener(_scheduleAutoSave);
    _totalAmountFocusNode.removeListener(_onTotalAmountFocusChanged);
    _tabController.removeListener(_handleTabChange);

    _searchController.dispose();
    _descriptionController.dispose();
    _totalAmountController.dispose();
    _totalAmountFocusNode.dispose();
    _tabController.dispose();

    // Dispose individual controllers
    for (var controller in _individualAmountControllers.values) {
      controller.dispose();
    }
    for (var controller in _individualPercentControllers.values) {
      controller.dispose();
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<CurrencyProvider>.value(
      value: _expenseCurrency,
      child: _buildScreen(context),
    );
  }

  Widget _buildScreen(BuildContext context) {
    return PopScope(
      canPop: !_hasMeaningfulContent,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_isSaving) return; // never interrupt an in-flight save
        final shouldDiscard = await _showDiscardDialog();
        if (shouldDiscard == true) {
          _isDiscardedOrSaved = true;
          _debounceTimer?.cancel();
          await ExpenseDraftService.clearDraft();
          if (!context.mounted) return;
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
              widget.editingExpense != null ? 'Edit Expense' : 'Add Expense',
              style: Theme.of(context).textTheme.headlineMedium),
          actions: [
            IconButton(
              icon: const Icon(Icons.picture_as_pdf_outlined),
              tooltip: 'Download Split PDF',
              onPressed: _downloadSplitPdf,
            ),
            IconButton(
              icon: const Icon(Icons.document_scanner_outlined),
              tooltip: 'Scan receipt',
              onPressed: _scanReceipt,
            ),
          ],
        ),
        body: Column(
          children: [
            if (_isSaving) const LinearProgressIndicator(minHeight: 2.5),
            Expanded(
              child: _isLoading
                  ? LoadingSpinner(
                      initialMessage: _loadingMessage,
                      wakeUpMessage: 'Please wait as the backend wakes up...',
                    )
                  : _buildMainContent(),
            ),
          ],
        ),
        bottomNavigationBar: _buildBottomButton(),
      ),
    );
  }

  Widget _buildCurrencyPicker() {
    return PopupMenuButton<String>(
      tooltip: 'Currency',
      initialValue: _currencyCode,
      onSelected: (code) {
        setState(() => _currencyCode = code);
        _expenseCurrency.setCurrency(code);
        _scheduleAutoSave();
      },
      itemBuilder: (_) => [
        for (final e in CurrencyProvider.availableCurrencies.entries)
          PopupMenuItem<String>(
            value: e.key,
            child: Text('${e.value}  ${e.key}'),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _currencySymbol,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _buildStickySummaryBar(BuildContext context) {
    final totalAmount =
        AmountCalculator.evaluate(_totalAmountController.text) ?? 0.0;

    String statusText;
    bool isBalanced = true;
    if (_splitType == SplitType.equal) {
      statusText = 'Equal split';
    } else if (_splitType == SplitType.manual) {
      // Same arithmetic (cents, blank = 0) the save step enforces.
      final keys = [
        'you',
        for (final c in _selectedContactsData)
          if (c['isGroup'] != true) c['id'].toString(),
      ];
      final assignedCents = SplitCalculator.enteredManualCents(keys,
          _individualAmountControllers.map((k, v) => MapEntry(k, v.text)));
      final remainingCents =
          (Money.parseCents(_totalAmountController.text) ?? 0) - assignedCents;
      final remaining = Money.fromCents(remainingCents);
      isBalanced = remainingCents == 0;
      if (isBalanced) {
        statusText = 'Balanced ✓';
      } else if (remaining > 0) {
        statusText = 'Left: ${_fmt(remaining)}';
      } else {
        statusText = 'Over: ${_fmt(-remaining)}';
      }
    } else {
      final keys = [
        'you',
        for (final c in _selectedContactsData)
          if (c['isGroup'] != true) c['id'].toString(),
      ];
      final totalPct = SplitCalculator.enteredPercent(keys,
          _individualPercentControllers.map((k, v) => MapEntry(k, v.text)));
      final remainingPct = 100.0 - totalPct;
      isBalanced = remainingPct.abs() <= SplitCalculator.percentTolerance;
      statusText = isBalanced
          ? '100% ✓'
          : '${remainingPct > 0 ? 'Left' : 'Over'}: ${remainingPct.abs().toStringAsFixed(2)}%';
    }

    return ExpenseSummaryBar(
      formattedTotal: _fmt(totalAmount),
      payerSummary: _payerSummaryText,
      isDefaultPayer: !_isMultiplePayers && _payerId == 'you',
      onTapPayer: _showPayerSelectionDialog,
      statusText: statusText,
      isBalanced: isBalanced,
    );
  }

  Widget _buildMainContent() {
    return GestureDetector(
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      behavior: HitTestBehavior.translucent,
      child: Form(
        key: _formKey,
        child: Column(
          children: [
            _buildStickySummaryBar(context),
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_activeGroupName != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: InputChip(
                          avatar: const Icon(Icons.group, size: 18),
                          label: Text('Group: $_activeGroupName'),
                          onDeleted: () {
                            setState(() {
                              _activeGroupId = null;
                              _activeGroupName = null;
                            });
                            _scheduleAutoSave();
                          },
                        ),
                      ),
                    ContactSelectorSection(
                      searchController: _searchController,
                      searchQuery: _searchQuery,
                      availableContacts: _availableContacts,
                      selectedContacts: _selectedContactsData,
                      onContactSelected: (contact) async {
                        if (contact['isGroup'] == true) {
                          final gid = contact['id'] as int?;
                          final gname = contact['name']?.toString() ?? 'Group';
                          if (gid != null) {
                            await _selectGroupMembers(gid, gname);
                          }
                        } else {
                          _addSelectedContact(contact);
                        }
                        _scheduleAutoSave();
                      },
                      onContactRemoved: (contact) {
                        _removeSelectedContact(contact);
                        _scheduleAutoSave();
                      },
                      onFriendAdded: (newFriend) {
                        setState(() {
                          _availableContacts.add(newFriend);
                          _addSelectedContact(newFriend);
                        });
                        _scheduleAutoSave();
                      },
                    ),
                    _buildBasicExpenseDetails(),
                    SplitOptionsWidget(
                      tabController: _tabController,
                      splitType: _splitType,
                      selectedContacts: _selectedContactsData,
                      totalAmountController: _totalAmountController,
                      individualAmountControllers: _individualAmountControllers,
                      individualPercentControllers:
                          _individualPercentControllers,
                      payerId: _payerId,
                      isMultiplePayers: _isMultiplePayers,
                      payerAmounts: _payerAmounts,
                      onSplitTypeChanged: (type) {
                        setState(() {
                          _splitType = type;
                          _updateSplitAmounts();
                        });
                      },
                      onAmountsChanged: () {
                        _updateSplitAmounts();
                      },
                    ),
                    ReceiptScannerSection(
                      billEntries: _billEntries,
                      onBatchAssign: _billEntries.isNotEmpty
                          ? _showBatchAssignmentOptions
                          : null,
                      onEditItem: _assignItemToContacts,
                      onAddEntry: _addBillEntry,
                      onDeleteItem: _deleteBillEntry,
                      onAssignAllToItem: (index) {
                        if (index < 0 || index >= _billEntries.length) return;
                        final allNames = [
                          'You',
                          ..._selectedContactsData
                              .map((c) => c['name'].toString()),
                        ];
                        setState(() {
                          final item = _billEntries[index];
                          _billEntries[index] = BillEntry(
                            description: item.description,
                            amount: item.amount,
                            assignedTo: allNames,
                            type: item.type,
                          );
                          _updateAmountsBasedOnItemAssignments();
                        });
                        _scheduleAutoSave();
                      },
                      receiptImageFile: _receiptImageFile,
                      receiptImageUrl: widget.editingExpense?.receiptImageUrl,
                      showNoItemsWarning: _noItemsExtractedFromScan,
                      onScanReceipt: _scanReceipt,
                      onRemoveReceipt: () {
                        setState(() {
                          _receiptImageFile = null;
                          _currentReceiptId = null;
                          _noItemsExtractedFromScan = false;
                        });
                        _scheduleAutoSave();
                      },
                    ),
                    const SizedBox(height: 80), // Space for button
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBasicExpenseDetails() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Expense Details',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 16),

        // Description
        TextFormField(
          controller: _descriptionController,
          decoration: const InputDecoration(
            labelText: 'Description',
            prefixIcon: Icon(Icons.description),
          ),
          validator: (value) {
            if (value == null || value.isEmpty) {
              return 'Please enter a description';
            }
            return null;
          },
        ),
        const SizedBox(height: 16),

        // Date
        InkWell(
          onTap: () => _selectDate(context),
          child: InputDecorator(
            decoration: const InputDecoration(
              labelText: 'Date',
              prefixIcon: Icon(Icons.calendar_today),
            ),
            child: Text(
              DateFormat('MMM dd, yyyy').format(_selectedDate),
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Category
        DropdownButtonFormField<String>(
          initialValue: _selectedCategory,
          decoration: const InputDecoration(
            labelText: 'Category',
            prefixIcon: Icon(Icons.category),
          ),
          items: _categories.map((String category) {
            return DropdownMenuItem<String>(
              value: category,
              child: Text(category),
            );
          }).toList(),
          onChanged: (value) {
            setState(() {
              _selectedCategory = value;
            });
          },
          validator: (value) {
            if (value == null || value.isEmpty) {
              return 'Please select a category';
            }
            return null;
          },
        ),
        const SizedBox(height: 16),

        // Total Amount
        TextFieldTapRegion(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _totalAmountController,
                focusNode: _totalAmountFocusNode,
                decoration: InputDecoration(
                  labelText: 'Total Amount',
                  prefixIcon: _buildCurrencyPicker(),
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  AmountCalculator.inputFormatter,
                ],
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please enter the total amount';
                  }
                  final cents = Money.parseCents(value);
                  if (cents == null) {
                    return 'Please enter a valid amount';
                  }
                  if (cents <= 0) {
                    return 'Amount must be greater than zero';
                  }
                  return null;
                },
                onChanged: (_) => _updateSplitAmounts(),
                onFieldSubmitted: (_) {
                  if (AmountCalculator.resolveController(
                      _totalAmountController)) {
                    _updateSplitAmounts();
                  }
                },
              ),
              if (_totalAmountFocusNode.hasFocus)
                AmountCalculatorBar(
                  controller: _totalAmountController,
                  focusNode: _totalAmountFocusNode,
                  currencySymbol: _currencySymbol,
                  onChanged: _updateSplitAmounts,
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Paid by selector (prominent card so it's never missed)
        Card(
          margin: EdgeInsets.zero,
          color: Theme.of(context)
              .colorScheme
              .primaryContainer
              .withValues(alpha: 0.35),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              child: Icon(
                _isMultiplePayers
                    ? Icons.group
                    : (_payerId == 'you' ? Icons.person : Icons.face),
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
            title: Text(
              'Paid by: $_payerSummaryText',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: const Text('Tap to change who paid'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _showPayerSelectionDialog,
          ),
        ),

        const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildBottomButton() {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: ElevatedButton(
          onPressed: _isSaving ? null : _saveExpense,
          style: ElevatedButton.styleFrom(
            padding: const EdgeInsets.all(16),
            backgroundColor: Theme.of(context).colorScheme.primary,
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
          ),
          child: _isSaving
              ? const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 12),
                    Text('SAVING...', style: TextStyle(fontSize: 16)),
                  ],
                )
              : const Text('Save expense', style: TextStyle(fontSize: 16)),
        ),
      ),
    );
  }

  Future<void> _selectDate(BuildContext context) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );

    if (picked != null && picked != _selectedDate) {
      setState(() {
        _selectedDate = picked;
      });
    }
  }

  Future<void> _scanReceipt() async {
    try {
      // Show image source options
      showDialog(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Select Image Source'),
          children: [
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context);
                _getImageAndProcess(ImageSource.camera);
              },
              child: const ListTile(
                leading: Icon(Icons.camera_alt),
                title: Text('Camera'),
              ),
            ),
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context);
                _getImageAndProcess(ImageSource.gallery);
              },
              child: const ListTile(
                leading: Icon(Icons.photo_library),
                title: Text('Gallery'),
              ),
            ),
          ],
        ),
      );
    } catch (e) {
      LoggerService.error('Error showing image source dialog', e);
    }
  }

  Future<File> _compressImage(File file) async {
    // 1. Try native platform compression first (5-10x faster, background thread)
    try {
      final tempDir = await getTemporaryDirectory();
      final targetPath =
          '${tempDir.path}/compressed_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final result = await FlutterImageCompress.compressAndGetFile(
        file.absolute.path,
        targetPath,
        minWidth: 1024,
        minHeight: 1024,
        quality: 80,
      );
      if (result != null) {
        return File(result.path);
      }
    } catch (e) {
      LoggerService.warning(
          'Native image compression unavailable, falling back: $e');
    }

    // 2. Pure Dart fallback if native compression is not supported
    try {
      final bytes = await file.readAsBytes();
      final image = img.decodeImage(bytes);
      if (image == null) {
        LoggerService.warning(
            'Could not decode image for compression, using original file.');
        return file;
      }
      final resized = img.copyResize(image, width: 1024);
      final compressedBytes = img.encodeJpg(resized, quality: 80);
      final tempDir = file.parent.path;
      final tempPath =
          '$tempDir/compressed_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final compressedFile = File(tempPath)..writeAsBytesSync(compressedBytes);
      return compressedFile;
    } catch (e) {
      LoggerService.warning(
          'Image compression failed, using original file: $e');
      return file;
    }
  }

  Future<void> _getImageAndProcess(ImageSource source) async {
    try {
      final ImagePicker picker = ImagePicker();
      final XFile? pickedFile = await picker.pickImage(source: source);

      if (pickedFile == null) return;

      setState(() {
        _isLoading = true;
        _loadingMessage = 'Scanning receipt & extracting items...';
      });

      final file = File(pickedFile.path);
      final fileToProcess = await _compressImage(file);
      _receiptImageFile = fileToProcess;

      LoggerService.info('Extracting bill information: ${fileToProcess.path}');
      final billResult = await _billService.extractBillInfo(fileToProcess);
      LoggerService.debug('Bill OCR result: $billResult');

      if (billResult.containsKey('error') && billResult['error'] != null) {
        throw Exception(billResult['error'].toString());
      }

      final List<BillEntry> newEntries = [];

      // Extract merchant name if available
      final merchant = billResult['merchant_name'] ?? billResult['merchant'];
      if (merchant != null && merchant.toString().trim().isNotEmpty) {
        _descriptionController.text = merchant.toString().trim();
        _guessCategory();
      }

      // Extract date if available
      final dateStr = billResult['date']?.toString();
      if (dateStr != null && dateStr.trim().isNotEmpty) {
        final parsedDate = DateTime.tryParse(dateStr.trim());
        if (parsedDate != null) {
          _selectedDate = parsedDate;
        }
      }

      // Extract total amount if available
      final total = billResult['total_amount'] ?? billResult['total'];
      if (total != null) {
        _totalAmountController.text = total.toString();
      }

      // Extract line items
      final rawItems = billResult['items'] ?? billResult['line_items'];
      if (rawItems is List) {
        for (final item in rawItems) {
          if (item is Map) {
            final desc = item['description'] ?? item['name'] ?? item['item'];
            final rawPrice = item['amount'] ?? item['price'] ?? item['total'];
            final price = double.tryParse(rawPrice?.toString() ?? '') ?? 0.0;

            if (desc != null && desc.toString().trim().isNotEmpty) {
              newEntries.add(
                BillEntry(
                  description: desc.toString().trim(),
                  amount: price,
                  assignedTo: [],
                  type: _parseBillEntryType(item['type']?.toString()),
                ),
              );
            }
          }
        }
      }

      if (mounted) {
        bool appendItems = false;
        if (_billEntries.isNotEmpty && newEntries.isNotEmpty) {
          setState(() => _isLoading = false);
          final choice = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Existing Bill Items'),
              content: Text(
                  'You already have ${_billEntries.length} items. Add the ${newEntries.length} scanned items to them, or replace?'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Replace'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Append'),
                ),
              ],
            ),
          );
          if (!mounted) return;
          appendItems = choice ?? true;
        }

        setState(() {
          if (newEntries.isNotEmpty) {
            if (!appendItems) {
              _billEntries.clear();
            }
            _billEntries.addAll(newEntries);
            if (appendItems) {
              _recalculateTotalFromBillEntries();
            }
            _noItemsExtractedFromScan = false;
          } else {
            _noItemsExtractedFromScan = true;
          }
          _isLoading = false;
        });

        if (newEntries.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text(
                'No items extracted. Try again with a clearer photo or better lighting.',
              ),
              backgroundColor: Colors.orange.shade800,
              duration: const Duration(seconds: 5),
              action: SnackBarAction(
                label: 'Try Again',
                textColor: Colors.white,
                onPressed: _scanReceipt,
              ),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Extracted ${newEntries.length} items from receipt!',
                style: const TextStyle(color: AppSemanticColors.onPositiveFill),
              ),
              backgroundColor: AppSemanticColors.positiveFill,
            ),
          );
        }
      }
    } catch (e) {
      LoggerService.error('Error processing receipt image', e);
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Error reading receipt: ${e.toString().replaceAll("Exception: ", "")}'),
            backgroundColor: AppSemanticColors.negativeFill,
            duration: const Duration(seconds: 6),
          ),
        );
      }
    }
  }

  BillEntryType _parseBillEntryType(String? type) {
    if (type == 'tax') return BillEntryType.tax;
    if (type == 'discount') return BillEntryType.discount;
    return BillEntryType.item;
  }

  void _guessCategory() {
    final String description = _descriptionController.text.toLowerCase();

    if (description.contains('restaurant') ||
        description.contains('café') ||
        description.contains('cafe') ||
        description.contains('bar') ||
        description.contains('grill')) {
      _selectedCategory = 'Food & Drinks';
    } else if (description.contains('taxi') ||
        description.contains('uber') ||
        description.contains('lyft') ||
        description.contains('transport')) {
      _selectedCategory = 'Transportation';
    } else if (description.contains('cinema') ||
        description.contains('movie') ||
        description.contains('theatre') ||
        description.contains('theater')) {
      _selectedCategory = 'Entertainment';
    } else if (description.contains('market') ||
        description.contains('shop') ||
        description.contains('store')) {
      _selectedCategory = 'Shopping';
    } else {
      _selectedCategory = 'Other';
    }
  }

  void _showBatchAssignmentOptions() {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Assign All Items To',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),

            // Assign to everyone
            ListTile(
              leading: const Icon(Icons.people),
              title: const Text('Everyone'),
              onTap: () {
                final allNames = _selectedContactsData
                    .map((c) => c['name'] as String)
                    .toList();
                allNames.add('You'); // Add current user

                for (int i = 0; i < _billEntries.length; i++) {
                  setState(() {
                    _billEntries[i] = BillEntry(
                      description: _billEntries[i].description,
                      amount: _billEntries[i].amount,
                      assignedTo: List.from(allNames),
                      type: _billEntries[i].type,
                    );
                  });
                }
                _updateAmountsBasedOnItemAssignments();
                Navigator.pop(context);
              },
            ),

            // Assign to specific contacts (show list)
            ..._selectedContactsData.map((contact) => ListTile(
                  leading: CircleAvatar(
                    child: Icon(contact['isGroup'] == true
                        ? Icons.group
                        : Icons.person),
                  ),
                  title: Text(contact['name']),
                  onTap: () {
                    for (int i = 0; i < _billEntries.length; i++) {
                      setState(() {
                        _billEntries[i] = BillEntry(
                          description: _billEntries[i].description,
                          amount: _billEntries[i].amount,
                          assignedTo: [contact['name']],
                          type: _billEntries[i].type,
                        );
                      });
                    }
                    _updateAmountsBasedOnItemAssignments();
                    Navigator.pop(context);
                  },
                )),

            // Assign to yourself
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person)),
              title: const Text('You only'),
              onTap: () {
                for (int i = 0; i < _billEntries.length; i++) {
                  setState(() {
                    _billEntries[i] = BillEntry(
                      description: _billEntries[i].description,
                      amount: _billEntries[i].amount,
                      assignedTo: ['You'],
                      type: _billEntries[i].type,
                    );
                  });
                }
                _updateAmountsBasedOnItemAssignments();
                Navigator.pop(context);
              },
            ),

            // Clear all assignments
            ListTile(
              leading: const Icon(Icons.clear_all),
              title: const Text('Clear all assignments'),
              onTap: () {
                for (int i = 0; i < _billEntries.length; i++) {
                  setState(() {
                    _billEntries[i] = BillEntry(
                      description: _billEntries[i].description,
                      amount: _billEntries[i].amount,
                      assignedTo: [],
                      type: _billEntries[i].type,
                    );
                  });
                }
                _updateAmountsBasedOnItemAssignments();
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _updateAmountsBasedOnItemAssignments() {
    // Skip if no items or contacts
    if (_billEntries.isEmpty || _selectedContactsData.isEmpty) return;

    // Switch to manual split without triggering repeated tab animations if already manual
    if (_splitType != SplitType.manual) {
      _splitType = SplitType.manual;
      if (_tabController.index != SplitType.manual.index) {
        _tabController.index = SplitType.manual.index;
      }
    }

    // Calculate amounts per person based on item assignments
    Map<String, double> personAmounts = {};

    // Initialize all people with zero amounts
    for (final contact in _selectedContactsData) {
      personAmounts[contact['name']] = 0;
    }
    personAmounts['You'] = 0; // Current user

    // Calculate each person's share based on assigned items
    for (final item in _billEntries) {
      if (item.assignedTo.isEmpty) continue;

      // Split item amount equally among assignees
      final perPersonAmount = item.amount / item.assignedTo.length;

      // Subtract for discounts, add for taxes/items
      for (final assignee in item.assignedTo) {
        if (item.type == BillEntryType.discount) {
          personAmounts[assignee] =
              (personAmounts[assignee] ?? 0) - perPersonAmount;
        } else {
          personAmounts[assignee] =
              (personAmounts[assignee] ?? 0) + perPersonAmount;
        }
      }
    }

    // Convert to integer cents and distribute any rounding remainder so
    // assigned items always sum cleanly to the bill total (0.00 remaining).
    final keys = <String>[
      'you',
      for (final c in _selectedContactsData) c['id'].toString(),
    ];
    int toCents(double? v) => (v == null || v <= 0) ? 0 : (v * 100).round();
    final Map<String, int> centsByKey = {
      'you': toCents(personAmounts['You']),
      for (final c in _selectedContactsData)
        c['id'].toString(): toCents(personAmounts[c['name']]),
    };

    final allAssigned = _billEntries.every((e) => e.assignedTo.isNotEmpty);
    if (allAssigned) {
      double rawTotal = 0.0;
      for (final entry in _billEntries) {
        if (entry.type == BillEntryType.discount) {
          rawTotal -= entry.amount;
        } else {
          rawTotal += entry.amount;
        }
      }
      final targetCents = rawTotal > 0 ? (rawTotal * 100).round() : 0;
      final currentSum = centsByKey.values.fold<int>(0, (s, v) => s + v);
      int diff = targetCents - currentSum;
      final adjustable = keys.where((k) => (centsByKey[k] ?? 0) > 0).toList();
      final targets = adjustable.isNotEmpty ? adjustable : keys;
      int idx = 0;
      while (diff != 0 && targets.isNotEmpty) {
        final k = targets[idx % targets.length];
        if (diff > 0) {
          centsByKey[k] = (centsByKey[k] ?? 0) + 1;
          diff--;
        } else if ((centsByKey[k] ?? 0) > 0) {
          centsByKey[k] = (centsByKey[k] ?? 0) - 1;
          diff++;
        } else {
          break;
        }
        idx++;
      }
    }

    for (final k in keys) {
      _individualAmountControllers[k]?.text =
          ((centsByKey[k] ?? 0) / 100.0).toStringAsFixed(2);
    }

    setState(() {});
  }

  void _recalculateTotalFromBillEntries() {
    if (_billEntries.isEmpty) return;

    double calculatedTotal = 0.0;
    for (final entry in _billEntries) {
      if (entry.type == BillEntryType.discount) {
        calculatedTotal -= entry.amount;
      } else {
        calculatedTotal += entry.amount;
      }
    }

    if (calculatedTotal > 0) {
      _totalAmountController.text = calculatedTotal.toStringAsFixed(2);
      _updateSplitAmounts();
    }
  }

  /// Adds a row from the inline add line, shared with everyone by default.
  /// Items go before taxes and discounts so those stay at the bottom.
  void _addBillEntry(String description, double amount, BillEntryType type) {
    final allNames = [
      'You',
      ..._selectedContactsData.map((c) => c['name'].toString()),
    ];
    setState(() {
      _noItemsExtractedFromScan = false;
      final entry = BillEntry(
        description: description,
        amount: amount,
        assignedTo: allNames,
        type: type,
      );
      if (type == BillEntryType.item) {
        final firstCharge =
            _billEntries.indexWhere((e) => e.type != BillEntryType.item);
        if (firstCharge == -1) {
          _billEntries.add(entry);
        } else {
          _billEntries.insert(firstCharge, entry);
        }
      } else {
        _billEntries.add(entry);
      }
      _recalculateTotalFromBillEntries();
      _updateAmountsBasedOnItemAssignments();
    });
    _scheduleAutoSave();
  }

  void _deleteBillEntry(int index) {
    if (index >= 0 && index < _billEntries.length) {
      final removed = _billEntries[index];
      setState(() {
        _billEntries.removeAt(index);
        _recalculateTotalFromBillEntries();
        _updateAmountsBasedOnItemAssignments();
      });

      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text('Removed "${removed.description}"'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              if (!mounted) return;
              setState(() {
                final targetIdx = index.clamp(0, _billEntries.length);
                _billEntries.insert(targetIdx, removed);
                _recalculateTotalFromBillEntries();
                _updateAmountsBasedOnItemAssignments();
              });
            },
          ),
        ),
      );
    }
  }

  void _assignItemToContacts(BillEntry item, int index) {
    FocusManager.instance.primaryFocus?.unfocus();

    // Get all available names
    final allNames =
        _selectedContactsData.map((c) => c['name'] as String).toList();
    allNames.add('You'); // Add current user

    showDialog(
      context: context,
      builder: (context) => AssignItemDialog(
        itemDescription: item.description,
        allNames: allNames,
        initialSelectedNames: List<String>.from(item.assignedTo),
        onSave: (selectedNames) {
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() {
            _billEntries[index] = BillEntry(
              description: item.description,
              amount: item.amount,
              assignedTo: selectedNames,
              type: item.type,
            );
            _updateAmountsBasedOnItemAssignments();
          });
        },
      ),
    );
  }

  String _getSplitTypeString(SplitType splitType) {
    switch (splitType) {
      case SplitType.equal:
        return 'equal';
      case SplitType.manual:
        return 'exact';
      case SplitType.percentage:
        return 'percentage';
    }
  }

  Future<void> _downloadSplitPdf() async {
    try {
      final totalAmount =
          AmountCalculator.evaluate(_totalAmountController.text) ?? 0.0;
      if (totalAmount <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content:
                  Text('Please enter an amount before downloading the PDF')),
        );
        return;
      }

      final currencySymbol = _currencySymbol;

      final currentUserName = _getCurrentUserName();
      final isUserPayer = _payerId == 'you';
      String effectivePayerName;
      if (_isMultiplePayers) {
        final payers = <String>[];
        if ((_payerAmounts['you'] ?? 0.0) > 0.01) {
          payers.add(currentUserName);
        }
        for (final contact in _selectedContactsData) {
          final id = contact['id'].toString();
          if ((_payerAmounts[id] ?? 0.0) > 0.01) {
            payers.add(contact['name'] as String);
          }
        }
        if (payers.isEmpty) {
          effectivePayerName = currentUserName;
        } else if (payers.length == 1) {
          effectivePayerName = payers.first;
        } else if (payers.length == 2) {
          effectivePayerName = '${payers[0]} & ${payers[1]}';
        } else {
          effectivePayerName = '${payers.length} people';
        }
      } else {
        effectivePayerName = isUserPayer ? currentUserName : _payerName;
      }

      final List<Map<String, dynamic>> participantShares = [];

      // Add user
      final yourShare = AmountCalculator.evaluate(
              _individualAmountControllers['you']?.text) ??
          (_selectedContactsData.isEmpty
              ? totalAmount
              : totalAmount / (_selectedContactsData.length + 1));
      final yourPaid = _isMultiplePayers
          ? (_payerAmounts['you'] ?? 0.0)
          : (isUserPayer ? totalAmount : 0.0);

      participantShares.add({
        'name': currentUserName,
        'share': yourShare,
        'paid': yourPaid,
      });

      // Add friends
      for (final contact in _selectedContactsData) {
        final id = contact['id'].toString();
        final name = contact['name'] as String;
        final isThisFriendPayer = _payerId == id;
        final share = AmountCalculator.evaluate(
                _individualAmountControllers[id]?.text) ??
            (totalAmount / (_selectedContactsData.length + 1));
        final paid = _isMultiplePayers
            ? (_payerAmounts[id] ?? 0.0)
            : (isThisFriendPayer ? totalAmount : 0.0);
        participantShares.add({
          'name': name,
          'share': share,
          'paid': paid,
        });
      }

      final merchantName = _descriptionController.text.trim().isNotEmpty
          ? _descriptionController.text.trim()
          : 'Expense';

      Uint8List? receiptImageBytes;
      if (_receiptImageFile != null && await _receiptImageFile!.exists()) {
        try {
          receiptImageBytes = await _receiptImageFile!.readAsBytes();
        } catch (_) {}
      }

      final effectiveBillEntries = _billEntries.map((entry) {
        final updatedAssigned = entry.assignedTo.map((n) {
          if (n.toLowerCase() == 'you') return currentUserName;
          return n;
        }).toList();
        return BillEntry(
          description: entry.description,
          amount: entry.amount,
          type: entry.type,
          assignedTo: updatedAssigned,
        );
      }).toList();

      await PdfService.downloadOrPrintPdf(
        title: _descriptionController.text.trim().isNotEmpty
            ? _descriptionController.text.trim()
            : 'Expense Split',
        merchantName: merchantName,
        date: _selectedDate,
        totalAmount: totalAmount,
        currencySymbol: currencySymbol,
        splitType: _getSplitTypeString(_splitType),
        billEntries: effectiveBillEntries,
        participantShares: participantShares,
        receiptImageBytes: receiptImageBytes,
        payerName: effectivePayerName,
      );
    } catch (e) {
      LoggerService.error('Error generating split PDF', e);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error generating PDF: ${friendlyError(e)}'),
            backgroundColor: AppSemanticColors.negativeFill,
          ),
        );
      }
    }
  }

  /// The people on this expense as the split sees them: `key` is the
  /// controller key (`'you'` or the contact id); the ids are what get stored.
  List<_SplitParticipant> _localParticipants(String currentUserId) {
    final out = <_SplitParticipant>[
      _SplitParticipant(key: 'you', name: 'You', userId: currentUserId),
    ];
    for (final c in _selectedContactsData) {
      if (c['isGroup'] == true) continue;
      final id = c['id'].toString();
      // Contacts pre-filled from a route argument carry only id + name; look
      // the rest up so a name-only friend is never stored as a user id.
      final known = _availableContacts.firstWhere(
        (a) => a['isGroup'] != true && a['id'].toString() == id,
        orElse: () => c,
      );
      final isCustom = c['is_custom'] == true || known['is_custom'] == true;
      final linked =
          (c['linked_user_id'] ?? known['linked_user_id'])?.toString();
      final hasLinked = linked != null && linked.isNotEmpty;
      out.add(_SplitParticipant(
        key: id,
        name: (c['name'] ?? known['name'] ?? 'Friend').toString(),
        userId: !isCustom ? id : (hasLinked ? linked : null),
        customFriendId: (isCustom && !hasLinked) ? id : null,
      ));
    }
    return out;
  }

  SplitResult _computeSplit(List<String> keys) {
    return SplitCalculator.compute(
      totalCents: Money.parseCents(_totalAmountController.text) ?? 0,
      keys: keys,
      splitType: _splitType,
      manualInputs:
          _individualAmountControllers.map((k, v) => MapEntry(k, v.text)),
      percentInputs:
          _individualPercentControllers.map((k, v) => MapEntry(k, v.text)),
      payerKey: _payerId,
      multiPayerAmounts: _isMultiplePayers ? _payerAmounts : null,
    );
  }

  static List<Map<String, dynamic>> _participantRows(
      List<_SplitParticipant> parts, SplitResult split) {
    return [
      for (final p in parts)
        {
          if (p.userId != null)
            'user_id': p.userId
          else
            'custom_friend_id': p.customFriendId,
          'share_amount': split.share(p.key),
          'paid_amount': split.paid(p.key),
          'settled': false,
        },
    ];
  }

  void _showSaveError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: AppSemanticColors.negativeFill,
    ));
  }

  Future<void> _saveExpense() async {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      _showSaveError('You are signed out. Sign in again to save.');
      return;
    }
    if (_selectedContactsData.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Please select at least one friend or group')));
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    // A group chip (e.g. restored from an older draft) is expanded into its
    // members so every person gets an explicit share.
    final groupChips =
        _selectedContactsData.where((c) => c['isGroup'] == true).toList();
    for (final g in groupChips) {
      _selectedContactsData.remove(g);
      final gid = g['id'];
      if (gid is int) await _selectGroupMembers(gid, g['name'].toString());
    }
    if (!mounted) return;

    final parts = _localParticipants(user.id);
    final SplitResult split;
    try {
      split = _computeSplit(parts.map((p) => p.key).toList());
    } on SplitValidationException catch (e) {
      _showSaveError(e.message);
      return;
    }

    final isEdit = widget.editingExpense != null;
    final description = _descriptionController.text.trim();
    final totalAmount = Money.fromCents(split.totalCents);
    final currencyCode = _currencyCode;
    final expensePayload = <String, dynamic>{
      'description': description,
      'total_amount': totalAmount,
      'currency': currencyCode,
      'date': _selectedDate.toIso8601String(),
      'group_id': _activeGroupId,
      'category_id': _getCategoryId(_selectedCategory),
      'split_type': _getSplitTypeString(_splitType),
    };

    setState(() => _isSaving = true);
    final expenseProvider =
        Provider.of<ExpenseProvider>(context, listen: false);
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);

    try {
      await _ensureUserProfileExists(user.id);

      // Name-only friends that already have (or can get) a shadow profile are
      // stored by user id, matching how their earlier expenses were stored.
      final resolved = <_SplitParticipant>[];
      for (final p in parts) {
        if (p.customFriendId != null &&
            await CustomFriendIdentity.ensureShadowProfile(
                p.customFriendId!, p.name)) {
          resolved.add(p.asRegistered());
        } else {
          resolved.add(p);
        }
      }

      // Upload receipt image if one was attached/scanned and not yet uploaded
      if (_receiptImageFile != null && await _receiptImageFile!.exists()) {
        try {
          final uploaded =
              await _receiptService.uploadReceipt(_receiptImageFile!);
          if (uploaded != null) {
            _currentReceiptId = uploaded.id;
            expensePayload['receipt_image_url'] = uploaded.imageUrl;
          }
        } catch (e) {
          LoggerService.warning('Receipt upload skipped: $e');
        }
      }

      final expenseId = await ExpenseWriteService.save(
        expense: expensePayload,
        participants: _participantRows(resolved, split),
        expenseId: widget.editingExpense?.id,
        clientId: isEdit ? null : _clientId,
      );

      await _afterExpenseSaved(
        expenseId: expenseId,
        isEdit: isEdit,
        description: description,
        totalAmount: totalAmount,
        currencyCode: currencyCode,
        participants: resolved,
        split: split,
        currentUserId: user.id,
      );

      _isDiscardedOrSaved = true;
      _debounceTimer?.cancel();
      if (!isEdit) await ExpenseDraftService.clearDraft();

      // Keep the loader up until the previous screen's data is current.
      try {
        await Future.wait([
          expenseProvider.fetchExpenses(force: true),
          expenseProvider.fetchUserOverallBalances(force: true),
          friendProvider.fetchFriendsAndRequests(force: true),
        ]);
      } catch (_) {}

      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(isEdit ? 'Expense updated' : 'Expense saved')));
      Navigator.pop(context, true);
    } catch (e) {
      LoggerService.error('Error saving expense', e);
      if (ExpenseWriteService.isNetworkError(e)) {
        // Queue exactly what the user entered: same split, payers, currency,
        // and the same client id, so a create that actually reached the
        // server before the connection dropped is not inserted twice.
        await OfflineQueueService.instance.enqueue(
          isEdit ? 'update_expense' : 'create_expense',
          {
            if (isEdit) 'expense_id': widget.editingExpense!.id,
            if (!isEdit) 'client_id': _clientId,
            'expense': expensePayload,
            'participants': _participantRows(parts, split),
          },
        );
        _isDiscardedOrSaved = true;
        if (!isEdit) await ExpenseDraftService.clearDraft();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Saved offline — will sync when connection returns'),
        ));
        Navigator.pop(context, true);
        return;
      }
      if (!mounted) return;
      setState(() => _isSaving = false);
      final msg = e is PostgrestException ? e.message : e.toString();
      _showSaveError('Could not save expense: $msg');
    }
  }

  /// Follow-up work once the expense is safely stored. Each step is
  /// best-effort: a failure here must not make a saved expense look unsaved.
  Future<void> _afterExpenseSaved({
    required int expenseId,
    required bool isEdit,
    required String description,
    required double totalAmount,
    required String currencyCode,
    required List<_SplitParticipant> participants,
    required SplitResult split,
    required String currentUserId,
  }) async {
    if (_currentReceiptId != null) {
      try {
        await _receiptService.linkReceiptToExpense(
            _currentReceiptId!, expenseId);
      } catch (e) {
        LoggerService.warning('Receipt link failed: $e');
      }
    }

    try {
      final recipients = participants
          .where((p) => p.userId != null && p.userId != currentUserId)
          .toList();
      if (recipients.isNotEmpty) {
        final actorName =
            app_notif.NotificationService.currentUserDisplayName(_supabase);
        final shareByUser = {
          for (final p in recipients) p.userId!: split.share(p.key),
        };
        final desc = description.isNotEmpty ? description : 'Expense';
        await app_notif.NotificationService().notifyUsersBatch(
          recipientUserIds: shareByUser.keys,
          type: isEdit ? 'expense_edited' : 'expense_added',
          relatedEntityId: expenseId,
          relatedEntityType: 'expense',
          contentBuilder: (uid) {
            final total =
                CurrencyProvider.formatAmountIn(totalAmount, currencyCode);
            final share = CurrencyProvider.formatAmountIn(
                shareByUser[uid] ?? 0.0, currencyCode);
            return isEdit
                ? '$actorName updated "$desc" ($total) — your share: $share'
                : '$actorName added "$desc" ($total) — your share: $share';
          },
        );
      }
    } catch (e) {
      LoggerService.warning('Expense notifications failed: $e');
    }

    try {
      await ExpenseDraftService.saveBillEntriesForExpense(
          expenseId, _billEntries);
      await ActivityLogService.log(
        entityType: 'expense',
        entityId: expenseId,
        action: isEdit ? 'edit' : 'create',
        summary:
            '${isEdit ? 'Edited' : 'Added'} "$description" (${CurrencyProvider.formatAmountIn(totalAmount, currencyCode)})',
      );
    } catch (e) {
      LoggerService.warning('Post-save bookkeeping failed: $e');
    }
  }

  Future<void> _ensureUserProfileExists(String userId) =>
      _contacts.ensureProfileExists(userId);

  int? _getCategoryId(String? categoryName) =>
      ExpenseCategory.fromLabel(categoryName)?.id;
}

class _SplitParticipant {
  final String key;
  final String name;
  final String? userId;
  final String? customFriendId;

  const _SplitParticipant({
    required this.key,
    required this.name,
    this.userId,
    this.customFriendId,
  });

  /// The same person stored by their shadow-profile user id.
  _SplitParticipant asRegistered() =>
      _SplitParticipant(key: key, name: name, userId: customFriendId ?? userId);
}
