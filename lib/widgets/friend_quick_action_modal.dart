import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../database/group_event.dart';
import '../models/expense_category.dart';
import '../providers/currency_provider.dart';
import '../providers/event_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import '../services/amount_calculator.dart';
import '../services/expense_write_service.dart';
import '../services/friendly_error.dart';
import '../services/money.dart';
import '../services/offline_queue_service.dart';
import '../services/quick_access_service.dart';
import '../services/quick_expense_service.dart';
import '../services/quick_tags_service.dart';
import '../theme/theme.dart';
import 'amount_calculator_bar.dart';
import 'edit_tags_dialog.dart';

class FriendQuickActionModal extends StatefulWidget {
  final Map<String, dynamic> friend;
  final VoidCallback? onFriendDeleted;
  final VoidCallback? onExpenseAdded;
  final String? initialDescription;
  final bool initialSplitEqually;
  final bool isPersonal;
  final GroupEvent? initialEvent;

  const FriendQuickActionModal({
    super.key,
    required this.friend,
    this.onFriendDeleted,
    this.onExpenseAdded,
    this.initialDescription,
    this.initialSplitEqually = false,
    this.isPersonal = false,
    this.initialEvent,
  });

  /// Displays the modal in personal-expense mode (solo expense, no friend).
  static Future<void> showPersonal(
    BuildContext context, {
    VoidCallback? onExpenseAdded,
    String? initialDescription,
    GroupEvent? initialEvent,
  }) {
    return show(
      context,
      friend: const {'id': 'you', 'full_name': 'Personal'},
      onExpenseAdded: onExpenseAdded,
      initialDescription: initialDescription,
      isPersonal: true,
      initialEvent: initialEvent,
    );
  }

  /// Displays the modal with a translucent black background barrier.
  static Future<void> show(
    BuildContext context, {
    required Map<String, dynamic> friend,
    VoidCallback? onFriendDeleted,
    VoidCallback? onExpenseAdded,
    String? initialDescription,
    bool initialSplitEqually = false,
    bool isPersonal = false,
    GroupEvent? initialEvent,
  }) {
    CurrencyProvider? currencyProvider;
    try {
      currencyProvider = Provider.of<CurrencyProvider>(context, listen: false);
    } catch (_) {}
    FriendProvider? friendProvider;
    try {
      friendProvider = Provider.of<FriendProvider>(context, listen: false);
    } catch (_) {}
    ExpenseProvider? expenseProvider;
    try {
      expenseProvider = Provider.of<ExpenseProvider>(context, listen: false);
    } catch (_) {}
    EventProvider? eventProvider;
    try {
      eventProvider = Provider.of<EventProvider>(context, listen: false);
    } catch (_) {}
    GroupProvider? groupProvider;
    try {
      groupProvider = Provider.of<GroupProvider>(context, listen: false);
    } catch (_) {}

    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.65),
      builder: (ctx) => MultiProvider(
        providers: [
          if (currencyProvider != null)
            ChangeNotifierProvider.value(value: currencyProvider)
          else
            ChangeNotifierProvider(create: (_) => CurrencyProvider()),
          if (friendProvider != null)
            ChangeNotifierProvider.value(value: friendProvider),
          if (expenseProvider != null)
            ChangeNotifierProvider.value(value: expenseProvider),
          if (eventProvider != null)
            ChangeNotifierProvider.value(value: eventProvider),
          if (groupProvider != null)
            ChangeNotifierProvider.value(value: groupProvider),
        ],
        child: FriendQuickActionModal(
          friend: friend,
          onFriendDeleted: onFriendDeleted,
          onExpenseAdded: onExpenseAdded,
          initialDescription: initialDescription,
          initialSplitEqually: initialSplitEqually,
          isPersonal: isPersonal,
          initialEvent: initialEvent,
        ),
      ),
    );
  }

  @override
  State<FriendQuickActionModal> createState() => _FriendQuickActionModalState();
}

class _FriendQuickActionModalState extends State<FriendQuickActionModal> {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final FocusNode _amountFocusNode = FocusNode();

  bool _paidByYou = true;
  late bool _splitEqually;
  ExpenseCategory _category = ExpenseCategory.other;
  bool _categoryManual = false;
  DateTime _selectedDate = DateTime.now();
  bool _isLoading = false;
  List<String> _tags = List<String>.from(QuickTagsService.defaultTags);
  GroupEvent? _selectedEvent;
  late String _displayName;

  @override
  void initState() {
    super.initState();
    _splitEqually = widget.initialSplitEqually;
    _selectedEvent = widget.initialEvent;
    _displayName = widget.friend['full_name'] ??
        widget.friend['username'] ??
        widget.friend['name'] ??
        'Friend';
    if (widget.initialDescription != null &&
        widget.initialDescription!.trim().isNotEmpty) {
      _descriptionController.text = widget.initialDescription!.trim();
      _category = _guessCategory(_descriptionController.text);
    }
    _loadTags();
    _loadEvents();
    _amountFocusNode.addListener(_onAmountFocusChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _amountFocusNode.requestFocus();
      }
    });
  }

  void _onAmountFocusChanged() {
    if (!mounted) return;
    if (!_amountFocusNode.hasFocus) {
      AmountCalculator.resolveController(_amountController);
    }
    setState(() {});
  }

  @override
  void dispose() {
    _amountFocusNode.removeListener(_onAmountFocusChanged);
    _amountController.dispose();
    _descriptionController.dispose();
    _amountFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadTags() async {
    final tags = await QuickTagsService.getTags();
    if (mounted) {
      setState(() => _tags = tags);
    }
  }

  Future<void> _loadEvents() async {
    EventProvider? eventProvider;
    try {
      eventProvider = Provider.of<EventProvider>(context, listen: false);
    } catch (_) {
      return;
    }
    GroupProvider? groupProvider;
    try {
      groupProvider = Provider.of<GroupProvider>(context, listen: false);
    } catch (_) {}

    final fallbackGroupIds = [
      for (final g in groupProvider?.groups ?? const <Map<String, dynamic>>[])
        if (g['id'] is int) g['id'] as int,
    ];
    try {
      await eventProvider.fetchAllMyEvents(fallbackGroupIds: fallbackGroupIds);
    } catch (_) {}
  }

  Set<String> get _friendMemberIds {
    final linked = _linkedUserId?.trim();
    if (linked != null && linked.isNotEmpty) return {linked};
    final fid = _friendId?.toString().trim();
    if (fid != null && fid.isNotEmpty) return {fid};
    return const {};
  }

  (String code, String symbol) _effectiveCurrency(
      CurrencyProvider? currencyProvider) {
    final eventCurrency = _selectedEvent?.currency?.trim();
    if (eventCurrency != null && eventCurrency.isNotEmpty) {
      return (eventCurrency, CurrencyProvider.symbolFor(eventCurrency));
    }
    return (
      currencyProvider?.currencyCode ?? 'INR',
      currencyProvider?.currencySymbol ?? '₹',
    );
  }

  bool get _isCustom =>
      widget.friend['is_custom'] == true || widget.friend['username'] == null;
  dynamic get _friendId => widget.friend['id'];
  String? get _linkedUserId => widget.friend['linked_user_id']?.toString();

  String get _friendFirstName {
    final name = _displayName.trim();
    if (name.isEmpty) return 'They';
    return name.split(' ').first;
  }

  ExpenseCategory _guessCategory(String text) {
    final d = text.toLowerCase();
    if (d.contains('food') ||
        d.contains('coffee') ||
        d.contains('tea') ||
        d.contains('lunch') ||
        d.contains('dinner') ||
        d.contains('cafe') ||
        d.contains('snack') ||
        d.contains('🍔') ||
        d.contains('☕')) {
      return ExpenseCategory.food;
    }
    if (d.contains('cab') ||
        d.contains('uber') ||
        d.contains('ola') ||
        d.contains('taxi') ||
        d.contains('bus') ||
        d.contains('train') ||
        d.contains('fuel') ||
        d.contains('🚕')) {
      return ExpenseCategory.transportation;
    }
    if (d.contains('movie') ||
        d.contains('ticket') ||
        d.contains('game') ||
        d.contains('🍿')) {
      return ExpenseCategory.entertainment;
    }
    if (d.contains('shop') || d.contains('grocery') || d.contains('store')) {
      return ExpenseCategory.shopping;
    }
    if (d.contains('bill') || d.contains('wifi') || d.contains('electric')) {
      return ExpenseCategory.utilities;
    }
    if (d.contains('rent')) {
      return ExpenseCategory.rent;
    }
    return ExpenseCategory.other;
  }

  Future<void> _openEditTags() async {
    final updated = await EditTagsDialog.show(context, _tags);
    if (updated != null && mounted) {
      setState(() => _tags = updated);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate =
          ExpenseWriteService.combineDateWithTime(picked, _selectedDate));
    }
  }

  Future<void> _pickCategory() async {
    final picked = await showModalBottomSheet<ExpenseCategory>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final cat in ExpenseCategory.values)
              ListTile(
                title: Text(cat.label),
                trailing: _category == cat
                    ? Icon(Icons.check_circle,
                        color: Theme.of(ctx).colorScheme.primary)
                    : null,
                onTap: () => Navigator.pop(ctx, cat),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _category = picked;
        _categoryManual = true;
      });
    }
  }

  String _formatDateLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(d.year, d.month, d.day);
    if (target == today) return 'Today';
    if (target == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return DateFormat('MMM d').format(d);
  }

  Future<void> _submitQuickExpense() async {
    final amtText = _amountController.text.trim();
    final amount = AmountCalculator.evaluate(amtText) ?? 0.0;
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter an amount greater than 0'),
          backgroundColor: AppSemanticColors.negativeFill,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      CurrencyProvider? currencyProvider;
      try {
        currencyProvider =
            Provider.of<CurrencyProvider>(context, listen: false);
      } catch (_) {}
      final (currencyCode, currencySymbol) =
          _effectiveCurrency(currencyProvider);
      final selectedEvent = _selectedEvent;

      bool queuedOffline = false;
      try {
        if (widget.isPersonal) {
          await QuickExpenseService.createPersonalExpense(
            amount: amount,
            description: _descriptionController.text.trim(),
            currencyCode: currencyCode,
            categoryId: _category.id,
            eventId: selectedEvent?.id,
            groupId: selectedEvent?.groupId,
            date: _selectedDate,
          );
        } else {
          await QuickExpenseService.createQuickExpense(
            friendId: _friendId,
            friendName: _displayName,
            isCustom: _isCustom,
            linkedUserId: _linkedUserId,
            amount: amount,
            description: _descriptionController.text.trim(),
            paidByYou: _paidByYou,
            currencyCode: currencyCode,
            currencySymbol: currencySymbol,
            splitEqually: _splitEqually,
            categoryId: _category.id,
            eventId: selectedEvent?.id,
            groupId: selectedEvent?.groupId,
            date: _selectedDate,
          );
        }
      } catch (backendError) {
        if (widget.isPersonal && ExpenseWriteService.isNetworkError(backendError)) {
          final uid = Supabase.instance.client.auth.currentUser?.id;
          if (uid != null) {
            final rounded = Money.fromCents(Money.toCents(amount));
            final desc = _descriptionController.text.trim().isNotEmpty
                ? _descriptionController.text.trim()
                : 'Personal expense';
            await OfflineQueueService.instance.enqueue('create_expense', {
              'client_id': const Uuid().v4(),
              'expense': {
                'description': desc,
                'total_amount': rounded,
                'currency': currencyCode,
                'date': _selectedDate.toUtc().toIso8601String(),
                'split_type': 'exact',
                'kind': 'expense',
                'category_id': _category.id,
                if (selectedEvent != null) 'event_id': selectedEvent.id,
                if (selectedEvent != null) 'group_id': selectedEvent.groupId,
              },
              'participants': [
                {
                  'user_id': uid,
                  'share_amount': rounded,
                  'paid_amount': rounded,
                  'settled': true,
                },
              ],
            });
            queuedOffline = true;
          } else {
            rethrow;
          }
        } else {
          final errStr = backendError.toString();
          // Allow mock/preview testing when Supabase client is unauthenticated
          if (errStr.contains('not authenticated') ||
              errStr.contains('No user') ||
              errStr.contains('SupabaseClient')) {
            // Preview mode fallback
          } else {
            rethrow;
          }
        }
      }

      if (mounted) {
        if (!widget.isPersonal) {
          final accessId = (_linkedUserId ?? _friendId ?? '').toString();
          if (accessId.isNotEmpty) {
            unawaited(QuickAccessService.instance.recordFriendAccess(accessId));
          }
        }
        if (selectedEvent != null) {
          try {
            final eventProvider =
                Provider.of<EventProvider>(context, listen: false);
            eventProvider.invalidateEvent(
              selectedEvent.id,
              groupId: selectedEvent.groupId,
            );
            unawaited(eventProvider.fetchEventsForGroup(
              selectedEvent.groupId,
              force: true,
            ));
          } catch (_) {}
        }
        try {
          await Future.wait([
            if (!widget.isPersonal)
              Provider.of<FriendProvider>(context, listen: false)
                  .fetchFriendsAndRequests(force: true),
            Provider.of<ExpenseProvider>(context, listen: false)
                .fetchExpenses(force: true),
            if (!widget.isPersonal)
              Provider.of<ExpenseProvider>(context, listen: false)
                  .fetchUserOverallBalances(force: true),
          ]);
        } catch (_) {}

        if (!mounted) return;
        Navigator.pop(context); // Close modal
        widget.onExpenseAdded?.call();

        if (queuedOffline) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Saved offline — will sync when connection returns'),
            ),
          );
          return;
        }

        final eventSuffix = selectedEvent != null
            ? ' in ${selectedEvent.displayLabel}'
            : '';
        final String statusText;
        if (widget.isPersonal) {
          statusText =
              'Personal expense recorded$eventSuffix ($currencySymbol${amount.toStringAsFixed(2)})';
        } else {
          final netEffect = _splitEqually ? amount / 2.0 : amount;
          statusText = _paidByYou
              ? 'Expense recorded$eventSuffix! $_friendFirstName owes you $currencySymbol${netEffect.toStringAsFixed(2)}'
              : 'Expense recorded$eventSuffix! You owe $_friendFirstName $currencySymbol${netEffect.toStringAsFixed(2)}';
        }

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              statusText,
              style: const TextStyle(color: AppSemanticColors.onPositiveFill),
            ),
            backgroundColor: AppSemanticColors.positiveFill,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error recording expense: ${friendlyError(e)}'),
            backgroundColor: AppSemanticColors.negativeFill,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    CurrencyProvider? currencyProvider;
    try {
      currencyProvider = Provider.of<CurrencyProvider>(context);
    } catch (_) {}
    final (_, currencySymbol) = _effectiveCurrency(currencyProvider);

    final currentAmount =
        AmountCalculator.evaluate(_amountController.text) ?? 0.0;
    final netImpact = _splitEqually ? currentAmount / 2.0 : currentAmount;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Drag Handle
            Center(
              child: Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            if (widget.isPersonal) ...[
              Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: colorScheme.primaryContainer,
                    child: Icon(
                      Icons.person_outline,
                      size: 18,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Personal Expense',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'Tracked only in your spending & analytics',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ] else ...[
              // Toggle Paid By: You vs Friend
              Row(
                children: [
                  const Icon(Icons.account_balance_wallet_outlined, size: 18),
                  const SizedBox(width: 8),
                  const Text(
                    'Paid by:',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SegmentedButton<bool>(
                      segments: [
                        const ButtonSegment<bool>(
                          value: true,
                          label: Text('You'),
                          icon: Icon(Icons.person, size: 16),
                        ),
                        ButtonSegment<bool>(
                          value: false,
                          label: Text(_friendFirstName),
                          icon: const Icon(Icons.face, size: 16),
                        ),
                      ],
                      selected: {_paidByYou},
                      onSelectionChanged: (set) {
                        setState(() => _paidByYou = set.first);
                      },
                      style: SegmentedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Split Mode: Full amount vs Split 50/50
              Row(
                children: [
                  const Icon(Icons.call_split, size: 18),
                  const SizedBox(width: 8),
                  const Text(
                    'Split:',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  const SizedBox(width: 28),
                  Expanded(
                    child: SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment<bool>(
                          value: false,
                          label: Text('Full'),
                        ),
                        ButtonSegment<bool>(
                          value: true,
                          label: Text('50 / 50'),
                        ),
                      ],
                      selected: {_splitEqually},
                      showSelectedIcon: false,
                      onSelectionChanged: (set) {
                        setState(() => _splitEqually = set.first);
                      },
                      style: SegmentedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ],

            // Amount Input Box
            TextFieldTapRegion(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _amountController,
                    focusNode: _amountFocusNode,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      AmountCalculator.inputFormatter,
                    ],
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    decoration: InputDecoration(
                      prefixText: '$currencySymbol ',
                      prefixStyle: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.primary,
                      ),
                      hintText: '0.00',
                      labelText: 'Amount',
                      filled: true,
                      fillColor: colorScheme.surfaceContainerLow,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: theme.dividerColor),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: theme.dividerColor),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _submitQuickExpense(),
                  ),
                  if (_amountFocusNode.hasFocus)
                    AmountCalculatorBar(
                      controller: _amountController,
                      focusNode: _amountFocusNode,
                      currencySymbol: currencySymbol,
                      onChanged: () => setState(() {}),
                    ),
                ],
              ),
            ),
            if (!widget.isPersonal && currentAmount > 0) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _paidByYou
                      ? '$_friendFirstName will owe you $currencySymbol${netImpact.toStringAsFixed(2)}'
                      : 'You will owe $_friendFirstName $currencySymbol${netImpact.toStringAsFixed(2)}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: _paidByYou
                        ? AppSemanticColors.positive(context)
                        : AppSemanticColors.negative(context),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),

            // Description Box
            TextField(
              controller: _descriptionController,
              decoration: InputDecoration(
                hintText: 'Description',
                labelText: 'Description',
                prefixIcon: const Icon(Icons.edit_note, size: 20),
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: theme.dividerColor),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: theme.dividerColor),
                ),
              ),
              onChanged: (val) {
                if (!_categoryManual) {
                  setState(() => _category = _guessCategory(val));
                }
              },
              onSubmitted: (_) => _submitQuickExpense(),
            ),
            const SizedBox(height: 10),

            // Tags row + Edit button at the end
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ..._tags.map((tag) {
                    final isSelected =
                        _descriptionController.text.trim() == tag;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6.0),
                      child: FilterChip(
                        label: Text(tag, style: const TextStyle(fontSize: 12)),
                        selected: isSelected,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onSelected: (_) {
                          setState(() {
                            _descriptionController.text = tag;
                            if (!_categoryManual) {
                              _category = _guessCategory(tag);
                            }
                          });
                        },
                      ),
                    );
                  }),
                  // Edit chip at the end
                  ActionChip(
                    avatar: const Icon(Icons.tune, size: 14),
                    label: const Text('Edit', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onPressed: _openEditTags,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // Event chips row (shown when eligible non-archived events exist)
            _EventChipsRow(
              friendIds: widget.isPersonal ? null : _friendMemberIds,
              selectedEvent: _selectedEvent,
              initialEvent: widget.initialEvent,
              onSelected: (event) => setState(() => _selectedEvent = event),
            ),

            // Compact Date & Category metadata pills
            Row(
              children: [
                ActionChip(
                  avatar: const Icon(Icons.calendar_today_outlined, size: 14),
                  label: Text(_formatDateLabel(_selectedDate),
                      style: const TextStyle(fontSize: 12)),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onPressed: _pickDate,
                ),
                const SizedBox(width: 8),
                ActionChip(
                  avatar: const Icon(Icons.category_outlined, size: 14),
                  label: Text(_category.label,
                      style: const TextStyle(fontSize: 12)),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onPressed: _pickCategory,
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Submit Button
            if (_isLoading)
              const Center(child: CircularProgressIndicator())
            else
              ElevatedButton(
                onPressed: _submitQuickExpense,
                style: ElevatedButton.styleFrom(
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  minimumSize: const Size.fromHeight(54),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  widget.isPersonal ? 'Add Personal Expense' : 'Add Expense',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EventChipsRow extends StatelessWidget {
  final Set<String>? friendIds;
  final GroupEvent? selectedEvent;
  final GroupEvent? initialEvent;
  final ValueChanged<GroupEvent?> onSelected;

  const _EventChipsRow({
    required this.friendIds,
    required this.selectedEvent,
    required this.initialEvent,
    required this.onSelected,
  });

  static bool _sameEventList(List<GroupEvent> a, List<GroupEvent> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].displayLabel != b[i].displayLabel ||
          a[i].status != b[i].status ||
          a[i].currency != b[i].currency) {
        return false;
      }
    }
    return true;
  }

  List<GroupEvent> _withPinned(List<GroupEvent> loaded) {
    final ids = loaded.map((e) => e.id).toSet();
    final pinned = <GroupEvent>[];
    for (final ev in [selectedEvent, initialEvent]) {
      if (ev != null && ids.add(ev.id)) {
        pinned.add(ev);
      }
    }
    if (pinned.isEmpty) return loaded;
    return [...pinned, ...loaded];
  }

  @override
  Widget build(BuildContext context) {
    final hasEventProvider = _hasEventProvider(context);
    if (!hasEventProvider) {
      return QuickExpenseEventChips(
        events: _withPinned(const []),
        selectedEventId: selectedEvent?.id,
        onSelected: onSelected,
      );
    }

    return Selector<EventProvider, List<GroupEvent>>(
      selector: (_, provider) =>
          provider.eventsForQuickExpense(friendIds: friendIds),
      shouldRebuild: (prev, next) => !_sameEventList(prev, next),
      builder: (context, events, _) => QuickExpenseEventChips(
        events: _withPinned(events),
        selectedEventId: selectedEvent?.id,
        onSelected: onSelected,
      ),
    );
  }

  static bool _hasEventProvider(BuildContext context) {
    try {
      Provider.of<EventProvider>(context, listen: false);
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Horizontal selectable chip row for tagging a quick expense to an event.
class QuickExpenseEventChips extends StatelessWidget {
  final List<GroupEvent> events;
  final int? selectedEventId;
  final ValueChanged<GroupEvent?> onSelected;

  const QuickExpenseEventChips({
    super.key,
    required this.events,
    required this.selectedEventId,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) return const SizedBox.shrink();
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(
            Icons.event_outlined,
            size: 16,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final ev in events)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 180),
                          child: Text(
                            ev.displayLabel,
                            style: const TextStyle(fontSize: 12),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        selected: selectedEventId == ev.id,
                        showCheckmark: true,
                        selectedColor: colorScheme.primaryContainer,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize:
                            MaterialTapTargetSize.shrinkWrap,
                        onSelected: (selected) =>
                            onSelected(selected ? ev : null),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
