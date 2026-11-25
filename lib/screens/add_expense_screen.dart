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
import '../database/receipt.dart';
import '../providers/currency_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import '../providers/user_provider.dart';
import '../services/bill_service.dart';
import '../services/custom_friend_balance_service.dart';
import '../services/expense_draft_service.dart';
import '../services/activity_log_service.dart';
import '../services/logger_service.dart';
import '../database/notifications.dart' as app_notif;
import '../database/notifications.dart' as app_notif;
import '../services/offline_queue_service.dart';
import '../services/pdf_service.dart';
import '../theme/theme.dart';
import '../widgets/contact_selector_section.dart';
import '../widgets/loading_spinner.dart';
import '../widgets/receipt_scanner_section.dart';
import '../widgets/split_options_widget.dart';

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

  // Form fields
  final TextEditingController _descriptionController = TextEditingController();
  DateTime _selectedDate = DateTime.now();
  String? _selectedCategory;
  final TextEditingController _totalAmountController = TextEditingController();

  // Individual amount/percentage controllers (created dynamically)
  final Map<String, TextEditingController> _individualAmountControllers = {};
  final Map<String, TextEditingController> _individualPercentControllers = {};

  // Available categories
  final List<String> _categories = [
    'Food & Drinks',
    'Transportation',
    'Entertainment',
    'Shopping',
    'Utilities',
    'Rent',
    'Other'
  ];

  // Bill entries from receipt scan
  final List<BillEntry> _billEntries = [];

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
    final amt = double.tryParse(_totalAmountController.text) ?? 0;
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
      totalAmount: double.tryParse(_totalAmountController.text),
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

    for (final opt in payerOptions) {
      final id = opt['id'].toString();
      final val = tempPayerAmounts[id];
      amountControllers[id] = TextEditingController(
        text: (val != null && val > 0) ? val.toStringAsFixed(2) : '',
      );
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final theme = Theme.of(context);
          final colorScheme = theme.colorScheme;
          final currencyProvider =
              Provider.of<CurrencyProvider>(context, listen: false);
          final currencySymbol = currencyProvider.currencySymbol;
          final currentBill =
              double.tryParse(_totalAmountController.text) ?? 0.0;
          final currentPaid =
              tempPayerAmounts.values.fold(0.0, (sum, val) => sum + val);
          final diff = currentBill - currentPaid;
          final bool isBalanced = currentBill > 0 && diff.abs() < 0.01;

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
                                  'Total Bill: ${currencyProvider.format(currentBill)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  'Total Paid: ${currencyProvider.format(currentPaid)}',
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
                                                ? '${currencyProvider.format(diff)} remaining'
                                                : 'Exceeds by ${currencyProvider.format(-diff)}',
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

                      ...payerOptions.map((option) {
                        final optionId = option['id'].toString();
                        final name = optionId == 'you'
                            ? 'You'
                            : (option['name'] as String);
                        final controller = amountControllers[optionId] ??
                            TextEditingController();

                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4.0),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 16,
                                backgroundColor:
                                    colorScheme.surfaceContainerHighest,
                                child: Icon(
                                  optionId == 'you' ? Icons.person : Icons.face,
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
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  inputFormatters: [
                                    FilteringTextInputFormatter.allow(
                                        RegExp(r'^\d+\.?\d{0,2}')),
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
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 8),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide:
                                          BorderSide(color: theme.dividerColor),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide:
                                          BorderSide(color: theme.dividerColor),
                                    ),
                                  ),
                                  onChanged: (val) {
                                    setDialogState(() {
                                      final parsed =
                                          double.tryParse(val) ?? 0.0;
                                      tempPayerAmounts[optionId] = parsed;
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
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
                            'Total paid (${currencyProvider.format(currentPaid)}) must match bill amount (${currencyProvider.format(currentBill)})',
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
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_handleTabChange);

    _searchController.addListener(_updateSearchQuery);
    _totalAmountController.addListener(_updateSplitAmounts);
    _descriptionController.addListener(_scheduleAutoSave);
    _totalAmountController.addListener(_scheduleAutoSave);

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
      final totalAmount = double.tryParse(_totalAmountController.text) ?? 0;
      final totalParticipants =
          _selectedContactsData.length + 1; // You + friends
      final perPersonAmount =
          totalParticipants > 0 ? totalAmount / totalParticipants : 0;

      // Update YOUR share (paid full amount)
      if (_selectedContactsData.isNotEmpty) {
        _individualAmountControllers['you']?.text =
            perPersonAmount.toStringAsFixed(2);
      }

      // Update friends' shares
      for (final contact in _selectedContactsData) {
        final id = contact['id'].toString();
        _individualAmountControllers[id]?.text =
            perPersonAmount.toStringAsFixed(2);
      }
    }
    // For percentage splits, update amounts based on percentages
    else if (_splitType == SplitType.percentage) {
      final totalAmount = double.tryParse(_totalAmountController.text) ?? 0;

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
      final membersRes = await _supabase
          .from('group_members')
          .select('user_id, profiles:user_id(username, full_name, avatar_url)')
          .eq('group_id', groupId);

      if (!mounted) return;
      int added = 0;
      for (final m in membersRes) {
        final uid = m['user_id']?.toString();
        if (uid == null || uid.isEmpty || uid == currentUserId) continue;
        final profile = m['profiles'] as Map<String, dynamic>? ?? {};
        final fullName = (profile['full_name'] as String?)?.trim();
        final username = profile['username'] as String?;
        _addSelectedContact({
          'id': uid,
          'name': (fullName != null && fullName.isNotEmpty)
              ? fullName
              : (username ?? 'Member'),
          'username': username,
          'avatar_url': profile['avatar_url'],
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
    for (final p in widget.initialParticipants ?? const []) {
      _addSelectedContact({
        'id': p['id'],
        'name': p['name'],
        'is_custom': p['is_custom'] == true,
        'isGroup': false,
      });
      final id = p['id'].toString();
      final share = (p['share_amount'] as num?)?.toDouble() ?? 0.0;
      _individualAmountControllers[id]?.text = share.toStringAsFixed(2);
    }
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
          final customRes = await _supabase
              .from('custom_friends')
              .select('id, name, linked_user_id')
              .eq('user_id', userId);
          for (final c in customRes) {
            final id = c['id'].toString();
            contactMap.putIfAbsent(
                id,
                () => {
                      'id': id,
                      'name': c['name'] ?? 'Friend',
                      'username': null,
                      'avatar_url': null,
                      'is_custom': true,
                      'linked_user_id': c['linked_user_id']?.toString(),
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
          SnackBar(content: Text('Could not load contacts: $e')),
        );
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounceTimer?.cancel();

    _searchController.removeListener(_updateSearchQuery);
    _totalAmountController.removeListener(_updateSplitAmounts);
    _descriptionController.removeListener(_scheduleAutoSave);
    _totalAmountController.removeListener(_scheduleAutoSave);
    _tabController.removeListener(_handleTabChange);

    _searchController.dispose();
    _descriptionController.dispose();
    _totalAmountController.dispose();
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
          title: Text(widget.editingExpense != null ? 'Edit Expense' : 'Add Expense',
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

  Widget _buildMainContent() {
    return GestureDetector(
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      behavior: HitTestBehavior.translucent,
      child: Form(
        key: _formKey,
        child: Column(
          children: [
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
                      onAddCharge: _showAddCustomChargeDialog,
                      onDeleteItem: _deleteBillEntry,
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
        TextFormField(
          controller: _totalAmountController,
          decoration: InputDecoration(
            labelText: 'Total Amount',
            //prefixIcon: const Icon(Icons.attach_money),
            prefixText: Provider.of<CurrencyProvider>(context, listen: false)
                .currencySymbol,
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}')),
          ],
          validator: (value) {
            if (value == null || value.isEmpty) {
              return 'Please enter the total amount';
            }
            if (double.tryParse(value) == null) {
              return 'Please enter a valid amount';
            }
            return null;
          },
          onChanged: (_) => _updateSplitAmounts(),
        ),
        const SizedBox(height: 16),

        // Paid by selector
        Row(
          children: [
            const Icon(Icons.account_balance_wallet_outlined, size: 20),
            const SizedBox(width: 8),
            Text(
              'Paid by:',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(width: 8),
            ActionChip(
              avatar: Icon(
                _isMultiplePayers
                    ? Icons.group
                    : (_payerId == 'you' ? Icons.person : Icons.face),
                size: 16,
              ),
              label: Text(_payerSummaryText),
              onPressed: _showPayerSelectionDialog,
            ),
          ],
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
              : const Text('SAVE EXPENSE', style: TextStyle(fontSize: 16)),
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
        setState(() {
          _billEntries.clear();
          _billEntries.addAll(newEntries);
          _isLoading = false;
        });

        if (newEntries.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'No individual items could be identified from the bill.'),
              backgroundColor: Colors.orange,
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

    // Update controllers for each contact
    for (final contact in _selectedContactsData) {
      final id = contact['id'].toString();
      final name = contact['name'] as String;
      final amt = personAmounts[name] ?? 0;
      _individualAmountControllers[id]?.text =
          (amt < 0 ? 0.0 : amt).toStringAsFixed(2);
    }

    // Update "You" controller
    final yourAmt = personAmounts['You'] ?? 0;
    _individualAmountControllers['you']?.text =
        (yourAmt < 0 ? 0.0 : yourAmt).toStringAsFixed(2);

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

  void _showAddCustomChargeDialog() {
    FocusManager.instance.primaryFocus?.unfocus();

    final allNames =
        _selectedContactsData.map((c) => c['name'] as String).toList();
    allNames.add('You');

    showDialog(
      context: context,
      builder: (context) => AddCustomChargeDialog(
        allNames: allNames,
        onAdd: ({
          required String description,
          required double amount,
          required BillEntryType type,
          required List<String> assignedTo,
        }) {
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() {
            _billEntries.add(
              BillEntry(
                description: description,
                amount: amount,
                assignedTo: assignedTo,
                type: type,
              ),
            );

            _recalculateTotalFromBillEntries();
            _updateAmountsBasedOnItemAssignments();
          });

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Added "$description" successfully!',
                style: const TextStyle(color: AppSemanticColors.onPositiveFill),
              ),
              backgroundColor: AppSemanticColors.positiveFill,
            ),
          );
        },
      ),
    );
  }

  void _deleteBillEntry(int index) {
    if (index >= 0 && index < _billEntries.length) {
      final removed = _billEntries[index];
      setState(() {
        _billEntries.removeAt(index);
        _recalculateTotalFromBillEntries();
        _updateAmountsBasedOnItemAssignments();
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Removed "${removed.description}"'),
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
      final totalAmount = double.tryParse(_totalAmountController.text) ?? 0.0;
      if (totalAmount <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content:
                  Text('Please enter an amount before downloading the PDF')),
        );
        return;
      }

      final currencyProvider =
          Provider.of<CurrencyProvider>(context, listen: false);
      final currencySymbol = currencyProvider.currencySymbol;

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
      final yourShare =
          double.tryParse(_individualAmountControllers['you']?.text ?? '') ??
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
        final share =
            double.tryParse(_individualAmountControllers[id]?.text ?? '') ??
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
            content: Text('Error generating PDF: $e'),
            backgroundColor: AppSemanticColors.negativeFill,
          ),
        );
      }
    }
  }

  Future<void> _saveExpense() async {
    if (_selectedContactsData.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Please select at least one friend or group')));
      return;
    }

    if (_isMultiplePayers) {
      final totalAmount = double.tryParse(_totalAmountController.text) ?? 0.0;
      final sumPaid = _payerAmounts.values.fold(0.0, (sum, val) => sum + val);
      if (totalAmount > 0 && (sumPaid - totalAmount).abs() > 0.05) {
        final currencySymbol =
            Provider.of<CurrencyProvider>(context, listen: false)
                .currencySymbol;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Total paid ($currencySymbol${sumPaid.toStringAsFixed(2)}) does not match expense amount ($currencySymbol${totalAmount.toStringAsFixed(2)}). Please adjust payer amounts.',
            ),
            backgroundColor: AppSemanticColors.negativeFill,
          ),
        );
        return;
      }
    }

    if (_formKey.currentState!.validate()) {
      try {
        final currencyProvider =
            Provider.of<CurrencyProvider>(context, listen: false);
        final expenseProvider =
            Provider.of<ExpenseProvider>(context, listen: false);
        final currencyCode = currencyProvider.currencyCode;

        setState(() {
          _isSaving = true;
        });

        // Get the current user ID
        final user = Supabase.instance.client.auth.currentUser;
        if (user == null) throw Exception('User not authenticated');

        try {
          await _ensureUserProfileExists(user.id);
        } catch (e) {
          throw Exception('Profile creation failed: $e');
        }

        // Convert the string category to an integer ID
        int? categoryId = _getCategoryId(_selectedCategory);

        // Determine effective group ID from active group context (respects removing the group chip)
        int? effectiveGroupId = _activeGroupId;
        if (effectiveGroupId == null) {
          final groupContact = _selectedContactsData
              .where((c) => c['isGroup'] == true)
              .firstOrNull;
          if (groupContact != null) {
            effectiveGroupId = groupContact['id'] as int?;
          }
        }

        // Create the expense
        final now = DateTime.now();
        final newExpense = Expense(
          id: 0,
          description: _descriptionController.text,
          totalAmount: double.parse(_totalAmountController.text),
          currency: currencyCode,
          date: _selectedDate,
          createdBy: user.id,
          groupId: effectiveGroupId,
          categoryId: categoryId,
          receiptImageUrl: null,
          splitType: _getSplitTypeString(_splitType),
          createdAt: now,
          updatedAt: now,
        );

        if (widget.editingExpense != null) {
          final expId = widget.editingExpense!.id;
          final updates = {
            'description': _descriptionController.text.trim(),
            'total_amount': double.parse(_totalAmountController.text),
            'currency': currencyCode,
            'date': _selectedDate.toIso8601String(),
            'group_id': effectiveGroupId,
            'category_id': categoryId,
            'split_type': _getSplitTypeString(_splitType),
            'updated_at': now.toIso8601String(),
          };
          await _supabase.from('expenses').update(updates).eq('id', expId);
          await _supabase
              .from('expense_participants')
              .delete()
              .eq('expense_id', expId);

          final selectedContacts =
              List<Map<String, dynamic>>.from(_selectedContactsData);
          final Map<String, String> manualAmounts = {};
          final Map<String, String> percentageAmounts = {};
          for (final contact in selectedContacts) {
            final id = contact['id'].toString();
            final linked = contact['linked_user_id']?.toString();
            final valAmt = _individualAmountControllers[id]?.text ?? '0';
            final valPct = _individualPercentControllers[id]?.text ?? '0';
            manualAmounts[id] = valAmt;
            percentageAmounts[id] = valPct;
            if (linked != null && linked.isNotEmpty) {
              manualAmounts[linked] = valAmt;
              percentageAmounts[linked] = valPct;
            }
          }
          manualAmounts['you'] =
              _individualAmountControllers['you']?.text ?? '';
          percentageAmounts['you'] =
              _individualPercentControllers['you']?.text ?? '';

          await _saveExpenseParticipants(
            expenseId: expId,
            currentUserId: user.id,
            totalAmount: double.parse(_totalAmountController.text),
            splitType: _splitType,
            selectedContacts: selectedContacts,
            manualAmounts: manualAmounts,
            percentageAmounts: percentageAmounts,
            currencyCode: currencyCode,
            groupId: effectiveGroupId,
          );
          await ActivityLogService.log(
            entityType: 'expense',
            entityId: expId,
            action: 'edit',
            summary:
                'Edited "${_descriptionController.text.trim()}" ($currencyCode ${_totalAmountController.text})',
          );
          await Future.wait([
            expenseProvider.fetchExpenses(force: true),
            expenseProvider.fetchUserOverallBalances(force: true),
            Provider.of<FriendProvider>(context, listen: false)
                .fetchFriendsAndRequests(force: true),
          ]);
          HapticFeedback.mediumImpact();
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Expense updated')),
          );
          Navigator.pop(context, true);
          return;
        }

        final success = await expenseProvider.createExpense(newExpense);

        if (!mounted) return;

        if (success) {
          final expenseId = expenseProvider.lastInsertedId;
          final splitType = _splitType;
          final selectedContacts =
              List<Map<String, dynamic>>.from(_selectedContactsData);
          final Map<String, String> manualAmounts = {};
          final Map<String, String> percentageAmounts = {};

          for (final contact in selectedContacts) {
            final id = contact['id'].toString();
            final linked = contact['linked_user_id']?.toString();
            final valAmt = _individualAmountControllers[id]?.text ?? '0';
            final valPct = _individualPercentControllers[id]?.text ?? '0';
            manualAmounts[id] = valAmt;
            percentageAmounts[id] = valPct;
            if (linked != null && linked.isNotEmpty) {
              manualAmounts[linked] = valAmt;
              percentageAmounts[linked] = valPct;
            }
          }
          manualAmounts['you'] =
              _individualAmountControllers['you']?.text ?? '';
          percentageAmounts['you'] =
              _individualPercentControllers['you']?.text ?? '';

          // Save participants
          try {
            await _saveExpenseParticipants(
              expenseId: expenseId,
              currentUserId: user.id,
              totalAmount: double.parse(_totalAmountController.text),
              splitType: splitType,
              selectedContacts: selectedContacts,
              manualAmounts: manualAmounts,
              percentageAmounts: percentageAmounts,
              currencyCode: currencyCode,
              groupId: effectiveGroupId,
            );
            if (!mounted) return;
          } catch (e) {
            LoggerService.error('Error saving participants', e);
            if (!mounted) return;
            setState(() => _isSaving = false);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Error saving participants: $e')),
            );
            return;
          }

          // Link receipt if available
          if (_currentReceiptId != null) {
            await _receiptService.linkReceiptToExpense(
                _currentReceiptId!, expenseId);
          }
          if (!mounted) return;

          await ActivityLogService.log(
            entityType: 'expense',
            entityId: expenseId,
            action: 'create',
            summary:
                'Added "${_descriptionController.text.trim()}" ($currencyCode ${_totalAmountController.text})',
          );

          // Clear draft on successful save
          _isDiscardedOrSaved = true;
          _debounceTimer?.cancel();
          await ExpenseDraftService.clearDraft();

          // Wait for expenses, overall balances, and friend balances to refresh
          // while keeping the save loader visible so the previous screen is up to date.
          try {
            await Future.wait([
              expenseProvider.fetchExpenses(force: true),
              expenseProvider.fetchUserOverallBalances(force: true),
              Provider.of<FriendProvider>(context, listen: false)
                  .fetchFriendsAndRequests(force: true),
            ]);
          } catch (_) {}

          HapticFeedback.mediumImpact();
          HapticFeedback.mediumImpact();
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Expense saved successfully')),
          );
          Navigator.pop(context, true);
        } else {
          setState(() => _isSaving = false);
        }
      } catch (e) {
        LoggerService.error('Error saving expense', e);
        final msg = e.toString().toLowerCase();
        final isNetwork = msg.contains('socketexception') ||
            msg.contains('clientexception') ||
            msg.contains('failed host lookup') ||
            msg.contains('network');
        if (isNetwork && widget.editingExpense == null) {
          final user = _supabase.auth.currentUser;
          if (user != null) {
            final totalAmt =
                double.tryParse(_totalAmountController.text) ?? 0.0;
            final nowIso = DateTime.now().toIso8601String();
            final currencyCode =
                Provider.of<CurrencyProvider>(context, listen: false)
                    .currencyCode;
            final count = _selectedContactsData.length + 1;
            final perPerson = count > 0 ? totalAmt / count : totalAmt;
            final offlineParts = <Map<String, dynamic>>[
              {
                'user_id': user.id,
                'share_amount': perPerson,
                'paid_amount': totalAmt,
                'settled': false,
              },
              for (final c in _selectedContactsData)
                if (c['isGroup'] != true)
                  {
                    if (c['is_custom'] == true && c['linked_user_id'] == null)
                      'custom_friend_id': c['id'].toString()
                    else
                      'user_id': (c['linked_user_id'] ?? c['id']).toString(),
                    'share_amount': perPerson,
                    'paid_amount': 0.0,
                    'settled': false,
                  },
            ];
            await OfflineQueueService.instance.enqueue('create_expense', {
              'expense': {
                'description': _descriptionController.text.trim(),
                'total_amount': totalAmt,
                'currency': currencyCode,
                'date': _selectedDate.toIso8601String(),
                'created_by': user.id,
                'group_id': _activeGroupId,
                'category_id': _getCategoryId(_selectedCategory),
                'split_type': _getSplitTypeString(_splitType),
                'created_at': nowIso,
                'updated_at': nowIso,
              },
              'participants': offlineParts,
            });
            _isDiscardedOrSaved = true;
            await ExpenseDraftService.clearDraft();
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content:
                      Text('Saved offline — will sync when connection returns'),
                ),
              );
              Navigator.pop(context, true);
              return;
            }
          }
        }

        if (mounted) {
          setState(() => _isSaving = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error saving expense: $e')),
          );
        }
      }
    }
  }

  Future<bool> _ensureCustomFriendProfileExists(
      String customFriendId, String name) async {
    try {
      final existing = await _supabase
          .from('profiles')
          .select('id')
          .eq('id', customFriendId)
          .maybeSingle();
      if (existing != null) return true;

      final safeName = name.replaceAll(' ', '').toLowerCase();
      final profileData = {
        'id': customFriendId,
        'username':
            'custom_${safeName}_${customFriendId.replaceAll('-', '').substring(0, 4)}',
        'full_name': name,
        'updated_at': DateTime.now().toIso8601String(),
        'currency': 'INR',
        'avatar_url': null,
        'website': null,
      };
      await _supabase.from('profiles').insert(profileData);
      return true;
    } catch (e) {
      LoggerService.warning(
          'Cannot create shadow profile for custom friend: $e');
      return false;
    }
  }

  Future<void> _saveExpenseParticipants({
    required int expenseId,
    required String currentUserId,
    required double totalAmount,
    required SplitType splitType,
    required List<Map<String, dynamic>> selectedContacts,
    required Map<String, String> manualAmounts,
    required Map<String, String> percentageAmounts,
    required String currencyCode,
    int? groupId,
  }) async {
    final String effectivePayerId =
        _payerId == 'you' ? currentUserId : _payerId;

    // 1. Gather all participant IDs, separating registered users from unlinked custom friends
    final Set<String> registeredParticipantIds = {currentUserId};
    final List<Map<String, dynamic>> unlinkedCustomFriends = [];

    for (final contact in selectedContacts) {
      if (contact['isGroup'] == true) {
        final gId = contact['id'];
        final members = await _supabase
            .from('group_members')
            .select('user_id')
            .eq('group_id', gId);
        for (final m in members) {
          final uid = m['user_id'] as String?;
          if (uid != null && uid.isNotEmpty) {
            registeredParticipantIds.add(uid);
          }
        }
      } else {
        final isCustom = contact['is_custom'] == true;
        final linkedId = contact['linked_user_id']?.toString();

        if (isCustom && (linkedId == null || linkedId.isEmpty)) {
          final customFriendId = contact['id'].toString();
          final hasProfile = await _ensureCustomFriendProfileExists(
            customFriendId,
            contact['name']?.toString() ?? 'Friend',
          );
          if (hasProfile) {
            registeredParticipantIds.add(customFriendId);
          } else {
            unlinkedCustomFriends.add(contact);
          }
        } else {
          final uid = (isCustom && linkedId != null)
              ? linkedId
              : contact['id'].toString();
          registeredParticipantIds.add(uid);
        }
      }
    }

    // Participants come from the individually selected members in
    // `selectedContacts` (so excluding a group member is respected while
    // still tagging the expense with `group_id`).

    // All distinct participants list (registered + unlinked custom)
    final allParticipantsList = [
      ...registeredParticipantIds
          .map((id) => {'id': id, 'is_custom_unlinked': false}),
      ...unlinkedCustomFriends.map((c) => {
            'id': c['id'].toString(),
            'is_custom_unlinked': true,
            'name': c['name'] ?? 'Friend',
          }),
    ];

    final int count = allParticipantsList.length;
    final Map<String, double> userShares = {};

    switch (splitType) {
      case SplitType.equal:
        final perPerson = count > 0 ? totalAmount / count : 0.0;
        for (final p in allParticipantsList) {
          userShares[p['id'] as String] = perPerson;
        }
        break;

      case SplitType.manual:
        double totalAssigned = 0.0;
        for (final p in allParticipantsList) {
          final id = p['id'] as String;
          if (id == currentUserId) continue;
          final amount = double.tryParse(manualAmounts[id] ?? '0') ?? 0.0;
          userShares[id] = amount;
          totalAssigned += amount;
        }
        final yourAmt = double.tryParse(manualAmounts['you'] ?? '') ??
            (totalAmount - totalAssigned);
        userShares[currentUserId] = yourAmt;
        break;

      case SplitType.percentage:
        for (final p in allParticipantsList) {
          final id = p['id'] as String;
          if (id == currentUserId) continue;
          final pct = double.tryParse(percentageAmounts[id] ?? '0') ?? 0.0;
          userShares[id] = (pct / 100.0) * totalAmount;
        }
        final yourPct = double.tryParse(percentageAmounts['you'] ?? '0') ?? 0.0;
        userShares[currentUserId] = (yourPct / 100.0) * totalAmount;
        break;
    }

    // Build userPaid mapping
    final Map<String, double> userPaid = {};
    if (_isMultiplePayers) {
      userPaid[currentUserId] = _payerAmounts['you'] ?? 0.0;
      for (final contact in selectedContacts) {
        final id = contact['id'].toString();
        final isCustom = contact['is_custom'] == true;
        final linkedId = contact['linked_user_id']?.toString();
        final actualId = (isCustom && linkedId != null && linkedId.isNotEmpty)
            ? linkedId
            : id;
        final amt = _payerAmounts[id] ?? _payerAmounts[actualId] ?? 0.0;
        userPaid[actualId] = amt;
      }
    } else {
      for (final p in allParticipantsList) {
        final id = p['id'] as String;
        userPaid[id] = (id == effectivePayerId) ? totalAmount : 0.0;
      }
    }

    // Build participant rows for registered users + online custom_friend_id rows
    final participants = <Map<String, dynamic>>[
      for (final uid in registeredParticipantIds)
        {
          'expense_id': expenseId,
          'user_id': uid,
          'share_amount': userShares[uid] ?? 0.0,
          'paid_amount': userPaid[uid] ?? 0.0,
          'settled': false,
        },
    ];

    // Try inserting unlinked custom friends into expense_participants online
    // via custom_friend_id; if the column isn't migrated yet, fall back cleanly.
    final customRows = [
      for (final cf in unlinkedCustomFriends)
        {
          'expense_id': expenseId,
          'custom_friend_id': cf['id'].toString(),
          'share_amount': userShares[cf['id'].toString()] ?? 0.0,
          'paid_amount': userPaid[cf['id'].toString()] ?? 0.0,
          'settled': false,
        },
    ];

    if (participants.isNotEmpty) {
      await _supabase.from('expense_participants').insert(participants);

      // Notify every other registered participant about this expense split
      final actorName =
          app_notif.NotificationService.currentUserDisplayName(_supabase);
      final currencySymbol =
          Provider.of<CurrencyProvider>(context, listen: false).currencySymbol;
      final desc = _descriptionController.text.trim().isNotEmpty
          ? _descriptionController.text.trim()
          : 'Expense';
      final isEdit = widget.editingExpense != null;
      await app_notif.NotificationService().notifyUsersBatch(
        recipientUserIds: registeredParticipantIds,
        type: isEdit ? 'expense_edited' : 'expense_added',
        relatedEntityId: expenseId,
        relatedEntityType: 'expense',
        contentBuilder: (uid) {
          final share = userShares[uid] ?? 0.0;
          return isEdit
              ? '$actorName updated "$desc" ($currencySymbol${totalAmount.toStringAsFixed(2)}) — your share: $currencySymbol${share.toStringAsFixed(2)}'
              : '$actorName added "$desc" ($currencySymbol${totalAmount.toStringAsFixed(2)}) — your share: $currencySymbol${share.toStringAsFixed(2)}';
        },
      );
    }
    bool customInsertedOnline = false;
    if (customRows.isNotEmpty) {
      try {
        await _supabase.from('expense_participants').insert(customRows);
        customInsertedOnline = true;
      } catch (e) {
        LoggerService.warning(
            'custom_friend_id online insert fell back to local cache: $e');
      }
    }

    // Calculate net positions for all participants
    // net = paid - share
    // If net > 0: Creditor (they are owed money)
    // If net < 0: Debtor (they owe money)
    final Map<String, double> creditors = {};
    final Map<String, double> debtors = {};

    for (final p in allParticipantsList) {
      final id = p['id'] as String;
      final paid = userPaid[id] ?? 0.0;
      final share = userShares[id] ?? 0.0;
      final net = paid - share;

      if (net > 0.005) {
        creditors[id] = net;
      } else if (net < -0.005) {
        debtors[id] = -net;
      }
    }

    final double totalCredit =
        creditors.values.fold(0.0, (sum, val) => sum + val);

    final Set<String> unlinkedCustomIds =
        unlinkedCustomFriends.map((c) => c['id'].toString()).toSet();

    if (totalCredit > 0.005) {
      for (final debtorEntry in debtors.entries) {
        final debtorId = debtorEntry.key;
        final debt = debtorEntry.value;

        for (final creditorEntry in creditors.entries) {
          final creditorId = creditorEntry.key;
          final credit = creditorEntry.value;

          // Proportional share of debt: amount debtor owes creditor
          final amountOwed = (debt * credit) / totalCredit;
          if (amountOwed <= 0.005) continue;

          if (debtorId == currentUserId) {
            // Current user owes creditor
            if (unlinkedCustomIds.contains(creditorId)) {
              await CustomFriendBalanceService.adjustBalance(
                customFriendId: creditorId,
                deltaAmount: -amountOwed,
              );
            }
          } else if (creditorId == currentUserId) {
            // Debtor owes current user
            if (unlinkedCustomIds.contains(debtorId)) {
              await CustomFriendBalanceService.adjustBalance(
                customFriendId: debtorId,
                deltaAmount: amountOwed,
              );
            }
          }
        }
      }
    }

    // Only mirror to local CustomFriendBalanceService if DB custom_friend_id wasn't inserted
    if (!customInsertedOnline) for (final cf in unlinkedCustomFriends) {
      final cfId = cf['id'].toString();
      final share = userShares[cfId] ?? 0.0;
      final paid = userPaid[cfId] ?? 0.0;
      final userPaidAmount = userPaid[currentUserId] ?? 0.0;
      final paidByYou = userPaidAmount >= totalAmount - 0.01;

      await CustomFriendBalanceService.recordParticipation(
        expenseId: expenseId,
        customFriendId: cfId,
        description: _descriptionController.text.trim().isNotEmpty
            ? _descriptionController.text.trim()
            : 'Expense',
        totalAmount: totalAmount,
        friendShare: share,
        paidByYou: paidByYou,
        date: _selectedDate,
        payerId: _isMultiplePayers
            ? 'multiple'
            : (_payerId == 'you' ? currentUserId : _payerId),
        paidAmount: paid,
      );
    }

    LoggerService.info(
        'Successfully added participants and balances for expense $expenseId');
  }

  Future<void> _ensureUserProfileExists(String userId) async {
    try {
      LoggerService.info('Checking if profile exists for user ID: $userId');

      // Check if profile exists
      final response = await Supabase.instance.client
          .from('profiles')
          .select()
          .eq('id', userId)
          .maybeSingle();

      if (response == null) {
        LoggerService.info('Profile not found, creating new profile');

        // Create profile with required fields
        final profileData = {
          'id': userId,
          'username': userId.substring(0, 8),
          'full_name': 'User',
          'updated_at': DateTime.now().toIso8601String(),
          'currency': 'INR',
          'avatar_url': null,
          'website': null,
          'email': Supabase.instance.client.auth.currentUser?.email,
        };

        await _supabase.from('profiles').insert(profileData);
        LoggerService.info('Profile created successfully');
      } else {
        LoggerService.info('Profile already exists for user: $userId');
      }
    } catch (e) {
      LoggerService.error('Error ensuring profile exists', e);
      throw Exception('Failed to create user profile: $e');
    }
  }

  int? _getCategoryId(String? categoryName) {
    if (categoryName == null) return null;

    final Map<String, int> categoryMap = {
      'Food & Drinks': 1,
      'Transportation': 2,
      'Entertainment': 3,
      'Shopping': 4,
      'Utilities': 5,
      'Rent': 6,
      'Other': 7,
    };

    return categoryMap[categoryName] ?? 7; // Default to 'Other'
  }
}
