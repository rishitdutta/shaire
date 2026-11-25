import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../providers/currency_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/friend_provider.dart';
import '../database/expense.dart';
import '../database/notifications.dart' as app_notif;
import '../database/notifications.dart' as app_notif;
import '../database/payment.dart';
import '../services/custom_friend_balance_service.dart';
import '../theme/theme.dart';
import '../widgets/loading_spinner.dart';
import '../widgets/link_friend_dialog.dart';
import '../widgets/friend_quick_action_modal.dart';
import 'add_expense_screen.dart';
import 'expense_details_screen.dart';

class FriendDetailsScreen extends StatefulWidget {
  final dynamic friendId;
  const FriendDetailsScreen({super.key, required this.friendId});

  @override
  State<FriendDetailsScreen> createState() => _FriendDetailsScreenState();
}

class _FriendDetailsScreenState extends State<FriendDetailsScreen>
    with SingleTickerProviderStateMixin {
  bool _loading = true, _error = false;
  bool _selectionMode = false;
  final Set<int> _selectedExpenseIds = {};
  String? _errorMsg;

  Map<String, dynamic>? _friendProfile;
  final List<Map<String, dynamic>> _expenses = [];
  final List<Map<String, dynamic>> _payments = [];
  double _youOwe = 0.0;
  double _youAreOwed = 0.0;
  double _netBalance = 0.0;

  late TabController _tabController;
  String? _currentUserId;
  late ExpenseProvider _expenseProvider;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    _currentUserId = friendProvider.currentUserId;
    _expenseProvider = Provider.of<ExpenseProvider>(context, listen: false);
    _expenseProvider.addListener(_onExpensesChanged);
    _loadFriendDetails();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _expenseProvider.removeListener(_onExpensesChanged);
    super.dispose();
  }

  DateTime? _lastDetailsLoad;

  void _onExpensesChanged() {
    if (mounted) {
      // Realtime/provider refreshes can fire in bursts; 4 s is plenty for
      // the row list to catch up, and explicit actions pass force.
      final now = DateTime.now();
      if (_lastDetailsLoad != null &&
          now.difference(_lastDetailsLoad!) < const Duration(seconds: 4)) {
        return;
      }
      _loadFriendDetails();
    }
  }

  Future<void> _loadFriendDetails() async {
    _lastDetailsLoad = DateTime.now();
    setState(() => _loading = true);
    try {
      final friendProvider =
          Provider.of<FriendProvider>(context, listen: false);
      final data =
          await friendProvider.fetchFriendDetailsAndSharedData(widget.friendId);

      if (!mounted) return;
      setState(() {
        _friendProfile = data['profile'];
        _expenses.clear();
        _expenses.addAll(data['expenses']);
        _payments.clear();
        _payments.addAll(data['payments']);
        _netBalance = data['netBalance'] ?? 0.0;
        _youAreOwed = data['youAreOwed'] ?? 0.0;
        _youOwe = data['youOwe'] ?? 0.0;
        _error = false;
        _errorMsg = null;
      });
    } catch (e) {
      _error = true;
      _errorMsg = e.toString();
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  bool get _isCustomFriend =>
      _friendProfile?['is_custom'] == true ||
      _friendProfile?['username'] == null;
  bool get _isLinked => _friendProfile?['linked_user_id'] != null;

  Future<void> _linkAccount() async {
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    final fid = widget.friendId.toString();
    final fname = _friendProfile?['full_name'] ?? 'Friend';
    final success = await LinkFriendDialog.show(
      context,
      friendProvider: friendProvider,
      customFriendId: fid,
      friendName: fname,
    );
    if (success == true && mounted) {
      await _loadFriendDetails();
    }
  }

  Future<void> _deleteFriend() async {
    final fname = _friendProfile?['full_name'] ?? 'Friend';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Friend'),
        content: Text(
          'Are you sure you want to delete $fname? All shared balances and local history for this friend will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      setState(() => _loading = true);
      try {
        final friendProvider =
            Provider.of<FriendProvider>(context, listen: false);
        final fid = widget.friendId.toString();
        await friendProvider.deleteCustomFriend(fid);
        await CustomFriendBalanceService.clearFriendData(fid);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('$fname removed')),
          );
          Navigator.pop(context, true);
        }
      } catch (e) {
        if (mounted) {
          setState(() => _loading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to delete friend: $e'),
              backgroundColor: AppSemanticColors.negativeFill,
            ),
          );
        }
      }
    }
  }

  void _navigateToAddExpense() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddExpenseScreen(
          friendId: widget.friendId,
          friendName:
              _friendProfile?['full_name'] ?? _friendProfile?['username'],
        ),
      ),
    ).then((_) => _loadFriendDetails());
  }

  void _openQuickExpense() {
    if (_friendProfile == null) return;
    final friendData = {
      'id': widget.friendId,
      'full_name': _friendProfile?['full_name'],
      'username': _friendProfile?['username'],
      'is_custom': _isCustomFriend,
      'linked_user_id': _friendProfile?['linked_user_id'],
    };
    FriendQuickActionModal.show(
      context,
      friend: friendData,
      onExpenseAdded: () {
        Provider.of<ExpenseProvider>(context, listen: false)
          ..fetchExpenses(force: true)
          ..fetchUserOverallBalances(force: true);
        _loadFriendDetails();
      },
      onFriendDeleted: () {
        Navigator.pop(context);
      },
    );
  }

  Future<void> _openExpenseDetails(Map<String, dynamic> exp) async {
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final expId = exp['id'];
    Expense? fullExpense;
    if (expId != null && expId is int && expId > 0) {
      fullExpense = await _expenseProvider.fetchExpenseById(expId);
    }
    fullExpense ??= Expense(
      id: (expId is int) ? expId : 0,
      description: exp['description'] ?? 'Expense',
      totalAmount: (exp['amount'] as num?)?.toDouble() ?? 0.0,
      currency: currencyProvider.currencyCode,
      date: exp['date'] is DateTime ? exp['date'] : DateTime.now(),
      createdBy: '',
      splitType: 'equal',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ExpenseDetailsScreen(expense: fullExpense!),
      ),
    );
  }

  Future<void> _confirmDeleteExpense(Map<String, dynamic> exp) async {
    final rawId = exp['expense_id'] ?? exp['id'];
    final int? expId =
        rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
    if (expId == null || expId <= 0) return;

    final desc = (exp['description'] ?? 'this expense').toString();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Expense'),
        content: Text(
            'Delete "$desc"? This will remove it from all balances.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppSemanticColors.negativeFill,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _loading = true);
    final expProvider = Provider.of<ExpenseProvider>(context, listen: false);
    final ok = await expProvider.deleteExpense(expId);
    if (ok && mounted) {
      await expProvider.fetchUserOverallBalances(force: true);
      if (mounted) {
        await Provider.of<FriendProvider>(context, listen: false)
            .fetchFriendsAndRequests(force: true);
      }
      await _loadFriendDetails();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Expense deleted')),
        );
      }
    } else if (mounted) {
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete expense')),
      );
    }
  }

  int? _extractExpenseId(Map<String, dynamic> exp) {
    final rawId = exp['expense_id'] ?? exp['id'];
    return rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
  }

  void _enterSelectionMode(int initialId) {
    setState(() {
      _selectionMode = true;
      _selectedExpenseIds.add(initialId);
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedExpenseIds.clear();
    });
  }

  void _toggleSelectAll() {
    final allIds = _expenses
        .where((e) => e['is_settlement'] != true)
        .map(_extractExpenseId)
        .whereType<int>()
        .where((id) => id > 0)
        .toSet();
    setState(() {
      if (allIds.isNotEmpty && allIds.every(_selectedExpenseIds.contains)) {
        _selectedExpenseIds.removeAll(allIds);
      } else {
        _selectedExpenseIds.addAll(allIds);
      }
    });
  }

  Future<void> _confirmDeleteSelected() async {
    if (_selectedExpenseIds.isEmpty) return;
    final count = _selectedExpenseIds.length;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $count Expense${count == 1 ? '' : 's'}'),
        content: Text(
            'Delete $count selected expense${count == 1 ? '' : 's'}? This will remove them from all balances.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppSemanticColors.negativeFill,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _loading = true);
    final expProvider = Provider.of<ExpenseProvider>(context, listen: false);
    final deletedCount =
        await expProvider.deleteExpenses(_selectedExpenseIds.toList());
    if (!mounted) return;
    _exitSelectionMode();
    if (deletedCount > 0) {
      await expProvider.fetchUserOverallBalances(force: true);
      if (mounted) {
        await Provider.of<FriendProvider>(context, listen: false)
            .fetchFriendsAndRequests(force: true);
      }
      await _loadFriendDetails();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Deleted $deletedCount expense${deletedCount == 1 ? '' : 's'}')),
        );
      }
    } else {
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Could not delete selected expenses (permission denied or RLS blocked).'),
        ),
      );
    }
  }

  void _showExpenseContextMenu(Map<String, dynamic> exp) {
    final expId = _extractExpenseId(exp);
    if (expId == null || expId <= 0) return;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                (exp['description'] ?? 'Expense').toString(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.check_box_outlined),
              title: const Text('Select'),
              onTap: () {
                Navigator.pop(ctx);
                _enterSelectionMode(expId);
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline,
                  color: AppSemanticColors.negative(context)),
              title: Text(
                'Delete',
                style: TextStyle(color: AppSemanticColors.negative(context)),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDeleteExpense(exp);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _sendReminder() async {
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final recipientId =
        (_friendProfile?['linked_user_id'] ?? widget.friendId).toString();
    final formatted = currencyProvider.format(_youAreOwed);
    final res = await app_notif.NotificationService().sendSettlementReminder(
      toUserId: recipientId,
      amountOwed: _youAreOwed,
      formattedAmount: formatted,
    );
    if (!mounted) return;
    if (res.sent) {
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Reminder sent for $formatted')),
      );
    } else if (res.cooldownRemaining != null) {
      final hrs = res.cooldownRemaining!.inHours;
      final mins = res.cooldownRemaining!.inMinutes.remainder(60);
      final waitText = hrs > 0 ? '${hrs}h ${mins}m' : '${mins}m';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Already reminded today — you can send another in $waitText'),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text(res.errorMessage ?? 'Could not send reminder right now')),
      );
    }
  }

  Future<void> _settleUp() async {
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final friendName =
        _friendProfile?['full_name'] ?? _friendProfile?['username'] ?? 'friend';

    final record = await showDialog<SettlementRecord>(
      context: context,
      builder: (ctx) => SettleUpDialog(
        youOwe: _youOwe,
        youAreOwed: _youAreOwed,
        friendName: friendName,
        currencySymbol: currencyProvider.currencySymbol,
      ),
    );
    if (record == null || record.amount <= 0 || !mounted) return;

    setState(() => _loading = true);
    try {
      if (_isCustomFriend && !_isLinked) {
        // Local-only friend: adjust the tracked balance AND leave a visible
        // "settlement" entry in the history — previously nothing showed.
        await CustomFriendBalanceService.recordSettlement(
          customFriendId: widget.friendId.toString(),
          friendName: friendName,
          amount: record.amount,
          youPaid: record.youPaid,
          note: record.note,
        );
      } else {
        final fromId =
            record.youPaid ? _currentUserId! : widget.friendId.toString();
        final toId =
            record.youPaid ? widget.friendId.toString() : _currentUserId!;

        // 1. Record settlement as an expense + participants so it appears
        //    in all expense lists, supports delete/multi-select, and stays in
        //    sync across Home, Friend, and Group screens.
        final now = DateTime.now().toIso8601String();
        final client = Supabase.instance.client;
        final noteSuffix =
            (record.note != null && record.note!.trim().isNotEmpty)
                ? ' (${record.note!.trim()})'
                : '';
        final desc = record.youPaid
            ? 'Settlement — You paid $friendName$noteSuffix'
            : 'Settlement — $friendName paid you$noteSuffix';
        final expRow = await client
            .from('expenses')
            .insert({
              'description': desc,
              'total_amount': record.amount,
              'currency': currencyProvider.currencyCode,
              'date': now,
              'created_by': _currentUserId!,
              'split_type': 'settlement',
              'category_id': 7,
              'created_at': now,
              'updated_at': now,
            })
            .select('id')
            .single();
        final expId = expRow['id'] as int;
        await client.from('expense_participants').insert([
          {
            'expense_id': expId,
            'user_id': fromId,
            'share_amount': 0.0,
            'paid_amount': record.amount,
            'settled': true,
          },
          {
            'expense_id': expId,
            'user_id': toId,
            'share_amount': record.amount,
            'paid_amount': 0.0,
            'settled': true,
          },
        ]);
        final actorName =
            app_notif.NotificationService.currentUserDisplayName(client);
        final recipientId = widget.friendId.toString();
        await app_notif.NotificationService().notifyUsersBatch(
          recipientUserIds: [recipientId],
          type: 'payment_recorded',
          relatedEntityId: expId,
          relatedEntityType: 'expense',
          contentBuilder: (_) =>
              '$actorName recorded a settlement of ${currencyProvider.format(record.amount)}',
        );


      }

      // Keep the friends list rows and home screen balance in sync.
      if (mounted) {
        try {
          await Provider.of<FriendProvider>(context, listen: false)
              .fetchFriendsAndRequests(force: true);
        } catch (_) {}
        if (mounted) {
          try {
            await Provider.of<ExpenseProvider>(context, listen: false)
                .fetchUserOverallBalances(force: true);
          } catch (_) {}
        }
      }

      HapticFeedback.mediumImpact();
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      final amountText = currencyProvider.format(record.amount);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppSemanticColors.positiveFill,
          content: Text(
            record.youPaid
                ? 'Recorded: you paid $amountText to $friendName'
                : 'Recorded: $friendName paid you $amountText',
            style: const TextStyle(color: AppSemanticColors.onPositiveFill),
          ),
        ),
      );
      await _loadFriendDetails();
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppSemanticColors.negativeFill,
          content: Text(
              'Could not record the payment. Check your connection and try again. ($e)'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final primaryColor = colorScheme.primary;
    final onPrimaryColor = colorScheme.onPrimary;
    final currencyProvider = Provider.of<CurrencyProvider>(context);

    if (_loading && _friendProfile == null) {
      return const Scaffold(
        body: LoadingSpinner(
          initialMessage: 'Loading friend details...',
          wakeUpMessage: 'Please wait as the backend wakes up...',
        ),
      );
    }

    if (_error) {
      return Scaffold(
        appBar: AppBar(title: const Text('Friend Details')),
        body: Center(child: Text('Error: $_errorMsg')),
      );
    }

    final friendName =
        _friendProfile?['full_name'] ?? _friendProfile?['username'] ?? 'Friend';

    return PopScope(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectionMode) {
          _exitSelectionMode();
        }
      },
      child: Scaffold(
      appBar: _selectionMode
          ? AppBar(
              backgroundColor: primaryColor,
              foregroundColor: onPrimaryColor,
              iconTheme: IconThemeData(color: onPrimaryColor),
              titleTextStyle:
                  theme.textTheme.titleLarge?.copyWith(color: onPrimaryColor),
              leading: IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Cancel selection',
                onPressed: _exitSelectionMode,
              ),
              title: Text('${_selectedExpenseIds.length} selected'),
              actions: [
                IconButton(
                  icon: const Icon(Icons.select_all),
                  tooltip: 'Select all',
                  onPressed: _toggleSelectAll,
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Delete selected',
                  onPressed: _selectedExpenseIds.isEmpty
                      ? null
                      : _confirmDeleteSelected,
                ),
              ],
            )
          : AppBar(
        backgroundColor: primaryColor,
        foregroundColor: onPrimaryColor,
        iconTheme: IconThemeData(color: onPrimaryColor),
        titleTextStyle:
            theme.textTheme.titleLarge?.copyWith(color: onPrimaryColor),
        title: Text(friendName),
        actions: [
          IconButton(
            icon: const Icon(Icons.receipt_long_outlined),
            tooltip: 'Full Expense / Receipt Scan',
            onPressed: _navigateToAddExpense,
          ),
          if (_isCustomFriend && !_isLinked)
            IconButton(
              icon: const Icon(Icons.link),
              tooltip: 'Link Account',
              onPressed: _linkAccount,
            ),
          if (_isCustomFriend)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete Friend',
              onPressed: _deleteFriend,
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: onPrimaryColor,
          dividerColor: onPrimaryColor,
          labelColor: onPrimaryColor,
          unselectedLabelColor: onPrimaryColor.withAlpha((0.7 * 255).round()),
          tabs: const [
            Tab(text: 'EXPENSES'),
            Tab(text: 'SUMMARY'),
          ],
        ),
      ),
      body: Column(
        children: [
          // Balance summary card
          Card(
            margin: const EdgeInsets.all(16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _netBalance >= 0 ? 'You are owed' : 'You owe',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        currencyProvider.format(_netBalance.abs()),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: _netBalance >= 0
                              ? AppSemanticColors.positive(context)
                              : AppSemanticColors.negative(context),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      ElevatedButton.icon(
                        onPressed: _openQuickExpense,
                        icon: const Icon(Icons.bolt, size: 18),
                        label: const Text('Quick Expense'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primaryColor,
                          foregroundColor: onPrimaryColor,
                        ),
                      ),
                      if (_netBalance != 0)
                        OutlinedButton.icon(
                          onPressed: _settleUp,
                          icon: const Icon(Icons.handshake, size: 18),
                          label: const Text('Settle Up'),
                        ),
                      if (_youAreOwed > 0 && (!_isCustomFriend || _isLinked))
                        OutlinedButton.icon(
                          onPressed: _sendReminder,
                          icon: const Icon(Icons.notifications_active_outlined,
                              size: 18),
                          label: const Text('Remind'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Tab views
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                // Expenses Tab
                _expenses.isEmpty
                    ? const Center(child: Text('No shared expenses found'))
                    : RefreshIndicator(
                        onRefresh: _loadFriendDetails,
                        child: ListView.builder(
                          itemCount: _expenses.length,
                          itemBuilder: (_, i) {
                            final exp = _expenses[i];
                            return Card(
                              margin: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 4),
                              child: ListTile(
                                onTap: exp['is_settlement'] == true
                                    ? null
                                    : () {
                                        final expId = _extractExpenseId(exp);
                                        if (_selectionMode && expId != null) {
                                          setState(() {
                                            if (_selectedExpenseIds
                                                .contains(expId)) {
                                              _selectedExpenseIds.remove(expId);
                                            } else {
                                              _selectedExpenseIds.add(expId);
                                            }
                                          });
                                          return;
                                        }
                                        _openExpenseDetails(exp);
                                      },
                                onLongPress: exp['is_settlement'] == true
                                    ? null
                                    : () {
                                        HapticFeedback.lightImpact();
                                        final expId = _extractExpenseId(exp);
                                        if (_selectionMode && expId != null) {
                                          setState(() {
                                            if (_selectedExpenseIds
                                                .contains(expId)) {
                                              _selectedExpenseIds.remove(expId);
                                            } else {
                                              _selectedExpenseIds.add(expId);
                                            }
                                          });
                                        } else {
                                          _showExpenseContextMenu(exp);
                                        }
                                      },
                                leading: (_selectionMode &&
                                        exp['is_settlement'] != true)
                                    ? Checkbox(
                                        value: _selectedExpenseIds
                                            .contains(_extractExpenseId(exp)),
                                        onChanged: (val) {
                                          final expId = _extractExpenseId(exp);
                                          if (expId == null) return;
                                          setState(() {
                                            if (val == true) {
                                              _selectedExpenseIds.add(expId);
                                            } else {
                                              _selectedExpenseIds.remove(expId);
                                            }
                                          });
                                        },
                                      )
                                    : CircleAvatar(
                                  backgroundColor:
                                      primaryColor.withValues(alpha: 0.1),
                                  child: Icon(
                                    (exp['is_settlement'] == true ||
                                            exp['is_settlement_expense'] == true)
                                        ? Icons.handshake
                                        : Icons.receipt,
                                    color: primaryColor,
                                  ),
                                ),
                                title: Text(
                                  exp['description'],
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold),
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(DateFormat.yMMMd()
                                        .format(exp['date'] as DateTime)),
                                    Text('Paid by ${exp['creator_name']}'),
                                  ],
                                ),
                                trailing: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      currencyProvider.format(exp['amount']),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold),
                                    ),
                                    Text(
                                      'Your share: ${currencyProvider.format(exp['your_share'])}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                                isThreeLine: true,
                              ),
                            );
                          },
                        ),
                      ),

                // Summary Tab - Payment history and other details
                SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Summary',
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Expense Statistics',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 16),
                              ListTile(
                                title: const Text('Total Shared Expenses'),
                                trailing: Text(
                                  '${_expenses.length}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                              ListTile(
                                title: const Text('Total Amount'),
                                trailing: Text(
                                  currencyProvider.format(
                                      _expenses.fold<double>(
                                          0,
                                          (sum, exp) =>
                                              sum + (exp['amount'] as num))),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Recent Settlements',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (_payments.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'No settlements recorded yet.',
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        Card(
                          child: ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: _payments.length,
                            separatorBuilder: (_, __) => Divider(
                                height: 1,
                                color: Theme.of(context).dividerColor),
                            itemBuilder: (ctx, idx) {
                              final p = _payments[idx];
                              final isPayer =
                                  p['from_user_id'] == _currentUserId;
                              final pAmt = p['amount'] is num ? (p['amount'] as num).toDouble() : (double.tryParse(p['amount'].toString()) ?? 0.0);
                              final pDate = p['payment_date'] != null
                                  ? DateTime.parse(p['payment_date'] as String)
                                  : null;
                              final settlementColor = isPayer
                                  ? AppSemanticColors.negative(context)
                                  : AppSemanticColors.positive(context);
                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundColor:
                                      settlementColor.withValues(alpha: 0.14),
                                  child: Icon(
                                    isPayer
                                        ? Icons.arrow_upward
                                        : Icons.arrow_downward,
                                    color: settlementColor,
                                  ),
                                ),
                                title: Text(isPayer
                                    ? 'You paid $friendName'
                                    : '$friendName paid you'),
                                subtitle: pDate != null
                                    ? Text(DateFormat.yMMMd().format(pDate))
                                    : null,
                                trailing: Text(
                                  currencyProvider.format(pAmt),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: settlementColor,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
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
}

// Result of the settle-up dialog.
class SettlementRecord {
  final double amount;
  final bool youPaid;
  final String? note;

  const SettlementRecord({
    required this.amount,
    required this.youPaid,
    this.note,
  });
}

/// Dialog for settling up.
///
/// Replaces the old text-only confirm: the direction ("you pay" vs "they
/// pay") is now explicit and adjustable, the amount defaults to the net
/// balance but can be over/under-paid, a note can be attached, and the
/// currency follows the user's preference instead of a hardcoded rupee sign.
class SettleUpDialog extends StatefulWidget {
  final double youOwe;
  final double youAreOwed;
  final String friendName;
  final String currencySymbol;

  const SettleUpDialog({
    super.key,
    required this.youOwe,
    required this.youAreOwed,
    required this.friendName,
    required this.currencySymbol,
  });

  @override
  State<SettleUpDialog> createState() => _SettleUpDialogState();
}

class _SettleUpDialogState extends State<SettleUpDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountController;
  final TextEditingController _noteController = TextEditingController();
  late bool _youPay;

  double get _netAmount => (widget.youAreOwed - widget.youOwe).abs();

  @override
  void initState() {
    super.initState();
    // Default direction: whoever owes pays.
    _youPay = widget.youOwe > widget.youAreOwed;
    _amountController =
        TextEditingController(text: _netAmount.toStringAsFixed(2));
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  String get _friendFirstName {
    final name = widget.friendName.trim();
    return name.isEmpty ? 'your friend' : name.split(' ').first;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = widget.youOwe > 0
        ? 'You owe ${widget.currencySymbol}${widget.youOwe.toStringAsFixed(2)}'
        : '$_friendFirstName owes you '
            '${widget.currencySymbol}${widget.youAreOwed.toStringAsFixed(2)}';

    return AlertDialog(
      title: const Text('Settle up'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                summary,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.swap_horiz,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _youPay
                            ? 'You pay $_friendFirstName'
                            : '$_friendFirstName pays you',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _amountController,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}')),
                ],
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold),
                decoration: InputDecoration(
                  labelText: 'Amount',
                  prefixText: '${widget.currencySymbol} ',
                  suffix: _netAmount > 0
                      ? TextButton(
                          onPressed: () {
                            _amountController.text =
                                _netAmount.toStringAsFixed(2);
                            setState(() {});
                          },
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          child: const Text('Full',
                              style: TextStyle(fontSize: 12)),
                        )
                      : null,
                ),
                validator: (value) {
                  final amount = double.tryParse(value ?? '');
                  if (amount == null || amount <= 0) {
                    return 'Enter an amount greater than 0';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _noteController,
                textInputAction: TextInputAction.done,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  isDense: true,
                  counterText: '',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;
            final amount = double.parse(_amountController.text);
            final note = _noteController.text.trim();
            Navigator.pop(
              context,
              SettlementRecord(
                amount: amount,
                youPaid: _youPay,
                note: note.isEmpty ? null : note,
              ),
            );
          },
          child: const Text('Record payment'),
        ),
      ],
    );
  }
}
