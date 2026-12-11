import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shaire/providers/expense_provider.dart';
import '../database/group_event.dart';
import '../providers/currency_provider.dart';
import '../providers/event_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/app_update_service.dart';
import '../services/logger_service.dart';
import '../services/quick_access_service.dart';
import '../widgets/friend_quick_action_modal.dart';
import '../widgets/home_quick_access_row.dart';
import '../widgets/skeleton_loaders.dart';
import '../widgets/update_dialog.dart';
import '../services/expense_draft_service.dart';
import '../services/offline_queue_service.dart';
import '../database/expense.dart';
import '../theme/theme.dart';
import 'add_expense_screen.dart';
import 'all_activity_screen.dart';
import 'event_details_screen.dart';
import 'expense_details_screen.dart';
import 'friend_details_screen.dart';
import 'group_details_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

final RouteObserver<PageRoute> routeObserver = RouteObserver<PageRoute>();

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin, RouteAware {
  late AnimationController _animationController;
  bool _hasLoadedOnce = false;
  final Set<String> _hiddenActivityIds = {};
  bool _selectionMode = false;
  final Set<int> _selectedExpenseIds = {};
  ExpenseDraft? _activeDraft;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..forward();
    _loadHiddenActivityIds().then((_) => _fetchData());
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkForAppUpdate());
  }

  Future<void> _checkForAppUpdate() async {
    final info = await AppUpdateService.checkForUpdate();
    if (info != null && mounted) {
      await showAppUpdateDialog(context, info);
    }
  }

  Future<void> _loadHiddenActivityIds() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _hiddenActivityIds.addAll(prefs.getStringList('hiddenActivityIds') ?? []);
    });
  }

  Future<void> _saveHiddenActivityIds() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('hiddenActivityIds', _hiddenActivityIds.toList());
  }

  Future<void> _checkDraft() async {
    final draft = await ExpenseDraftService.getDraft();
    if (mounted) {
      setState(() {
        _activeDraft = draft;
      });
    }
  }

  /// `force: false` (tab returns) is served from the provider's TTL cache —
  /// instant, no spinner, no network if the data is young. Pull-to-refresh
  /// passes `force: true` to bypass it.
  Future<void> _fetchData({bool force = false}) async {
    if (!_hasLoadedOnce && mounted) {
      setState(() {});
    }

    try {
      final expenseProvider =
          Provider.of<ExpenseProvider>(context, listen: false);
      final friendProvider =
          Provider.of<FriendProvider>(context, listen: false);
      final groupProvider = Provider.of<GroupProvider>(context, listen: false);
      final eventProvider = Provider.of<EventProvider>(context, listen: false);

      final balancesFuture =
          expenseProvider.fetchUserOverallBalances(force: force);
      final expensesFuture = expenseProvider.fetchExpenses(force: force);
      final friendsFuture =
          friendProvider.fetchFriendsAndRequests(force: force).catchError((_) {});
      final groupsFuture = groupProvider.fetchGroups(force: force).catchError((_) {});
      final qaFuture = QuickAccessService.instance.ensureLoaded();
      final draftFuture = _checkDraft();

      await Future.wait([
        balancesFuture,
        expensesFuture,
        friendsFuture,
        groupsFuture,
        qaFuture,
        draftFuture,
      ]);

      if (mounted && groupProvider.groups.isNotEmpty) {
        unawaited(eventProvider
            .fetchAllMyEvents(
              force: force,
              fallbackGroupIds: [
                for (final g in groupProvider.groups)
                  if (g['id'] is int) g['id'] as int,
              ],
            )
            .catchError((_) {}));
      }

      if (!mounted) return;
      setState(() {
        _hasLoadedOnce = true;
      });
    } catch (e) {
      LoggerService.error('Error fetching data in home_screen: $e');
      if (mounted) {
        setState(() {
          _hasLoadedOnce = true;
        });
      }
    }
  }

  String _formatDateKey(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final dateToCheck = DateTime(date.year, date.month, date.day);

    if (dateToCheck == today) {
      return 'Today';
    } else if (dateToCheck == yesterday) {
      return 'Yesterday';
    } else {
      return DateFormat('MMM d, yyyy').format(date);
    }
  }

  IconData _getCategoryIcon(String category) {
    switch (category) {
      case 'Food & Drinks':
        return Icons.restaurant;
      case 'Transportation':
        return Icons.directions_car;
      case 'Entertainment':
        return Icons.movie;
      case 'Shopping':
        return Icons.shopping_cart;
      case 'Utilities':
        return Icons.power;
      case 'Rent':
        return Icons.home;
      case 'Other':
        return Icons.more_horiz;
      default:
        return Icons.category;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    routeObserver.subscribe(this, ModalRoute.of(context)! as PageRoute);
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _animationController.dispose();
    super.dispose();
  }

  @override
  void didPopNext() {
    super.didPopNext();
    LoggerService.info(
        "HomeScreen became visible again (didPopNext), fetching data...");
    _fetchData();
  }

  // ── Activity rows ───────────────────────────────────────────────────────

  Future<void> _confirmDeleteExpense(Expense expense) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Expense'),
        content: Text(
            'Delete "${expense.description}"? This will remove it from all balances.'),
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
    final expProvider = Provider.of<ExpenseProvider>(context, listen: false);
    final ok = await expProvider.deleteExpense(expense.id);
    if (ok && mounted) {
      await _fetchData(force: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Expense deleted')),
        );
      }
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete expense')),
      );
    }
  }

  void _showActivityContextMenu(Expense expense) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                expense.description,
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
                setState(() {
                  _selectionMode = true;
                  _selectedExpenseIds.add(expense.id);
                });
              },
            ),
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: const Text('Hide from recent activity'),
              onTap: () {
                Navigator.pop(ctx);
                _hideActivity(expense.id.toString(), title: expense.description);
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline,
                  color: AppSemanticColors.negative(context)),
              title: Text(
                'Delete expense',
                style: TextStyle(color: AppSemanticColors.negative(context)),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDeleteExpense(expense);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedExpenseIds.clear();
    });
  }

  Future<void> _confirmDeleteSelected(List<Expense> recentExpenses) async {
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
    final expProvider = Provider.of<ExpenseProvider>(context, listen: false);
    final deletedCount =
        await expProvider.deleteExpenses(_selectedExpenseIds.toList());
    if (!mounted) return;
    _exitSelectionMode();
    if (deletedCount > 0) {
      await _fetchData(force: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Deleted $deletedCount expense${deletedCount == 1 ? '' : 's'}')),
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Could not delete selected expenses (permission denied or RLS blocked).'),
        ),
      );
    }
  }

  void _hideActivity(String id, {String? title}) {
    setState(() {
      _hiddenActivityIds.add(id);
    });
    _saveHiddenActivityIds();

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    const snackDuration = Duration(seconds: 3);
    final controller = messenger.showSnackBar(
      SnackBar(
        duration: snackDuration,
        content: Text(
          title == null
              ? 'Removed from recent activity'
              : 'Removed “$title” from recent activity',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            setState(() {
              _hiddenActivityIds.remove(id);
            });
            _saveHiddenActivityIds();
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

  Widget _buildDraftBanner(BuildContext context) {
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final draft = _activeDraft!;
    final desc = draft.description.trim().isNotEmpty
        ? draft.description.trim()
        : 'Untitled Expense';
    final amountText = (draft.totalAmount != null && draft.totalAmount! > 0)
        ? currencyProvider.format(draft.totalAmount!)
        : 'Draft in progress';
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: isDark ? 0.12 : 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: Colors.amber.shade600.withValues(alpha: 0.7), width: 1.2),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.amber.shade700,
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Text(
              'DRAFT',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 11,
                letterSpacing: 0.5,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  desc,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  amountText,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          TextButton.icon(
            icon: const Icon(Icons.play_arrow, size: 18),
            label: const Text('Resume'),
            style: TextButton.styleFrom(
              foregroundColor:
                  isDark ? Colors.amber.shade200 : Colors.amber.shade900,
              backgroundColor: Colors.amber.withValues(alpha: 0.18),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            ),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) =>
                      const AddExpenseScreen(resumeDraft: true),
                ),
              );
              _checkDraft();
              if (!mounted) return;
              _fetchData(force: true);
            },
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            visualDensity: VisualDensity.compact,
            tooltip: 'Discard Draft',
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              await ExpenseDraftService.clearDraft();
              if (!mounted) return;
              setState(() => _activeDraft = null);
              messenger.showSnackBar(
                const SnackBar(content: Text('Draft discarded')),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildBalanceIndicator(
    BuildContext context,
    String label,
    double amount,
    String currencyCode,
    Color iconColor,
    IconData icon, {
    Color? labelColor,
    Color? valueColor,
    Color? circleBgColor,
  }) {
    final currencyProvider = Provider.of<CurrencyProvider>(context);
    final theme = Theme.of(context);
    return Expanded(
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: circleBgColor ?? theme.colorScheme.surface,
            child: Icon(
              icon,
              size: 16,
              color: iconColor,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodySmall!.copyWith(
                    color: labelColor ?? theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                // FittedBox keeps large amounts (₹1,23,456.00) on one line
                // on narrow phones instead of overflowing.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    currencyProvider.formatIn(amount, currencyCode),
                    style: theme.textTheme.titleMedium!.copyWith(
                      fontWeight: FontWeight.bold,
                      color: valueColor ?? theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActivityItem(
    BuildContext context,
    Expense expense,
    String id,
    String title,
    String action,
    double amount,
    IconData icon,
  ) {
    final currencyProvider = Provider.of<CurrencyProvider>(context);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          if (_selectionMode) {
            setState(() {
              if (_selectedExpenseIds.contains(expense.id)) {
                _selectedExpenseIds.remove(expense.id);
              } else {
                _selectedExpenseIds.add(expense.id);
              }
            });
            return;
          }
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ExpenseDetailsScreen(expense: expense),
            ),
          ).then((_) {
            if (mounted) _fetchData(force: true);
          });
        },
        onLongPress: () {
          HapticFeedback.lightImpact();
          if (_selectionMode) {
            setState(() {
              if (_selectedExpenseIds.contains(expense.id)) {
                _selectedExpenseIds.remove(expense.id);
              } else {
                _selectedExpenseIds.add(expense.id);
              }
            });
          } else {
            _showActivityContextMenu(expense);
          }
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
          child: Row(
            children: [
              if (_selectionMode)
                Checkbox(
                  value: _selectedExpenseIds.contains(expense.id),
                  onChanged: (val) {
                    setState(() {
                      if (val == true) {
                        _selectedExpenseIds.add(expense.id);
                      } else {
                        _selectedExpenseIds.remove(expense.id);
                      }
                    });
                  },
                ),
              CircleAvatar(
                radius: 20,
                backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                child: Icon(icon,
                    color: Theme.of(context).colorScheme.onPrimaryContainer),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      action,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  currencyProvider.formatIn(amount, expense.currency),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),

            ],
          ),
        ),
      ),
    );
  }

  /// Builds the flattened list of (date header + cards) rows for the sliver.
  List<Widget> _buildActivityRows(BuildContext context) {
    final expenseProvider = Provider.of<ExpenseProvider>(context);
    final expenses = expenseProvider.expenses;

    // Group expenses by date, skipping hidden ones
    final groupedActivities = <String, List<Map<String, dynamic>>>{};

    for (var expense in expenses.take(10)) {
      final String expenseId = expense.id.toString();
      if (_hiddenActivityIds.contains(expenseId)) continue;

      final dateKey = _formatDateKey(expense.date);

      (groupedActivities[dateKey] ??= []).add({
        'id': expenseId,
        'expense': expense,
        'title': expense.description,
        'action': expenseProvider.payerLabelFor(expense),
        'amount': expense.totalAmount,
        'icon': expense.isSettlement ? Icons.handshake : _getCategoryIcon(expense.categoryName),
      });
    }

    final sortedDates = groupedActivities.keys.toList()
      ..sort((a, b) {
        if (a == 'Today') return -1;
        if (b == 'Today') return 1;
        if (a == 'Yesterday') return -1;
        if (b == 'Yesterday') return 1;
        // Newest first; parse back from 'MMM d, yyyy' for real ordering.
        final da = DateFormat('MMM d, yyyy').tryParse(a);
        final db = DateFormat('MMM d, yyyy').tryParse(b);
        if (da != null && db != null) return db.compareTo(da);
        return b.compareTo(a);
      });

    final rows = <Widget>[];
    for (final date in sortedDates) {
      rows.add(Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
        child: Text(
          date,
          style: Theme.of(context).textTheme.titleSmall!.copyWith(
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      ));
      for (final item in groupedActivities[date]!) {
        rows.add(
          Dismissible(
            key: Key(item['id']),
            direction: DismissDirection.endToStart,
            background: Container(
              margin:
                  const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
              decoration: BoxDecoration(
                color:
                    AppSemanticColors.negative(context).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Icon(Icons.delete_outline,
                  color: AppSemanticColors.negative(context)),
            ),
            // Swipe removes directly — with Undo in the snack — instead of
            // interrupting with a confirmation dialog.
            onDismissed: (_) => _hideActivity(item['id'], title: item['title']),
            child: _buildActivityItem(
              context,
              item['expense'] as Expense,
              item['id'],
              item['title'],
              item['action'],
              item['amount'],
              item['icon'],
            ),
          ),
        );
      }
    }
    return rows;
  }

  Widget _buildEmptyActivity(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 64),
      child: Column(
        children: [
          Icon(
            Icons.receipt_long_outlined,
            size: 56,
            color: Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(height: 16),
          Text(
            'No recent activity',
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'Expenses you add will show up here. Tap the + button to log your first one.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildBalanceSection(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final expenseProvider = Provider.of<ExpenseProvider>(context);
    final youGet = expenseProvider.youGet;
    final youOwe = expenseProvider.youOwe;
    final netBalance = youGet - youOwe;
    final balanceCurrency = expenseProvider.balanceCurrency;
    final currencyProvider = Provider.of<CurrencyProvider>(context);
    // Balances in other currencies are listed, never added to the total.
    final otherCurrencies = expenseProvider.totalsByCurrency.entries
        .where((e) => e.key != balanceCurrency)
        .where((e) => e.value.youGet >= 0.01 || e.value.youOwe >= 0.01)
        .toList();
    final positive = netBalance >= 0;

    final List<Color> gradientColors = isDark
        ? const [Color(0xFF2B4D20), Color(0xFF3E6F2D)]
        : [theme.colorScheme.primaryContainer, theme.colorScheme.primary];
    final Color primaryText =
        isDark ? Colors.white : const Color(0xFF14351D);
    final Color secondaryText =
        isDark ? const Color(0xFFD6EBD0) : const Color(0xFF1F4B2A);
    final Color innerPillBg = isDark
        ? Colors.black.withValues(alpha: 0.22)
        : Colors.white.withValues(alpha: 0.48);
    final Color circleBg = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.white.withValues(alpha: 0.85);
    final Color getColor = isDark
        ? const Color(0xFFBBE3A3)
        : AppSemanticColors.positive(context);
    final Color oweColor = isDark
        ? const Color(0xFFFFB4AB)
        : AppSemanticColors.negative(context);

    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 0.1),
        end: Offset.zero,
      ).animate(CurvedAnimation(
        parent: _animationController,
        curve: const Interval(0.0, 0.8, curve: Curves.easeOutCubic),
      )),
      child: FadeTransition(
        opacity: Tween<double>(begin: 0.0, end: 1.0).animate(
          CurvedAnimation(
            parent: _animationController,
            curve: const Interval(0.0, 0.8),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20.0),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: gradientColors,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: theme.colorScheme.primary
                      .withValues(alpha: isDark ? 0.14 : 0.24),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Total Balance',
                      style: theme.textTheme.titleMedium!.copyWith(
                        color: secondaryText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      positive ? Icons.trending_up : Icons.trending_down,
                      size: 20,
                      color: positive ? primaryText : oweColor,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    currencyProvider.formatIn(netBalance, balanceCurrency),
                    style: theme.textTheme.headlineMedium!.copyWith(
                      fontWeight: FontWeight.bold,
                      color: primaryText,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: innerPillBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      _buildBalanceIndicator(
                        context,
                        'You Get',
                        youGet,
                        balanceCurrency,
                        getColor,
                        Icons.arrow_upward,
                        labelColor: secondaryText,
                        valueColor: primaryText,
                        circleBgColor: circleBg,
                      ),
                      const SizedBox(width: 24),
                      _buildBalanceIndicator(
                        context,
                        'You Owe',
                        youOwe,
                        balanceCurrency,
                        oweColor,
                        Icons.arrow_downward,
                        labelColor: secondaryText,
                        valueColor: primaryText,
                        circleBgColor: circleBg,
                      ),
                    ],
                  ),
                ),
                for (final e in otherCurrencies)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      [
                        if (e.value.youGet >= 0.01)
                          'You get ${currencyProvider.formatIn(e.value.youGet, e.key)}',
                        if (e.value.youOwe >= 0.01)
                          'you owe ${currencyProvider.formatIn(e.value.youOwe, e.key)}',
                      ].join(' · ').replaceFirstMapped(
                          RegExp(r'^y'), (m) => 'Y'),
                      style: theme.textTheme.bodySmall!.copyWith(
                        color: secondaryText,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickAccessSection(BuildContext context) {
    final groupProvider = Provider.of<GroupProvider>(context);
    final friendProvider = Provider.of<FriendProvider>(context);
    final eventProvider = Provider.of<EventProvider>(context);

    final topGroup = QuickAccessService.instance
        .pickMostAccessedGroup(groupProvider.groups);
    final topFriends = QuickAccessService.instance.pickTopAccessedFriends(
      friendProvider.friends,
      balances: friendProvider.friendBalances,
      count: 2,
    );

    final now = DateTime.now();
    final liveEvents = <GroupEvent>[];
    final upcomingEvents = <GroupEvent>[];
    for (final g in groupProvider.groups) {
      final gid = g['id'];
      if (gid is int) {
        liveEvents.addAll(eventProvider.liveEventsForGroup(gid, now: now));
        upcomingEvents.addAll(
          eventProvider
              .eventsForGroup(gid)
              .where((e) => e.isUpcomingAt(now)),
        );
      }
    }
    liveEvents.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    upcomingEvents.sort((a, b) => a.startDate!.compareTo(b.startDate!));

    final ongoingEvent = liveEvents.isNotEmpty
        ? liveEvents.first
        : (upcomingEvents.isNotEmpty ? upcomingEvents.first : null);
    final ongoingEventGroupName = ongoingEvent == null
        ? null
        : groupProvider.groups
            .where((g) => g['id'] == ongoingEvent.groupId)
            .firstOrNull?['name']
            ?.toString();

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: HomeQuickAccessRow(
        ongoingEvent: ongoingEvent,
        liveEventCount: liveEvents.length,
        topGroup: topGroup,
        topFriends: topFriends,
        friendBalances: friendProvider.friendBalances,
        friendBalanceCurrency: friendProvider.friendBalanceCurrency,
        onTapEvent: ongoingEvent != null
            ? () {
                unawaited(QuickAccessService.instance
                    .recordGroupAccess(ongoingEvent.groupId));
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => EventDetailsScreen(
                      eventId: ongoingEvent.id,
                      groupId: ongoingEvent.groupId,
                      groupName: ongoingEventGroupName,
                    ),
                  ),
                ).then((_) {
                  if (mounted) _fetchData();
                });
              }
            : (topGroup != null
                ? () {
                    final gid = topGroup['id'] as int;
                    unawaited(
                        QuickAccessService.instance.recordGroupAccess(gid));
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => GroupDetailsScreen(groupId: gid),
                      ),
                    ).then((_) {
                      if (mounted) _fetchData();
                    });
                  }
                : null),
        onLongPressEvent: ongoingEvent != null
            ? () {
                unawaited(QuickAccessService.instance
                    .recordGroupAccess(ongoingEvent.groupId));
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AddExpenseScreen(
                      groupId: ongoingEvent.groupId,
                      groupName: ongoingEventGroupName,
                      eventId: ongoingEvent.id,
                      eventName: ongoingEvent.displayLabel,
                      eventCurrency: ongoingEvent.currency,
                    ),
                  ),
                ).then((_) {
                  if (mounted) _fetchData(force: true);
                });
              }
            : null,
        onTapGroup: topGroup != null
            ? () {
                final gid = topGroup['id'] as int;
                unawaited(QuickAccessService.instance.recordGroupAccess(gid));
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GroupDetailsScreen(groupId: gid),
                  ),
                ).then((_) {
                  if (mounted) _fetchData();
                });
              }
            : null,
        onLongPressGroup: topGroup != null
            ? () {
                final gid = topGroup['id'] as int;
                final gname = topGroup['name']?.toString();
                unawaited(QuickAccessService.instance.recordGroupAccess(gid));
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AddExpenseScreen(
                      groupId: gid,
                      groupName: gname,
                    ),
                  ),
                ).then((_) {
                  if (mounted) _fetchData(force: true);
                });
              }
            : null,
        onTapFriend: (friend) {
          final targetId = friend['linked_user_id'] ?? friend['id'];
          unawaited(
              QuickAccessService.instance.recordFriendAccess(targetId.toString()));
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => FriendDetailsScreen(friendId: targetId),
            ),
          ).then((_) {
            if (mounted) _fetchData();
          });
        },
        onLongPressFriend: (friend) {
          final targetId =
              (friend['linked_user_id'] ?? friend['id']).toString();
          unawaited(QuickAccessService.instance.recordFriendAccess(targetId));
          FriendQuickActionModal.show(
            context,
            friend: friend,
            onExpenseAdded: () {
              if (mounted) _fetchData(force: true);
            },
          );
        },
      ),
    );
  }

  /// Lists offline changes the server rejected, with retry and discard.
  Future<void> _reviewFailedChanges() async {
    final items = await OfflineQueueService.instance.failedItems();
    if (!mounted || items.isEmpty) return;
    String describe(Map<String, dynamic> item) {
      final payload = item['payload'] as Map? ?? const {};
      final expense = (payload['expense'] ?? payload['updates']) as Map?;
      final name = expense?['description']?.toString();
      switch (item['type']) {
        case 'create_expense':
          return 'New expense "${name ?? 'Expense'}"';
        case 'update_expense':
          return 'Edit to "${name ?? 'an expense'}"';
        case 'delete_expenses':
          return 'Deleting ${(payload['ids'] as List?)?.length ?? 0} expense(s)';
        default:
          return 'Change';
      }
    }

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Changes that couldn't be saved"),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final item in items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(describe(item)),
                  subtitle: Text(item['error']?.toString() ?? 'Unknown error'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'discard'),
            child: const Text('DISCARD'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('CLOSE'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'retry'),
            child: const Text('TRY AGAIN'),
          ),
        ],
      ),
    );
    if (action == 'retry') {
      final synced = await OfflineQueueService.instance.retryFailed();
      if (synced > 0 && mounted) _fetchData(force: true);
    } else if (action == 'discard' && mounted) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Discard these changes?'),
          content: const Text(
              'They were never saved online, so they will be lost.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('CANCEL')),
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('DISCARD')),
          ],
        ),
      );
      if (sure == true) await OfflineQueueService.instance.discardFailed();
    }
  }

  @override
  Widget build(BuildContext context) {
    // First load only: show the spinner. Everything after that refreshes in
    // place (no blank-screen flash when navigating back).
    if (!_hasLoadedOnce) {
      return const HomeDashboardSkeleton();
    }

    final activityRows = _buildActivityRows(context);

    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => _fetchData(force: true),
          child: CustomScrollView(
            // Makes pull-to-refresh work even when content is short, and
            // across the whole screen (the old non-scrollable Column broke it).
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
              SliverToBoxAdapter(child: _buildBalanceSection(context)),
              SliverToBoxAdapter(child: _buildQuickAccessSection(context)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 12, 4),
                  child: _selectionMode
                      ? Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.close),
                              tooltip: 'Cancel selection',
                              onPressed: _exitSelectionMode,
                            ),
                            Expanded(
                              child: Text(
                                '${_selectedExpenseIds.length} selected',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.select_all),
                              tooltip: 'Select all',
                              onPressed: () {
                                final visible = Provider.of<ExpenseProvider>(
                                        context,
                                        listen: false)
                                    .expenses
                                    .take(10)
                                    .where((e) => !_hiddenActivityIds
                                        .contains(e.id.toString()))
                                    .map((e) => e.id)
                                    .toSet();
                                setState(() {
                                  if (visible.isNotEmpty &&
                                      visible
                                          .every(_selectedExpenseIds.contains)) {
                                    _selectedExpenseIds.removeAll(visible);
                                  } else {
                                    _selectedExpenseIds.addAll(visible);
                                  }
                                });
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Delete selected',
                              onPressed: _selectedExpenseIds.isEmpty
                                  ? null
                                  : () => _confirmDeleteSelected(
                                        Provider.of<ExpenseProvider>(context,
                                                listen: false)
                                            .expenses,
                                      ),
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Recent Activity',
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                TextButton(
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            const AllActivityScreen(),
                                      ),
                                    ).then((_) {
                                      if (mounted) _fetchData();
                                    });
                                  },
                                  child: const Text('See all'),
                                ),
                              ],
                            ),

                          ],
                        ),
                ),
              ),
              SliverToBoxAdapter(
                child: ValueListenableBuilder<int>(
                  valueListenable: OfflineQueueService.instance.pendingCount,
                  builder: (context, pending, _) {
                    if (pending == 0) return const SizedBox.shrink();
                    final theme = Theme.of(context);
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: theme.colorScheme.outlineVariant),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.cloud_off_outlined,
                                size: 18, color: theme.colorScheme.primary),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '$pending offline change${pending == 1 ? '' : 's'} waiting to sync',
                                style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600),
                              ),
                            ),
                            ValueListenableBuilder<bool>(
                              valueListenable:
                                  OfflineQueueService.instance.isSyncing,
                              builder: (context, syncing, _) {
                                if (syncing) {
                                  return const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  );
                                }
                                return TextButton(
                                  onPressed: () async {
                                    final synced = await OfflineQueueService
                                        .instance
                                        .flush();
                                    if (synced > 0 && mounted) {
                                      _fetchData(force: true);
                                    }
                                  },
                                  child: const Text('Sync now'),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: ValueListenableBuilder<int>(
                  valueListenable: OfflineQueueService.instance.failedCount,
                  builder: (context, failed, _) {
                    if (failed == 0) return const SizedBox.shrink();
                    final theme = Theme.of(context);
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.sync_problem_outlined,
                                size: 18,
                                color: theme.colorScheme.onErrorContainer),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                "$failed offline change${failed == 1 ? '' : 's'} couldn't be saved",
                                style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.onErrorContainer),
                              ),
                            ),
                            TextButton(
                              onPressed: _reviewFailedChanges,
                              child: const Text('Review'),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (_activeDraft != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0),
                    child: _buildDraftBanner(context),
                  ),
                ),
              if (activityRows.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildEmptyActivity(context),
                )
              else
                SliverList(
                  delegate: SliverChildListDelegate(activityRows),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 116)),
            ],
          ),
        ),
      ),
    );
  }
}
