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
import '../database/payment.dart';
import '../services/custom_friend_balance_service.dart';
import '../theme/theme.dart';
import '../widgets/loading_spinner.dart';
import '../widgets/link_friend_dialog.dart';
import '../widgets/friend_quick_action_modal.dart';
import '../widgets/paid_breakdown_pie_card.dart';
import '../services/amount_calculator.dart';
import '../services/custom_friend_identity.dart';
import '../services/expense_write_service.dart';
import '../widgets/amount_calculator_bar.dart';
import 'package:uuid/uuid.dart';
import 'add_expense_screen.dart';
import 'expense_details_screen.dart';
import '../services/friendly_error.dart';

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

  /// Currency of the headline balance above; [_nets] has every currency.
  String _balanceCurrency = CurrencyProvider.homeCode;
  Map<String, double> _nets = const {};

  late TabController _tabController;
  String? _currentUserId;
  late ExpenseProvider _expenseProvider;
  final List<DateTime> _chiragTapTimestamps = [];
  bool _rainbowHeaderActive = false;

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
        _balanceCurrency =
            (data['currency'] as String?) ?? CurrencyProvider.homeCode;
        _nets = Map<String, double>.from(data['nets'] ?? const {});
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

  bool get _isCustomFriend => _friendProfile?['is_custom'] == true;
  bool get _isLinked => _friendProfile?['linked_user_id'] != null;

  Future<void> _linkAccount() async {
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    final fid = widget.friendId.toString();
    final fname = _friendProfile?['full_name'] ?? 'Friend';
    final result = await LinkFriendDialog.show(
      context,
      friendProvider: friendProvider,
      customFriendId: fid,
      friendName: fname,
    );
    if (result == null || !mounted) return;
    if (result.merged) {
      // The name-only friend is gone; continue on their real account.
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => FriendDetailsScreen(friendId: result.userId),
        ),
      );
    } else {
      await _loadFriendDetails();
    }
  }

  Future<void> _addCounterpartyAsFriend() async {
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    final fname = _friendProfile?['full_name'] ??
        _friendProfile?['username'] ??
        'Friend';
    final fid = widget.friendId.toString();
    setState(() => _loading = true);
    try {
      if (_isCustomFriend) {
        final created = await friendProvider.adoptCustomFriend(
          customFriendId: fid,
          name: fname.toString(),
          groupId: _friendProfile?['source_group_id'] as int?,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Added $fname to your friends')),
        );
        final adoptedId = created['id']?.toString();
        if (adoptedId != null && adoptedId.isNotEmpty && adoptedId != fid) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => FriendDetailsScreen(friendId: adoptedId),
            ),
          );
          return;
        }
      } else {
        final connectedDirectly =
            await friendProvider.sendFriendRequestToUser(fid);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              connectedDirectly
                  ? 'Added $fname as a friend'
                  : 'Friend request sent to $fname',
            ),
          ),
        );
      }
      await _loadFriendDetails();
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))),
        );
      }
    }
  }

  Future<void> _deleteFriend() async {
    final fname = _friendProfile?['full_name'] ??
        _friendProfile?['username'] ??
        'Friend';
    final bool isCustomUnlinked = _isCustomFriend && !_isLinked;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Friend'),
        content: Text(
          isCustomUnlinked
              ? 'Are you sure you want to remove $fname? This only works if they have no shared expenses or groups.'
              : 'Are you sure you want to remove $fname from your friends list? Existing shared expense history will stay intact.',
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
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      setState(() => _loading = true);
      try {
        final friendProvider =
            Provider.of<FriendProvider>(context, listen: false);
        final targetId =
            (_friendProfile?['linked_user_id'] ?? widget.friendId).toString();
        await friendProvider.deleteFriend(
          targetId,
          isCustom: isCustomUnlinked,
        );
        if (!mounted) return;
        await Provider.of<ExpenseProvider>(context, listen: false)
            .fetchUserOverallBalances(force: true);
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
              content: Text(friendlyError(e)),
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
      currency: exp['currency']?.toString() ?? currencyProvider.currencyCode,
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
    final rawPaymentId = exp['payment_id'];
    final int? paymentId = rawPaymentId is int
        ? rawPaymentId
        : int.tryParse(rawPaymentId?.toString() ?? '');
    final isLocalCustomSettlement =
        exp['is_settlement'] == true && (expId == null || expId <= 0) && paymentId == null;

    if ((expId == null || expId <= 0) &&
        paymentId == null &&
        !isLocalCustomSettlement) {
      return;
    }

    // Only the payer may delete a recorded payment: deleting "they paid you"
    // would erase money you received (enforced by the database too).
    if (paymentId != null &&
        ((exp['you_paid'] as num?)?.toDouble() ?? 0.0) <= 0.0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Only the person who paid can delete this settlement. Ask them to remove it.'),
      ));
      return;
    }

    final isSettlement = exp['is_settlement'] == true ||
        exp['is_settlement_expense'] == true ||
        paymentId != null;
    final desc = (exp['description'] ?? (isSettlement ? 'this settlement' : 'this expense')).toString();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isSettlement ? 'Delete Settlement' : 'Delete Expense'),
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
    bool ok = false;
    if (paymentId != null) {
      ok = await PaymentService().deletePayment(paymentId);
    } else if (expId != null && expId > 0) {
      ok = await expProvider.deleteExpense(expId);
    } else if (isLocalCustomSettlement) {
      ok = await CustomFriendBalanceService.removeSettlement(
        customFriendId: widget.friendId.toString(),
        dateIso: (exp['date_iso'] ?? '').toString(),
        amount: (exp['amount'] as num?)?.toDouble() ?? 0.0,
        paidByYou: ((exp['you_paid'] as num?)?.toDouble() ?? 0.0) > 0.0,
      );
    }

    if (ok && mounted) {
      await expProvider.fetchUserOverallBalances(force: true);
      if (mounted) {
        await Provider.of<FriendProvider>(context, listen: false)
            .fetchFriendsAndRequests(force: true);
      }
      await _loadFriendDetails();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content:
                  Text(isSettlement ? 'Settlement deleted' : 'Expense deleted')),
        );
      }
    } else if (mounted) {
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isSettlement
                ? 'Could not delete settlement (blocked by database permissions/RLS).'
                : (expProvider.lastDeleteError ?? 'Could not delete expense'),
          ),
        ),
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
    final hasPaymentId = exp['payment_id'] != null;
    final isSettlement =
        exp['is_settlement'] == true || exp['is_settlement_expense'] == true;
    if ((expId == null || expId <= 0) && !hasPaymentId && !isSettlement) return;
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
            if (expId != null && expId > 0 && !isSettlement)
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

  String _formatDateHeader(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final d = DateTime(date.year, date.month, date.day);
    if (d == today) return 'Today';
    if (d == yesterday) return 'Yesterday';
    return DateFormat('MMM d, yyyy').format(date);
  }

  Widget _buildGroupedTransactionsList(
    BuildContext context,
    CurrencyProvider currencyProvider,
    Color primaryColor,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final List<Widget> children = [];
    String? currentHeader;

    for (final exp in _expenses) {
      final dt = exp['date'] is DateTime
          ? (exp['date'] as DateTime).toLocal()
          : DateTime.now();
      final header = _formatDateHeader(dt);
      if (header != currentHeader) {
        currentHeader = header;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text(
              header,
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
          ),
        );
      }

      final isSettlement =
          exp['is_settlement'] == true || exp['is_settlement_expense'] == true;
      final youPaid = (exp['you_paid'] as num?)?.toDouble() ?? 0.0;
      final friendPaid = (exp['friend_paid'] as num?)?.toDouble() ?? 0.0;
      final netImpact = (exp['net_impact'] as num?)?.toDouble() ?? 0.0;
      final groupName = exp['group_name']?.toString();
      final expId = _extractExpenseId(exp);
      final canSelect = !isSettlement && expId != null && expId > 0;

      final Color? cardTint = isSettlement
          ? colorScheme.tertiaryContainer.withValues(alpha: 0.32)
          : null;
      final Color payerColor;
      if (isSettlement) {
        payerColor = colorScheme.tertiary;
      } else if (youPaid > 0.01 && friendPaid <= 0.01) {
        payerColor = AppSemanticColors.positive(context);
      } else if (friendPaid > 0.01 && youPaid <= 0.01) {
        payerColor = AppSemanticColors.negative(context);
      } else {
        payerColor = colorScheme.onSurfaceVariant;
      }

      children.add(
        Card(
          color: cardTint,
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: ListTile(
            onTap: () {
              if (_selectionMode && canSelect) {
                setState(() {
                  if (_selectedExpenseIds.contains(expId)) {
                    _selectedExpenseIds.remove(expId);
                  } else {
                    _selectedExpenseIds.add(expId);
                  }
                });
                return;
              }
              if (isSettlement) {
                _showExpenseContextMenu(exp);
              } else {
                _openExpenseDetails(exp);
              }
            },
            onLongPress: () {
              HapticFeedback.lightImpact();
              if (_selectionMode && canSelect) {
                setState(() {
                  if (_selectedExpenseIds.contains(expId)) {
                    _selectedExpenseIds.remove(expId);
                  } else {
                    _selectedExpenseIds.add(expId);
                  }
                });
              } else {
                _showExpenseContextMenu(exp);
              }
            },
            leading: (_selectionMode && canSelect)
                ? Checkbox(
                    value: _selectedExpenseIds.contains(expId),
                    onChanged: (val) {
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
                    backgroundColor: isSettlement
                        ? colorScheme.tertiary.withValues(alpha: 0.16)
                        : payerColor.withValues(alpha: 0.12),
                    child: Icon(
                      isSettlement ? Icons.handshake : Icons.receipt,
                      color: isSettlement ? colorScheme.tertiary : payerColor,
                    ),
                  ),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    (exp['description'] ?? 'Expense').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                if (isSettlement)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: colorScheme.tertiary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Settlement',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.tertiary,
                      ),
                    ),
                  )
                else if (groupName != null && groupName.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      groupName,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(DateFormat('h:mm a').format(dt)),
                Container(
                  margin: const EdgeInsets.only(top: 2, right: 10),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: payerColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'Paid by ${exp['payer_name'] ?? exp['creator_name'] ?? 'Unknown'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: payerColor,
                    ),
                  ),
                ),
              ],
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  currencyProvider.formatIn(
                      (exp['amount'] as num).toDouble(), exp['currency']),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                if (isSettlement)
                  Text(
                    netImpact >= 0 ? 'You paid' : 'They paid',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.tertiary,
                    ),
                  )
                else if (netImpact.abs() > 0.01)
                  Text(
                    netImpact > 0
                        ? '+${currencyProvider.formatIn(netImpact, exp['currency'])}'
                        : '-${currencyProvider.formatIn(-netImpact, exp['currency'])}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: netImpact > 0
                          ? AppSemanticColors.positive(context)
                          : AppSemanticColors.negative(context),
                    ),
                  )
                else
                  Text(
                    'Your share: ${currencyProvider.formatIn((exp['your_share'] as num).toDouble(), exp['currency'])}',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            isThreeLine: true,
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: children,
    );
  }

  Future<void> _sendReminder() async {
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final recipientId =
        (_friendProfile?['linked_user_id'] ?? widget.friendId).toString();
    final formatted = currencyProvider.formatIn(_youAreOwed, _balanceCurrency);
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
        currencySymbol: CurrencyProvider.symbolFor(_balanceCurrency),
      ),
    );
    if (record == null || record.amount <= 0 || !mounted) return;

    setState(() => _loading = true);
    try {
      {
        // Name-only friends are stored online too (placeholder profile or
        // custom_friend_id), so their settlements sync like everyone else's.
        final isNameOnly = _isCustomFriend && !_isLinked;
        final friendRef = isNameOnly
            ? await CustomFriendIdentity.participantRef(
                widget.friendId.toString(), friendName.toString())
            : {'user_id': widget.friendId.toString()};
        final meRef = {'user_id': _currentUserId!};
        // 1. Record settlement as an expense + participants so it appears
        //    in all expense lists, supports delete/multi-select, and stays in
        //    sync across Home, Friend, and Group screens.
        final now = DateTime.now().toUtc().toIso8601String();
        final client = Supabase.instance.client;
        final actorName =
            app_notif.NotificationService.currentUserDisplayName(client);
        final noteSuffix =
            (record.note != null && record.note!.trim().isNotEmpty)
                ? ' (${record.note!.trim()})'
                : '';
        final desc = record.youPaid
            ? 'Settlement — $actorName paid $friendName$noteSuffix'
            : 'Settlement — $friendName paid $actorName$noteSuffix';
        // Expense + both participant rows in one transaction.
        final expId = await ExpenseWriteService.save(
          expense: {
            'description': desc,
            'total_amount': record.amount,
            // Settle in the currency of the balance being settled.
            'currency': _balanceCurrency,
            'date': now,
            'split_type': 'exact',
            'kind': 'settlement',
            'category_id': 7,
          },
          participants: [
            {
              ...(record.youPaid ? meRef : friendRef),
              'share_amount': 0.0,
              'paid_amount': record.amount,
              'settled': true,
            },
            {
              ...(record.youPaid ? friendRef : meRef),
              'share_amount': record.amount,
              'paid_amount': 0.0,
              'settled': true,
            },
          ],
          clientId: const Uuid().v4(),
        );
        final recipientId = widget.friendId.toString();
        if (!isNameOnly) {
          await app_notif.NotificationService().notifyUsersBatch(
            recipientUserIds: [recipientId],
            type: 'payment_recorded',
            relatedEntityId: expId,
            relatedEntityType: 'expense',
            contentBuilder: (_) =>
                '$actorName recorded a settlement of ${currencyProvider.formatIn(record.amount, _balanceCurrency)}',
          );
        }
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
      if (!mounted) return;
      final amountText =
          currencyProvider.formatIn(record.amount, _balanceCurrency);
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

  void _onFriendTitleTap(String friendName) {
    if (!friendName.toLowerCase().contains('chirag')) return;
    final now = DateTime.now();
    _chiragTapTimestamps
        .removeWhere((t) => now.difference(t) > const Duration(seconds: 5));
    _chiragTapTimestamps.add(now);
    if (_chiragTapTimestamps.length >= 5 && !_rainbowHeaderActive) {
      _chiragTapTimestamps.clear();
      HapticFeedback.heavyImpact();
      setState(() => _rainbowHeaderActive = true);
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

    final friendProvider = context.watch<FriendProvider>();
    final rawFid = widget.friendId.toString();
    final isInMyFriends = friendProvider.isMyFriend(rawFid);
    final isPendingSent = !isInMyFriends &&
        friendProvider.pendingSent.any(
          (r) => r['receiver_profile']?['id']?.toString() == rawFid,
        );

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
        backgroundColor: _rainbowHeaderActive ? Colors.transparent : primaryColor,
        foregroundColor: _rainbowHeaderActive ? Colors.white : onPrimaryColor,
        iconTheme: IconThemeData(
          color: _rainbowHeaderActive ? Colors.white : onPrimaryColor,
        ),
        titleTextStyle: theme.textTheme.titleLarge?.copyWith(
          color: _rainbowHeaderActive ? Colors.white : onPrimaryColor,
        ),
        flexibleSpace: _rainbowHeaderActive
            ? DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFFE53935),
                      Color(0xFFE53935),
                      Color(0xFFFB8C00),
                      Color(0xFFFB8C00),
                      Color(0xFFFDD835),
                      Color(0xFFFDD835),
                      Color(0xFF43A047),
                      Color(0xFF43A047),
                      Color(0xFF1E88E5),
                      Color(0xFF1E88E5),
                      Color(0xFF8E24AA),
                      Color(0xFF8E24AA),
                    ],
                    stops: [
                      0.0,
                      1 / 6,
                      1 / 6,
                      2 / 6,
                      2 / 6,
                      3 / 6,
                      3 / 6,
                      4 / 6,
                      4 / 6,
                      5 / 6,
                      5 / 6,
                      1.0,
                    ],
                  ),
                ),
                child: Container(
                  color: Colors.black.withValues(alpha: 0.22),
                ),
              )
            : null,
        title: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _onFriendTitleTap(friendName),
          child: Text(friendName),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.receipt_long_outlined),
            tooltip: 'Full Expense / Receipt Scan',
            onPressed: _navigateToAddExpense,
          ),
          if (_isCustomFriend && !_isLinked && isInMyFriends)
            IconButton(
              icon: const Icon(Icons.link),
              tooltip: 'Link Account',
              onPressed: _linkAccount,
            ),
          if (_friendProfile != null && isInMyFriends)
            IconButton(
              icon: const Icon(Icons.person_remove_outlined),
              tooltip: 'Remove Friend',
              onPressed: _deleteFriend,
            )
          else if (_friendProfile != null && isPendingSent)
            const IconButton(
              icon: Icon(Icons.schedule),
              tooltip: 'Friend request pending',
              onPressed: null,
            )
          else if (_friendProfile != null)
            IconButton(
              icon: const Icon(Icons.person_add_outlined),
              tooltip: 'Add Friend',
              onPressed: _addCounterpartyAsFriend,
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor:
              _rainbowHeaderActive ? Colors.white : onPrimaryColor,
          dividerColor: _rainbowHeaderActive ? Colors.white : onPrimaryColor,
          labelColor: _rainbowHeaderActive ? Colors.white : onPrimaryColor,
          unselectedLabelColor:
              (_rainbowHeaderActive ? Colors.white : onPrimaryColor)
                  .withAlpha((0.7 * 255).round()),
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
                        currencyProvider.formatIn(
                            _netBalance.abs(), _balanceCurrency),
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
                  if (currencyProvider
                      .otherCurrenciesLabel(_nets, _balanceCurrency)
                      .isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          'Also: ${currencyProvider.otherCurrenciesLabel(_nets, _balanceCurrency)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  // One primary action: settle when there is a balance,
                  // otherwise add an expense. The rest are quiet text actions.
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed:
                          _netBalance != 0 ? _settleUp : _openQuickExpense,
                      icon: Icon(
                          _netBalance != 0 ? Icons.handshake : Icons.add,
                          size: 18),
                      label: Text(
                          _netBalance != 0 ? 'Settle up' : 'Add quick expense'),
                      style: FilledButton.styleFrom(
                        backgroundColor: primaryColor,
                        foregroundColor: onPrimaryColor,
                        minimumSize: const Size.fromHeight(46),
                      ),
                    ),
                  ),
                  if (_netBalance != 0 ||
                      (_youAreOwed > 0 && (!_isCustomFriend || _isLinked)))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (_netBalance != 0)
                            TextButton.icon(
                              onPressed: _openQuickExpense,
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Quick expense'),
                            ),
                          if (_netBalance != 0 &&
                              _youAreOwed > 0 &&
                              (!_isCustomFriend || _isLinked))
                            SizedBox(
                              height: 16,
                              child: VerticalDivider(
                                width: 16,
                                color: theme.colorScheme.outlineVariant,
                              ),
                            ),
                          if (_youAreOwed > 0 &&
                              (!_isCustomFriend || _isLinked))
                            TextButton.icon(
                              onPressed: _sendReminder,
                              icon: const Icon(
                                  Icons.notifications_active_outlined,
                                  size: 18),
                              label: const Text('Remind'),
                            ),
                        ],
                      ),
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
                        child: _buildGroupedTransactionsList(
                          context,
                          currencyProvider,
                          primaryColor,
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
                      Builder(
                        builder: (context) {
                          // One currency only: amounts in different
                          // currencies cannot be summed.
                          final nonSettlements = _expenses
                              .where((e) =>
                                  e['is_settlement'] != true &&
                                  e['is_settlement_expense'] != true)
                              .where((e) =>
                                  (e['currency'] ?? _balanceCurrency) ==
                                  _balanceCurrency)
                              .toList();
                          String fmt(double v) =>
                              currencyProvider.formatIn(v, _balanceCurrency);
                          final totalAmount = nonSettlements.fold<double>(
                            0.0,
                            (sum, exp) =>
                                sum + ((exp['amount'] as num?)?.toDouble() ?? 0.0),
                          );
                          final totalYouPaid = nonSettlements.fold<double>(
                            0.0,
                            (sum, exp) =>
                                sum +
                                ((exp['you_paid'] as num?)?.toDouble() ?? 0.0),
                          );
                          final totalFriendPaid = nonSettlements.fold<double>(
                            0.0,
                            (sum, exp) =>
                                sum +
                                ((exp['friend_paid'] as num?)?.toDouble() ?? 0.0),
                          );
                          final totalOthersPaid =
                              (totalAmount - totalYouPaid - totalFriendPaid)
                                  .clamp(0.0, double.infinity);
                          final yourTotalShare = nonSettlements.fold<double>(
                            0.0,
                            (sum, exp) =>
                                sum +
                                ((exp['your_share'] as num?)?.toDouble() ?? 0.0),
                          );
                          final friendTotalShare = nonSettlements.fold<double>(
                            0.0,
                            (sum, exp) =>
                                sum +
                                ((exp['friend_share'] as num?)?.toDouble() ?? 0.0),
                          );

                          return PaidBreakdownPieCard(
                            title: 'Expense Statistics',
                            totalExpensesCount: nonSettlements.length,
                            totalAmount: totalAmount,
                            formatAmount: fmt,
                            extraRows: [
                              MapEntry('Your Total Share', fmt(yourTotalShare)),
                              MapEntry("$friendName's Total Share",
                                  fmt(friendTotalShare)),
                            ],
                            slices: [
                              PaidSlice(
                                label: 'You paid',
                                amount: totalYouPaid,
                                color: AppSemanticColors.positive(context),
                              ),
                              PaidSlice(
                                label: '$friendName paid',
                                amount: totalFriendPaid,
                                color: theme.colorScheme.primary,
                              ),
                              if (totalOthersPaid > 0.01)
                                PaidSlice(
                                  label: 'Others paid',
                                  amount: totalOthersPaid,
                                  color: theme.colorScheme.tertiary,
                                ),
                            ],
                          );
                        },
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
                                      .toLocal()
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
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      currencyProvider.formatIn(
                                          pAmt, p['currency']?.toString()),
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: settlementColor,
                                      ),
                                    ),
                                    if (p['id'] != null ||
                                        p['expense_id'] != null)
                                      IconButton(
                                        icon: Icon(
                                          Icons.delete_outline,
                                          size: 20,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                        tooltip: 'Delete settlement',
                                        onPressed: () => _confirmDeleteExpense({
                                          'payment_id': p['id'],
                                          'expense_id': p['expense_id'],
                                          'description': p['notes'] ??
                                              (isPayer
                                                  ? 'You paid $friendName'
                                                  : '$friendName paid you'),
                                          'amount': pAmt,
                                          'is_settlement': true,
                                        }),
                                      ),
                                  ],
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
  final FocusNode _amountFocusNode = FocusNode();
  late bool _youPay;

  double get _netAmount => (widget.youAreOwed - widget.youOwe).abs();

  @override
  void initState() {
    super.initState();
    // Default direction: whoever owes pays.
    _youPay = widget.youOwe > widget.youAreOwed;
    _amountController =
        TextEditingController(text: _netAmount.toStringAsFixed(2));
    _amountFocusNode.addListener(_onAmountFocusChanged);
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
    _amountFocusNode.dispose();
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
              TextFieldTapRegion(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _amountController,
                      focusNode: _amountFocusNode,
                      autofocus: true,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [
                        AmountCalculator.inputFormatter,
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
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                child: const Text('Full',
                                    style: TextStyle(fontSize: 12)),
                              )
                            : null,
                      ),
                      validator: (value) {
                        final amount = AmountCalculator.evaluate(value);
                        if (amount == null || amount <= 0) {
                          return 'Enter an amount greater than 0';
                        }
                        return null;
                      },
                    ),
                    if (_amountFocusNode.hasFocus)
                      AmountCalculatorBar(
                        controller: _amountController,
                        focusNode: _amountFocusNode,
                        currencySymbol: widget.currencySymbol,
                        onChanged: () => setState(() {}),
                      ),
                  ],
                ),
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
            final amount = AmountCalculator.evaluate(_amountController.text);
            if (amount == null) return;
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
