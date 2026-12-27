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
import '../database/group_event.dart';
import '../database/receipt.dart';
import '../providers/currency_provider.dart';
import '../providers/event_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import '../providers/user_provider.dart';
import '../services/amount_calculator.dart';
import '../services/balance_service.dart';
import '../services/bill_service.dart';
import '../services/crash_report_service.dart';
import '../services/data_cache.dart';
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
import '../widgets/payer_selection_sheet.dart';
import '../widgets/receipt_scanner_section.dart';
import '../widgets/split_options_widget.dart';
import '../models/expense_category.dart';
import '../services/contacts_repository.dart';
import '../services/friendly_error.dart';

class AddExpenseScreen extends StatefulWidget {
  final int? groupId;
  final String? groupName;
  final int? eventId;
  final String? eventName;
  final String? eventCurrency;
  final dynamic friendId;
  final String? friendName;
  final List<Map<String, dynamic>>? initialSelectedFriends;
  final bool resumeDraft;
  final Expense? editingExpense;
  final List<Map<String, dynamic>>? initialParticipants;
  final bool initialScanReceipt;
  final bool initialPersonalMode;
  final String? recoveredReceiptPath;

  const AddExpenseScreen({
    super.key,
    this.groupId,
    this.groupName,
    this.eventId,
    this.eventName,
    this.eventCurrency,
    this.friendId,
    this.friendName,
    this.initialSelectedFriends,
    this.resumeDraft = false,
    this.editingExpense,
    this.initialParticipants,
    this.initialScanReceipt = false,
    this.initialPersonalMode = false,
    this.recoveredReceiptPath,
  });

  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();

  /// Selected people (not group chips) who are not members of [ev]. A
  /// contact counts as its linked user when it has one.
  static List<Map<String, dynamic>> contactsOutsideEvent(
      List<Map<String, dynamic>> contacts, GroupEvent ev) {
    if (ev.members.isEmpty) return const [];
    return contacts.where((c) {
      if (c['isGroup'] == true) return false;
      final id = (c['linked_user_id']?.toString().isNotEmpty == true
              ? c['linked_user_id']
              : c['id'])
          ?.toString();
      return id != null && id.isNotEmpty && !ev.hasMember(id);
    }).toList();
  }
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
  final Map<String, Map<String, dynamic>> _extraGroupContacts = {};
  final List<Map<String, dynamic>> _selectedContactsData = [];
  int? _activeGroupId;
  String? _activeGroupName;
  int? _activeEventId;
  String? _activeEventName;
  GroupEvent? _activeEvent;
  int _groupMemberPrefillCount = 0;
  int _prefillFriendsCount = 0;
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
  final GlobalKey<InlineAddEntryRowState> _inlineRowKey =
      GlobalKey<InlineAddEntryRowState>();
  bool _categoryManuallySelected = false;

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
  bool _isPersonal = false;
  bool _splitExtrasProportionally = true;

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
    if (widget.editingExpense != null) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _saveCurrentDraft();
    }
  }

  void _scheduleAutoSave() {
    if (_isDiscardedOrSaved || widget.editingExpense != null) return;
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

    final int prefilledCount = _groupMemberPrefillCount +
        _prefillFriendsCount +
        (widget.friendId != null ? 1 : 0);
    if (_selectedContactsData.length > prefilledCount) return true;

    return false;
  }

  Future<void> _saveCurrentDraft() async {
    if (_isDiscardedOrSaved || widget.editingExpense != null) return;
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
      eventId: _activeEventId,
      eventName: _activeEventName,
      friendId: widget.friendId,
      friendName: widget.friendName,
      payerId: _payerId,
      payerName: _payerName,
      isMultiplePayers: _isMultiplePayers,
      payerAmounts: _payerAmounts,
      isPersonal: _isPersonal,
      splitExtrasProportionally: _splitExtrasProportionally,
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
      if (draft.groupId != null) {
        _activeGroupId = draft.groupId;
        _activeGroupName = draft.groupName ?? _activeGroupName;
      }
      if (draft.eventId != null) {
        _activeEventId = draft.eventId;
        _activeEventName = draft.eventName;
        _activeEvent = null;
      }
      _payerId = draft.payerId;
      _payerName = draft.payerName;
      _isMultiplePayers = draft.isMultiplePayers;
      _payerAmounts = Map<String, double>.from(draft.payerAmounts);
      _isPersonal = draft.isPersonal;
      _splitExtrasProportionally = draft.splitExtrasProportionally;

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

    final draftEventId = draft.eventId;
    final draftGroupId = draft.groupId;
    if (draftEventId != null && draftGroupId != null) {
      await _restoreDraftEvent(draftEventId, draftGroupId);
    }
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

  Future<void> _showPayerSelectionDialog() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final payerOptions = <Map<String, dynamic>>[
      {'id': 'you', 'name': 'You (Current User)'},
      ..._selectedContactsData.where((c) => c['isGroup'] != true),
    ];
    final currentBill =
        AmountCalculator.evaluate(_totalAmountController.text) ?? 0.0;
    final initialAmounts = Map<String, double>.from(_payerAmounts);
    if (initialAmounts.isEmpty && currentBill > 0) {
      initialAmounts[_payerId] = currentBill;
    }

    final result = await PayerSelectionSheet.show(
      context,
      payerOptions: payerOptions,
      initialIsMultiple: _isMultiplePayers,
      initialPayerId: _payerId,
      initialPayerAmounts: initialAmounts,
      currentBillAmount: currentBill,
      currencySymbol: _currencySymbol,
      formatAmount: _fmt,
    );
    if (result == null || !mounted) return;

    setState(() {
      _isMultiplePayers = result.isMultiplePayers;
      _payerId = result.payerId;
      _payerName = result.payerName;
      _payerAmounts = Map<String, double>.from(result.payerAmounts);
      if (result.inferredTotalAmount != null) {
        _totalAmountController.text =
            result.inferredTotalAmount!.toStringAsFixed(2);
      }
    });
    _updateSplitAmounts();
    _scheduleAutoSave();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_handleTabChange);
    _currencyCode = widget.editingExpense?.currency ??
        (widget.eventCurrency?.isNotEmpty == true
            ? widget.eventCurrency!
            : Provider.of<CurrencyProvider>(context, listen: false)
                .currencyCode);

    _searchController.addListener(_updateSearchQuery);
    _totalAmountController.addListener(_updateSplitAmounts);
    _descriptionController.addListener(_scheduleAutoSave);
    _totalAmountController.addListener(_scheduleAutoSave);
    _totalAmountFocusNode.addListener(_onTotalAmountFocusChanged);

    _loadContactsData();

    // Pre-fill event or group info into individual participants.
    if (widget.groupId != null) {
      _activeGroupId = widget.groupId;
      _activeGroupName = widget.groupName ?? 'Group';
      if (widget.eventId != null) {
        _activeEventId = widget.eventId;
        _activeEventName = widget.eventName;
        _prefillEventMembers(widget.eventId!, widget.groupId!);
      } else {
        _selectGroupMembers(
          widget.groupId!,
          _activeGroupName!,
          isPrefill: true,
          checkLiveEvent: widget.editingExpense == null,
        );
      }
    }

    // Pre-fill friend info if provided
    if (widget.friendName != null && widget.friendId != null) {
      _addSelectedContact({
        'id': widget.friendId,
        'name': widget.friendName!,
        'isGroup': false,
      });
    }

    if (widget.initialSelectedFriends != null &&
        widget.initialSelectedFriends!.isNotEmpty) {
      for (final f in widget.initialSelectedFriends!) {
        final name =
            (f['full_name'] ?? f['username'] ?? f['name'] ?? 'Friend')
                .toString();
        final linkedId = f['linked_user_id']?.toString();
        final id = (linkedId != null && linkedId.isNotEmpty)
            ? linkedId
            : f['id']?.toString();
        if (id == null || id.isEmpty) continue;
        _addSelectedContact({
          'id': id,
          'name': name,
          'username': f['username'],
          'avatar_url': f['avatar_url'],
          'is_custom': f['is_custom'] == true &&
              (linkedId == null || linkedId.isEmpty),
          'isGroup': false,
        });
      }
      _prefillFriendsCount = widget.initialSelectedFriends!.length;
    }

    if (widget.editingExpense != null) {
      _categoryManuallySelected = true;
      _prefillForEdit(widget.editingExpense!);
    } else {
      _selectedCategory = 'Other';
      if (widget.initialPersonalMode &&
          widget.groupId == null &&
          widget.friendId == null &&
          (widget.initialSelectedFriends?.isEmpty ?? true)) {
        _isPersonal = true;
      }
      if (widget.recoveredReceiptPath != null) {
        unawaited(_restoreDraftThenProcessReceipt(widget.recoveredReceiptPath!));
      } else {
        _checkAndLoadDraft();
      }
    }

    if (widget.recoveredReceiptPath != null && widget.editingExpense != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _processReceiptFile(File(widget.recoveredReceiptPath!));
      });
    } else if (widget.initialScanReceipt) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scanReceipt();
      });
    }
  }

  Future<void> _restoreDraftThenProcessReceipt(String path) async {
    await _checkAndLoadDraft();
    if (!mounted) return;
    await _processReceiptFile(File(path));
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

  /// Loads [eventId] with its members (from the group's event list, or the
  /// event's details when the list lacks members). Null if it can't be found.
  Future<GroupEvent?> _resolveEvent(int eventId, int groupId) async {
    final eventProvider = Provider.of<EventProvider>(context, listen: false);
    GroupEvent? match;
    try {
      final events = await eventProvider.fetchEventsForGroup(groupId);
      match = events.where((e) => e.id == eventId).firstOrNull;
    } catch (_) {}
    if (match == null || match.members.isEmpty) {
      try {
        final details = await eventProvider.fetchEventDetails(eventId);
        match = details.event.copyWith(members: details.members);
      } catch (_) {}
    }
    return match;
  }

  /// After a draft restore: load the full event so the pre-save membership
  /// check runs, without touching the restored participants.
  Future<void> _restoreDraftEvent(int eventId, int groupId) async {
    final ev = await _resolveEvent(eventId, groupId);
    if (!mounted || _activeEventId != eventId) return;
    setState(() {
      if (ev == null) {
        // Deleted since the draft was saved.
        _activeEventId = null;
        _activeEventName = null;
        _activeEvent = null;
      } else {
        _activeEvent = ev;
        _activeEventName = ev.displayLabel;
      }
    });
  }

  /// Makes the participants match [ev]'s members: drops selected people who
  /// aren't in it and adds the members who are missing.
  void _applyEventParticipants(GroupEvent ev) {
    if (ev.members.isEmpty) return;
    final outside =
        AddExpenseScreen.contactsOutsideEvent(_selectedContactsData, ev);
    for (final c in outside) {
      _removeSelectedContact(c);
    }
    final currentUserId = _supabase.auth.currentUser?.id;
    for (final m in ev.members) {
      if (m.userId == currentUserId) continue;
      _addSelectedContact({
        'id': m.userId,
        'name': m.displayName,
        'username': m.username,
        'avatar_url': m.avatarUrl,
        'is_custom': m.isCustom,
        'isGroup': false,
      });
    }
    if (outside.isNotEmpty && mounted) {
      final names = outside.map((c) => c['name'] ?? 'Someone').join(', ');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Removed $names: not in ${ev.displayLabel}'),
      ));
    }
  }

  Future<void> _prefillEventMembers(int eventId, int groupId) async {
    try {
      final currentUserId = _supabase.auth.currentUser?.id;
      final GroupEvent? resolvedEvent = await _resolveEvent(eventId, groupId);
      final List<GroupEventMember> members =
          resolvedEvent?.members ?? const [];

      if (!mounted) return;
      if (resolvedEvent != null) {
        setState(() {
          _activeEvent = resolvedEvent;
          _activeEventId = resolvedEvent.id;
          _activeEventName = resolvedEvent.displayLabel;
          if (widget.editingExpense == null &&
              _totalAmountController.text.isEmpty &&
              resolvedEvent.currency != null &&
              resolvedEvent.currency!.isNotEmpty) {
            _currencyCode = resolvedEvent.currency!;
            _expenseCurrency.setCurrency(_currencyCode);
          }
        });
      }

      if (members.isNotEmpty) {
        final memberMaps = <Map<String, dynamic>>[];
        for (final m in members) {
          if (m.userId == currentUserId) continue;
          final map = {
            'id': m.userId,
            'name': m.displayName,
            'username': m.username,
            'avatar_url': m.avatarUrl,
            'is_custom': m.isCustom,
            'isGroup': false,
          };
          memberMaps.add(map);
          _extraGroupContacts[m.userId] = map;
        }
        _mergeExtraContactsIntoAvailable();

        // Keep existing split participants when editing unless none were passed.
        if (widget.editingExpense == null ||
            (widget.initialParticipants?.isEmpty ?? true &&
                _selectedContactsData.isEmpty)) {
          int added = 0;
          for (final map in memberMaps) {
            _addSelectedContact(map);
            added++;
          }
          if (mounted && widget.editingExpense == null) {
            setState(() => _groupMemberPrefillCount = added);
          }
        }
      } else {
        await _selectGroupMembers(
          groupId,
          _activeGroupName ?? 'Group',
          isPrefill: true,
        );
      }
    } catch (e) {
      LoggerService.warning('Failed to load event members: $e');
      await _selectGroupMembers(
        groupId,
        _activeGroupName ?? 'Group',
        isPrefill: true,
      );
    }
  }

  void _mergeExtraContactsIntoAvailable() {
    if (_extraGroupContacts.isEmpty) return;
    final existingIds = _availableContacts
        .where((c) => c['isGroup'] != true)
        .map((c) => c['id']?.toString())
        .whereType<String>()
        .toSet();
    final missing = _extraGroupContacts.values
        .where((c) => !existingIds.contains(c['id']?.toString()))
        .toList();
    if (missing.isNotEmpty && mounted) {
      setState(() {
        _availableContacts = [...missing, ..._availableContacts];
      });
    }
  }

  Future<void> _selectGroupMembers(int groupId, String groupName,
      {bool isPrefill = false, bool checkLiveEvent = false}) async {
    final groupChanged = _activeGroupId != null && _activeGroupId != groupId;
    setState(() {
      _activeGroupId = groupId;
      _activeGroupName = groupName;
      // An event belongs to one group: switching groups drops it.
      if (groupChanged ||
          (_activeEvent != null && _activeEvent!.groupId != groupId)) {
        _activeEventId = null;
        _activeEventName = null;
        _activeEvent = null;
      }
    });

    try {
      final currentUserId = _supabase.auth.currentUser?.id;

      if (checkLiveEvent && _activeEventId == null) {
        try {
          final eventProvider =
              Provider.of<EventProvider>(context, listen: false);
          await eventProvider.fetchEventsForGroup(groupId);
          final live =
              eventProvider.liveEventsForUserInGroup(groupId, currentUserId);
          if (live.length == 1 && mounted) {
            final ev = live.first;
            setState(() {
              _activeEvent = ev;
              _activeEventId = ev.id;
              _activeEventName = ev.displayLabel;
              if (_totalAmountController.text.isEmpty &&
                  ev.currency != null &&
                  ev.currency!.isNotEmpty) {
                _currencyCode = ev.currency!;
                _expenseCurrency.setCurrency(_currencyCode);
              }
            });
            if (ev.members.isNotEmpty) {
              int added = 0;
              for (final m in ev.members) {
                if (m.userId == currentUserId) continue;
                final map = {
                  'id': m.userId,
                  'name': m.displayName,
                  'username': m.username,
                  'avatar_url': m.avatarUrl,
                  'is_custom': m.isCustom,
                  'isGroup': false,
                };
                _extraGroupContacts[m.userId] = map;
                _addSelectedContact(map);
                added++;
              }
              _mergeExtraContactsIntoAvailable();
              if (isPrefill && mounted) {
                setState(() => _groupMemberPrefillCount = added);
              }
              return;
            }
          }
        } catch (e) {
          LoggerService.warning('Live event auto-select skipped: $e');
        }
      }

      final members =
          await _contacts.groupMembers(groupId, excludeUserId: currentUserId);

      if (!mounted) return;
      final bool shouldSelectMembers = !isPrefill ||
          groupChanged ||
          widget.editingExpense == null ||
          (_selectedContactsData.isEmpty &&
              (widget.initialParticipants?.isEmpty ?? true));

      int added = 0;
      for (final m in members) {
        final map = {
          'id': m.userId,
          'name': m.name,
          'username': m.username,
          'avatar_url': m.avatarUrl,
          'is_custom': m.isCustom,
          'isGroup': false,
        };
        _extraGroupContacts[m.userId] = map;
        if (shouldSelectMembers) {
          _addSelectedContact(map);
          added++;
        }
      }
      _mergeExtraContactsIntoAvailable();
      if (isPrefill && mounted && widget.editingExpense == null) {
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
      if (_activeGroupName == null) {
        try {
          final gp = Provider.of<GroupProvider>(context, listen: false);
          final g = gp.groups.where((row) => row['id'] == exp.groupId).firstOrNull;
          _activeGroupName = g?['name']?.toString() ?? 'Group';
        } catch (_) {
          _activeGroupName = 'Group';
        }
      }
    }
    if (exp.eventId != null) {
      _activeEventId = exp.eventId;
      _activeEventName = widget.eventName;
      if (exp.groupId != null && widget.eventId == null) {
        _prefillEventMembers(exp.eventId!, exp.groupId!);
      }
    } else if (exp.groupId != null && widget.groupId == null) {
      _selectGroupMembers(
        exp.groupId!,
        _activeGroupName ?? 'Group',
        isPrefill: true,
        checkLiveEvent: false,
      );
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

    final initial = widget.initialParticipants;
    if (initial != null && initial.isNotEmpty) {
      _applyEditParticipants(exp, initial);
    } else {
      // Load participants from provider if edited without pre-loaded rows.
      Future.microtask(() async {
        if (!mounted) return;
        try {
          final fetched = await Provider.of<ExpenseProvider>(
            context,
            listen: false,
          ).fetchExpenseParticipants(exp.id);
          if (!mounted || fetched.isEmpty) return;
          final currentUid = _supabase.auth.currentUser?.id;
          final normalized = [
            for (final p in fetched)
              {
                'id': (p['user_id']?.toString().isNotEmpty == true)
                    ? p['user_id'].toString()
                    : p['custom_friend_id']?.toString(),
                'name': p['display_name'] ?? 'Friend',
                'is_you': p['user_id']?.toString() == currentUid,
                'is_custom': p['is_custom'] == true,
                'share_amount': (p['share_amount'] as num?)?.toDouble() ?? 0.0,
                'paid_amount': (p['paid_amount'] as num?)?.toDouble() ?? 0.0,
              },
          ];
          setState(() => _applyEditParticipants(exp, normalized));
        } catch (e) {
          LoggerService.warning('Edit participant fetch failed: $e');
        }
      });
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

  void _applyEditParticipants(
      Expense exp, List<Map<String, dynamic>> participantRows) {
    final List<Map<String, dynamic>> payers = [];
    final currentUid = _supabase.auth.currentUser?.id;

    for (final p in participantRows) {
      final rawId = p['id']?.toString() ?? '';
      if (rawId.isEmpty) continue;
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
        'id': rawId,
        'name': p['name'] ?? 'Friend',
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

    if (exp.groupId == null && _selectedContactsData.isEmpty) {
      _isPersonal = true;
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

  List<Map<String, dynamic>> _buildEventContacts(
      GroupProvider groupProvider, EventProvider eventProvider) {
    final List<Map<String, dynamic>> eventContacts = [];
    for (final g in groupProvider.groups) {
      final gid = g['id'];
      if (gid is! int) continue;
      final gName = (g['name'] ?? 'Group').toString();
      for (final ev in eventProvider.eventsForGroup(gid)) {
        if (ev.status == 'archived') continue;
        eventContacts.add({
          'id': ev.id,
          'name': ev.displayLabel,
          'group_id': gid,
          'group_name': gName,
          'emoji': ev.emoji,
          'currency': ev.currency,
          'isEvent': true,
          'isGroup': false,
        });
      }
    }
    return eventContacts;
  }

  void _populateContactsFromProviders(FriendProvider friendProvider,
      GroupProvider groupProvider, EventProvider eventProvider) {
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

    for (final entry in _extraGroupContacts.entries) {
      contactMap.putIfAbsent(entry.key, () => entry.value);
    }

    final allFriends = contactMap.values.toList();
    final events = _buildEventContacts(groupProvider, eventProvider);
    _availableContacts = [...allFriends, ...events, ...groups];
  }

  Future<void> _loadContactsData() async {
    try {
      final friendProvider =
          Provider.of<FriendProvider>(context, listen: false);
      final groupProvider = Provider.of<GroupProvider>(context, listen: false);
      final eventProvider = Provider.of<EventProvider>(context, listen: false);

      // If providers already have cached contacts, populate immediately with no spinner!
      final bool hasCached =
          friendProvider.friends.isNotEmpty || groupProvider.groups.isNotEmpty;
      if (hasCached) {
        setState(() {
          _populateContactsFromProviders(
              friendProvider, groupProvider, eventProvider);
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
      final groupIds = [
        for (final g in groupProvider.groups)
          if (g['id'] is int) g['id'] as int,
      ];
      if (groupIds.isNotEmpty) {
        await eventProvider.fetchAllMyEvents(fallbackGroupIds: groupIds);
      }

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

      for (final entry in _extraGroupContacts.entries) {
        contactMap.putIfAbsent(entry.key, () => entry.value);
      }

      final allFriends = contactMap.values.toList();
      final events = _buildEventContacts(groupProvider, eventProvider);

      if (!mounted) return;
      setState(() {
        _availableContacts = [...allFriends, ...events, ...groups];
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
          if (widget.editingExpense == null) {
            await ExpenseDraftService.clearDraft();
          }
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
    if (_isPersonal) {
      statusText = 'Personal (100% yours)';
    } else if (_splitType == SplitType.equal) {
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
      payerSummary: _isPersonal ? 'You (Personal)' : _payerSummaryText,
      isDefaultPayer: _isPersonal || (!_isMultiplePayers && _payerId == 'you'),
      onTapPayer: _isPersonal ? null : _showPayerSelectionDialog,
      statusText: statusText,
      isBalanced: isBalanced,
      groupName: _isPersonal ? null : _activeGroupName,
    );
  }

  List<String> get _assigneeNames => [
        'You',
        ..._selectedContactsData
            .where((c) => c['isGroup'] != true)
            .map((c) => c['name'].toString()),
      ];

  Future<void> _clearActiveEvent() async {
    setState(() {
      _activeEventId = null;
      _activeEventName = null;
      _activeEvent = null;
    });
    _scheduleAutoSave();
  }

  Future<void> _showEventPickerSheet() async {
    final groupId = _activeGroupId;
    if (groupId == null) return;
    FocusManager.instance.primaryFocus?.unfocus();

    final eventProvider = Provider.of<EventProvider>(context, listen: false);
    final events = await eventProvider.fetchEventsForGroup(groupId);
    if (!mounted) return;
    final visible = events.where((e) => !e.isArchived).toList();

    final picked = await showModalBottomSheet<int?>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 8, bottom: 10),
                child: Text(
                  'Tag Event in ${_activeGroupName ?? 'Group'}',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
              ),
              ListTile(
                leading: const CircleAvatar(child: Icon(Icons.group_outlined)),
                title: const Text('General group expense'),
                subtitle: const Text('Not part of a specific event'),
                trailing: _activeEventId == null
                    ? Icon(Icons.check_circle,
                        color: Theme.of(ctx).colorScheme.primary)
                    : null,
                onTap: () => Navigator.pop(ctx, -1),
              ),
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No events in this group yet.'),
                )
              else
                for (final ev in visible)
                  ListTile(
                    leading: CircleAvatar(
                      child: Text(
                        ev.emoji?.isNotEmpty == true ? ev.emoji! : '📅',
                      ),
                    ),
                    title: Text(ev.displayLabel),
                    subtitle: Text(
                      '${ev.members.length} going${ev.isLive ? ' · Live' : (ev.isEnded ? ' · Ended' : '')}',
                    ),
                    trailing: _activeEventId == ev.id
                        ? Icon(Icons.check_circle,
                            color: Theme.of(ctx).colorScheme.primary)
                        : null,
                    onTap: () => Navigator.pop(ctx, ev.id),
                  ),
            ],
          ),
        ),
      ),
    );

    if (!mounted || picked == null) return;
    if (picked == -1) {
      await _clearActiveEvent();
      return;
    }

    var selectedEv = visible.where((e) => e.id == picked).firstOrNull;
    if (selectedEv != null && selectedEv.members.isEmpty) {
      selectedEv = await _resolveEvent(selectedEv.id, groupId) ?? selectedEv;
      if (!mounted) return;
    }
    if (selectedEv != null) {
      final ev = selectedEv;
      _applyEventParticipants(ev);
      setState(() {
        _activeEvent = ev;
        _activeEventId = ev.id;
        _activeEventName = ev.displayLabel;
        if (_totalAmountController.text.isEmpty &&
            ev.currency != null &&
            ev.currency!.isNotEmpty) {
          _currencyCode = ev.currency!;
          _expenseCurrency.setCurrency(_currencyCode);
        }
      });
      _scheduleAutoSave();
    }
  }

  Future<bool> _maybeAddContactToActiveEvent(
      Map<String, dynamic> contact) async {
    final ev = _activeEvent;
    if (ev == null || ev.members.isEmpty) return true;
    final id = (contact['linked_user_id'] ?? contact['id'])?.toString() ?? '';
    if (id.isEmpty || ev.hasMember(id)) return true;

    final name = (contact['name'] ?? 'This person').toString();
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add $name to ${ev.name}?'),
        content: Text(
          '$name is not in "${ev.displayLabel}" yet. Add them to this event, or clear the event tag for this expense?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'clear_event'),
            child: const Text('Clear event'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'add'),
            child: Text('Add to ${ev.name}'),
          ),
        ],
      ),
    );

    if (!mounted || choice == null || choice == 'cancel') return false;
    if (choice == 'clear_event') {
      await _clearActiveEvent();
      return true;
    }

    try {
      final isCustom = contact['is_custom'] == true &&
          (contact['linked_user_id']?.toString().isEmpty ?? true);
      await Provider.of<EventProvider>(context, listen: false).addMemberToEvent(
        eventId: ev.id,
        groupId: ev.groupId,
        memberId: id,
        isCustom: isCustom,
      );
      if (mounted) {
        setState(() {
          _activeEvent = ev.copyWith(
            members: [
              ...ev.members,
              GroupEventMember(
                userId: id,
                isCustom: isCustom,
                fullName: name,
              ),
            ],
          );
        });
      }
      return true;
    } catch (e) {
      if (mounted) {
        _showSaveError('Could not add $name to event: ${friendlyError(e)}');
      }
      return false;
    }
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
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeroDetailsCard(),
                    const SizedBox(height: 14),
                    ContactSelectorSection(
                      searchController: _searchController,
                      searchQuery: _searchQuery,
                      availableContacts: _availableContacts,
                      selectedContacts: _selectedContactsData,
                      activeGroupName: _activeGroupName,
                      activeEventLabel: _activeEvent?.displayLabel ?? _activeEventName,
                      isPersonalMode: _isPersonal,
                      onPersonalModeChanged: (personal) {
                        setState(() {
                          _isPersonal = personal;
                          if (personal) {
                            _selectedContactsData.clear();
                            _activeGroupId = null;
                            _activeGroupName = null;
                            _activeEventId = null;
                            _activeEventName = null;
                            _activeEvent = null;
                            _payerId = 'you';
                            _payerName = 'You';
                            _isMultiplePayers = false;
                            _payerAmounts.clear();
                            _splitType = SplitType.equal;
                          }
                        });
                        _scheduleAutoSave();
                      },
                      onTapEvent:
                          _activeGroupId != null ? _showEventPickerSheet : null,
                      onClearEvent: _clearActiveEvent,
                      onClearGroup: () {
                        setState(() {
                          _activeGroupId = null;
                          _activeGroupName = null;
                          _activeEventId = null;
                          _activeEventName = null;
                          _activeEvent = null;
                        });
                        _scheduleAutoSave();
                      },
                      onContactSelected: (contact) async {
                        if (contact['isEvent'] == true) {
                          final eid = contact['id'] as int?;
                          final gid = contact['group_id'] as int?;
                          final gname =
                              contact['group_name']?.toString() ?? 'Group';
                          if (eid != null && gid != null) {
                            setState(() {
                              _activeGroupId = gid;
                              _activeGroupName = gname;
                              _activeEventId = eid;
                              _activeEventName = contact['name']?.toString();
                              for (final c in List.of(_selectedContactsData)) {
                                _removeSelectedContact(c);
                              }
                            });
                            await _prefillEventMembers(eid, gid);
                          }
                        } else if (contact['isGroup'] == true) {
                          final gid = contact['id'] as int?;
                          final gname = contact['name']?.toString() ?? 'Group';
                          if (gid != null) {
                            await _selectGroupMembers(
                              gid,
                              gname,
                              checkLiveEvent: widget.editingExpense == null,
                            );
                          }
                        } else {
                          final ok = await _maybeAddContactToActiveEvent(contact);
                          if (!ok || !mounted) return;
                          _addSelectedContact(contact);
                        }
                        _scheduleAutoSave();
                      },
                      onContactRemoved: (contact) {
                        if (contact['isEvent'] == true) {
                          _clearActiveEvent();
                        } else {
                          _removeSelectedContact(contact);
                        }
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
                    const SizedBox(height: 14),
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
                      payerSummary: _payerSummaryText,
                      isPersonalMode: _isPersonal,
                      onTapPayer: _showPayerSelectionDialog,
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
                    const SizedBox(height: 14),
                    ReceiptScannerSection(
                      billEntries: _billEntries,
                      inlineRowKey: _inlineRowKey,
                      availableAssignees: _assigneeNames,
                      proportionalExtras: _splitExtrasProportionally,
                      onProportionalExtrasChanged: (val) {
                        setState(() {
                          _splitExtrasProportionally = val;
                          _updateAmountsBasedOnItemAssignments();
                        });
                        _scheduleAutoSave();
                      },
                      onBatchAssign: _billEntries.isNotEmpty
                          ? _showBatchAssignmentOptions
                          : null,
                      onEditItem: _assignItemToContacts,
                      onUpdateItem: _updateBillEntry,
                      onAddEntry: (desc, amt, type) =>
                          _addBillEntry(desc, amt, type),
                      onAddEntryWithAssignees: (desc, amt, type, assigned) =>
                          _addBillEntry(desc, amt, type, assigned),
                      onDeleteItem: _deleteBillEntry,
                      onAssignAllToItem: (index) {
                        if (index < 0 || index >= _billEntries.length) return;
                        setState(() {
                          final item = _billEntries[index];
                          _billEntries[index] = BillEntry(
                            description: item.description,
                            amount: item.amount,
                            assignedTo: _assigneeNames,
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
                    const SizedBox(height: 80),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _categoryIcon(String? category) {
    switch (category) {
      case 'Food & Drinks':
        return Icons.restaurant_outlined;
      case 'Transportation':
        return Icons.directions_car_outlined;
      case 'Entertainment':
        return Icons.movie_outlined;
      case 'Shopping':
        return Icons.shopping_bag_outlined;
      case 'Utilities':
        return Icons.bolt_outlined;
      case 'Rent':
        return Icons.home_outlined;
      default:
        return Icons.category_outlined;
    }
  }

  String _formatShortDate(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final target = DateTime(d.year, d.month, d.day);
    if (target == today) return 'Today';
    if (target == yesterday) return 'Yesterday';
    return DateFormat('MMM d, yyyy').format(d);
  }

  Future<void> _selectCategorySheet() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 8, bottom: 12),
                child: Text(
                  'Select Category',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              for (final cat in _categories)
                ListTile(
                  leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: _selectedCategory == cat
                        ? colorScheme.primaryContainer
                        : colorScheme.surfaceContainerHighest,
                    child: Icon(
                      _categoryIcon(cat),
                      size: 18,
                      color: _selectedCategory == cat
                          ? colorScheme.onPrimaryContainer
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                  title: Text(
                    cat,
                    style: TextStyle(
                      fontWeight: _selectedCategory == cat
                          ? FontWeight.w600
                          : FontWeight.normal,
                    ),
                  ),
                  trailing: _selectedCategory == cat
                      ? Icon(Icons.check_circle, color: colorScheme.primary)
                      : null,
                  onTap: () => Navigator.pop(ctx, cat),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedCategory = picked;
        _categoryManuallySelected = true;
      });
      _scheduleAutoSave();
    }
  }

  Widget _buildHeroDetailsCard() {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Hero Total Amount
            TextFieldTapRegion(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _totalAmountController,
                    focusNode: _totalAmountFocusNode,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Total Amount',
                      hintText: '0.00',
                      prefixIcon: _buildCurrencyPicker(),
                      filled: true,
                      fillColor: colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.4),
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
            const SizedBox(height: 12),

            // Description
            TextFormField(
              controller: _descriptionController,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Description',
                hintText: 'What was this for?',
                prefixIcon: Icon(Icons.description_outlined, size: 20),
                isDense: true,
              ),
              onChanged: (_) {
                if (!_categoryManuallySelected) {
                  setState(() => _guessCategory());
                }
              },
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Please enter a description';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),

            // Compact Date + Category pill row
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _selectDate(context),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.calendar_today_outlined,
                              size: 16, color: colorScheme.onSurfaceVariant),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _formatShortDate(_selectedDate),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: _selectCategorySheet,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _categoryIcon(_selectedCategory),
                            size: 16,
                            color: AppSemanticColors.positive(context),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _selectedCategory ?? 'Category',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Icon(Icons.expand_more,
                              size: 16, color: colorScheme.onSurfaceVariant),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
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
        _selectedDate =
            ExpenseWriteService.combineDateWithTime(picked, _selectedDate);
      });
    }
  }

  Future<void> _scanReceipt() async {
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Scan Receipt',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.camera_alt_outlined),
                title: const Text('Take a photo'),
                onTap: () {
                  Navigator.pop(ctx);
                  _getImageAndProcess(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose from gallery'),
                onTap: () {
                  Navigator.pop(ctx);
                  _getImageAndProcess(ImageSource.gallery);
                },
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      );
    } catch (e) {
      LoggerService.error('Error showing image source sheet', e);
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

    // 2. Pure Dart fallback if native compression is not supported.
    // Skip very large files (>10 MB) so a 50MP camera shot cannot OOM the VM.
    try {
      final bytes = await file.readAsBytes();
      if (bytes.length > 10 * 1024 * 1024) {
        LoggerService.warning(
            'Skipping pure-Dart decode for large image (${bytes.length} bytes)');
        return file;
      }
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
    const actionName = 'camera_picker';
    try {
      final ImagePicker picker = ImagePicker();
      if (source == ImageSource.camera) {
        // Persist draft & critical-action marker before handing control to the
        // external camera app (OxygenOS/Android may kill backgrounded apps).
        await _saveCurrentDraft();
        await CrashReportService.instance.beginCriticalAction(
          actionName,
          meta: {'source': source.name},
        );
      }

      final XFile? pickedFile = await picker.pickImage(
        source: source,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 85,
      );

      if (source == ImageSource.camera) {
        await CrashReportService.instance.endCriticalAction(actionName);
      }

      if (pickedFile == null) return;
      await _processReceiptFile(File(pickedFile.path));
    } catch (e) {
      if (source == ImageSource.camera) {
        await CrashReportService.instance.endCriticalAction(actionName);
      }
      LoggerService.error('Error picking receipt image', e);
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

  Future<void> _processReceiptFile(File file) async {
    try {
      if (mounted) {
        setState(() {
          _isLoading = true;
          _loadingMessage = 'Scanning receipt & extracting items...';
        });
      }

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
      }

      // Extract category from scan result when available, else fall back to
      // keyword matching on the merchant name.
      final scannedCategory = BillService.parseCategory(billResult['category']);
      if (scannedCategory != null && !_categoryManuallySelected) {
        _selectedCategory = scannedCategory.label;
      } else if (merchant != null &&
          merchant.toString().trim().isNotEmpty &&
          !_categoryManuallySelected) {
        _guessCategory();
      }

      // Extract date if available while preserving local time-of-day when the
      // receipt only contains YYYY-MM-DD (avoids 00:00 UTC -> 5:30 AM IST).
      final dateStr = billResult['date']?.toString();
      final parsedDate = BillService.parseReceiptDate(dateStr, _selectedDate);
      if (parsedDate != null) {
        _selectedDate = parsedDate;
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
        _scheduleAutoSave();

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
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            Text(
              'Assign All Items To',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),

            // Assign taxes & discounts to everyone (split proportionally by item %)
            if (_billEntries.any((e) => e.type != BillEntryType.item))
              ListTile(
                leading: const Icon(Icons.percent_rounded),
                title: const Text('Assign taxes & discounts to everyone'),
                subtitle: Text(_splitExtrasProportionally
                    ? 'Each person gets tax/discount matching their item %'
                    : 'Split taxes & discounts equally'),
                onTap: () {
                  final allNames = _assigneeNames;
                  setState(() {
                    for (int i = 0; i < _billEntries.length; i++) {
                      if (_billEntries[i].type != BillEntryType.item) {
                        _billEntries[i] = BillEntry(
                          description: _billEntries[i].description,
                          amount: _billEntries[i].amount,
                          assignedTo: List.from(allNames),
                          type: _billEntries[i].type,
                        );
                      }
                    }
                    _updateAmountsBasedOnItemAssignments();
                  });
                  _scheduleAutoSave();
                  Navigator.pop(context);
                },
              ),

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

    final keys = <String>[
      'you',
      for (final c in _selectedContactsData) c['id'].toString(),
    ];
    final nameToKey = <String, String>{
      'You': 'you',
      for (final c in _selectedContactsData)
        (c['name'] ?? '').toString(): c['id'].toString(),
    };

    final lines = [
      for (final entry in _billEntries)
        BillSplitLine(
          amountCents: Money.toCents(entry.amount),
          isTax: entry.type == BillEntryType.tax,
          isDiscount: entry.type == BillEntryType.discount,
          assigneeKeys: [
            for (final name in entry.assignedTo)
              if (nameToKey[name] != null) nameToKey[name]!,
          ],
        ),
    ];

    final centsByKey = SplitCalculator.allocateBillEntries(
      participantKeys: keys,
      entries: lines,
      proportionalExtras: _splitExtrasProportionally,
    );

    for (final k in keys) {
      _individualAmountControllers[k]?.text =
          Money.fromCents(centsByKey[k] ?? 0).toStringAsFixed(2);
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
  void _addBillEntry(String description, double amount, BillEntryType type,
      [List<String>? assignedTo]) {
    final effectiveAssignees =
        (assignedTo != null && assignedTo.isNotEmpty)
            ? List<String>.from(assignedTo)
            : _assigneeNames;
    setState(() {
      _noItemsExtractedFromScan = false;
      final entry = BillEntry(
        description: description,
        amount: amount,
        assignedTo: effectiveAssignees,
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

  void _updateBillEntry(int index, BillEntry updated) {
    if (index < 0 || index >= _billEntries.length) return;
    setState(() {
      _billEntries[index] = updated;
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
      const snackDuration = Duration(seconds: 3);
      final controller = messenger.showSnackBar(
        SnackBar(
          duration: snackDuration,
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
      Future.delayed(snackDuration, () {
        try {
          controller.close();
        } catch (_) {}
      });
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
      allowSingleParticipant: _isPersonal,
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
    if (!_isPersonal && _selectedContactsData.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
              'Select at least one friend/group, or switch to Personal'),
          action: SnackBarAction(
            label: 'Personal',
            onPressed: () {
              if (mounted) {
                setState(() => _isPersonal = true);
              }
            },
          ),
        ),
      );
      return;
    }

    // Commit any valid pending line-item typed in the inline row so it isn't lost.
    if (_inlineRowKey.currentState?.hasPendingInput == true) {
      _inlineRowKey.currentState!.tryCommitPending();
    }
    if (AmountCalculator.resolveController(_totalAmountController)) {
      _updateSplitAmounts();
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

    // Ensure every participant belongs to the active event (offering an inline
    // "Add X to <Event>?" prompt instead of hitting an RPC rejection).
    if (_activeEvent != null && _activeEvent!.members.isNotEmpty) {
      for (final c in List<Map<String, dynamic>>.from(_selectedContactsData)) {
        if (c['isGroup'] == true) continue;
        final ok = await _maybeAddContactToActiveEvent(c);
        if (!ok) return;
        if (_activeEvent == null) break;
      }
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
      'date': _selectedDate.toUtc().toIso8601String(),
      'group_id': _activeGroupId,
      'event_id': _activeEventId,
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
        BalanceService.instance.invalidate();
        DataCache.instance.invalidate('expenses');
        DataCache.instance.invalidate('overall_balances');
        if (_activeEventId != null && mounted) {
          Provider.of<EventProvider>(context, listen: false)
              .invalidateEvent(_activeEventId!, groupId: _activeGroupId);
        }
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
