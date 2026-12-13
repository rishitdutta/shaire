import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/expense.dart';
import '../providers/currency_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import '../services/supabase_batch.dart';
import '../theme/theme.dart';
import 'expense_details_screen.dart';

enum ActivityScopeFilter { all, friends, groups }

enum ActivityTypeFilter { all, expenses, settlements }

enum ActivityDateFilter { all, today, last7Days, last30Days, custom }

class AllActivityScreen extends StatefulWidget {
  const AllActivityScreen({super.key});

  @override
  State<AllActivityScreen> createState() => _AllActivityScreenState();
}

class _AllActivityScreenState extends State<AllActivityScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  ActivityScopeFilter _scopeFilter = ActivityScopeFilter.all;
  ActivityTypeFilter _typeFilter = ActivityTypeFilter.all;
  ActivityDateFilter _dateFilter = ActivityDateFilter.all;
  String? _selectedFriendId;
  int? _selectedGroupId;
  DateTimeRange? _customDateRange;
  final Map<int, Set<String>> _participantsByExpense = {};
  bool _selectionMode = false;
  final Set<int> _selectedExpenseIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadFilterMetadata();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadFilterMetadata() async {
    if (!mounted) return;
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    final groupProvider = Provider.of<GroupProvider>(context, listen: false);
    final expenseProvider =
        Provider.of<ExpenseProvider>(context, listen: false);

    if (friendProvider.friends.isEmpty) {
      friendProvider.fetchFriendsAndRequests();
    }
    if (groupProvider.groups.isEmpty) {
      groupProvider.fetchGroups();
    }

    if (expenseProvider.participantIdsByExpense.isNotEmpty) {
      setState(() {
        _participantsByExpense
          ..clear()
          ..addAll(expenseProvider.participantIdsByExpense);
      });
      return;
    }

    final expenseIds = expenseProvider.expenses.map((e) => e.id).toList();
    if (expenseIds.isEmpty) return;

    try {
      final rows = await SupabaseBatch.inChunks(
          expenseIds,
          (c) => Supabase.instance.client
              .from('expense_participants')
              .select('expense_id, user_id')
              .inFilter('expense_id', c));
      if (!mounted) return;
      setState(() {
        _participantsByExpense.clear();
        for (final r in rows) {
          final expId = r['expense_id'] as int;
          final uid = r['user_id']?.toString();
          if (uid != null) {
            (_participantsByExpense[expId] ??= {}).add(uid);
          }
        }
      });
    } catch (_) {}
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
      await expProvider.fetchUserOverallBalances(force: true);
      if (mounted) {
        await Provider.of<FriendProvider>(context, listen: false)
            .fetchFriendsAndRequests(force: true);
      }
      await _refresh();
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

  void _toggleSelectAll(List<Expense> visibleExpenses) {
    setState(() {
      final visibleIds = visibleExpenses.map((e) => e.id).toSet();
      if (visibleIds.isNotEmpty &&
          visibleIds.every(_selectedExpenseIds.contains)) {
        _selectedExpenseIds.removeAll(visibleIds);
      } else {
        _selectedExpenseIds.addAll(visibleIds);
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
      await _refresh();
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

  void _showExpenseContextMenu(Expense expense) {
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
                _enterSelectionMode(expense.id);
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
                _confirmDeleteExpense(expense);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    await Provider.of<ExpenseProvider>(context, listen: false)
        .fetchExpenses(force: true);
    await _loadFilterMetadata();
  }

  bool get _hasActiveFilters =>
      _scopeFilter != ActivityScopeFilter.all ||
      _typeFilter != ActivityTypeFilter.all ||
      _dateFilter != ActivityDateFilter.all ||
      _selectedFriendId != null ||
      _selectedGroupId != null;

  void _clearFilters() {
    setState(() {
      _scopeFilter = ActivityScopeFilter.all;
      _typeFilter = ActivityTypeFilter.all;
      _dateFilter = ActivityDateFilter.all;
      _selectedFriendId = null;
      _selectedGroupId = null;
      _customDateRange = null;
    });
  }

  Future<void> _pickDateFilter() async {
    final choice = await showModalBottomSheet<ActivityDateFilter>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Filter by Date',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.all_inclusive),
              title: const Text('All time'),
              onTap: () => Navigator.pop(ctx, ActivityDateFilter.all),
            ),
            ListTile(
              leading: const Icon(Icons.today),
              title: const Text('Today'),
              onTap: () => Navigator.pop(ctx, ActivityDateFilter.today),
            ),
            ListTile(
              leading: const Icon(Icons.date_range),
              title: const Text('Last 7 days'),
              onTap: () => Navigator.pop(ctx, ActivityDateFilter.last7Days),
            ),
            ListTile(
              leading: const Icon(Icons.calendar_month),
              title: const Text('Last 30 days'),
              onTap: () => Navigator.pop(ctx, ActivityDateFilter.last30Days),
            ),
            ListTile(
              leading: const Icon(Icons.edit_calendar),
              title: const Text('Custom date range'),
              onTap: () => Navigator.pop(ctx, ActivityDateFilter.custom),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == ActivityDateFilter.custom) {
      final now = DateTime.now();
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime(now.year + 1, 12, 31),
        initialDateRange: _customDateRange,
      );
      if (picked != null && mounted) {
        setState(() {
          _dateFilter = ActivityDateFilter.custom;
          _customDateRange = picked;
        });
      }
    } else {
      setState(() {
        _dateFilter = choice;
        _customDateRange = null;
      });
    }
  }

  Future<void> _pickFriendFilter() async {
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    final friends = friendProvider.friends;
    final picked = await showModalBottomSheet<String?>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Filter by Friend',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.people_outline),
              title: const Text('All friends (direct expenses)'),
              onTap: () => Navigator.pop(ctx, '__ALL_DIRECT__'),
            ),
            if (friends.isNotEmpty)
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: friends.length,
                  itemBuilder: (_, i) {
                    final f = friends[i];
                    final targetId =
                        (f['linked_user_id'] ?? f['id']).toString();
                    final name =
                        f['full_name'] ?? f['username'] ?? 'Friend';
                    return ListTile(
                      leading: const Icon(Icons.person_outline),
                      title: Text(name),
                      onTap: () => Navigator.pop(ctx, targetId),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _scopeFilter = ActivityScopeFilter.friends;
      _selectedGroupId = null;
      _selectedFriendId = picked == '__ALL_DIRECT__' ? null : picked;
    });
  }

  Future<void> _pickGroupFilter() async {
    final groupProvider = Provider.of<GroupProvider>(context, listen: false);
    final groups = groupProvider.groups;
    final picked = await showModalBottomSheet<int?>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Filter by Group',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.groups_outlined),
              title: const Text('All groups'),
              onTap: () => Navigator.pop(ctx, -1),
            ),
            if (groups.isNotEmpty)
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: groups.length,
                  itemBuilder: (_, i) {
                    final g = groups[i];
                    return ListTile(
                      leading: const Icon(Icons.group_outlined),
                      title: Text(g['name'] ?? 'Group'),
                      onTap: () => Navigator.pop(ctx, g['id'] as int),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _scopeFilter = ActivityScopeFilter.groups;
      _selectedFriendId = null;
      _selectedGroupId = picked == -1 ? null : picked;
    });
  }

  String _dateFilterLabel() {
    switch (_dateFilter) {
      case ActivityDateFilter.all:
        return 'Date';
      case ActivityDateFilter.today:
        return 'Today';
      case ActivityDateFilter.last7Days:
        return 'Last 7d';
      case ActivityDateFilter.last30Days:
        return 'Last 30d';
      case ActivityDateFilter.custom:
        if (_customDateRange == null) return 'Custom';
        final fmt = DateFormat('MMM d');
        return '${fmt.format(_customDateRange!.start)} - ${fmt.format(_customDateRange!.end)}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final expenseProvider = Provider.of<ExpenseProvider>(context);
    final currencyProvider = Provider.of<CurrencyProvider>(context);
    final friendProvider = Provider.of<FriendProvider>(context);
    final groupProvider = Provider.of<GroupProvider>(context);
    final theme = Theme.of(context);

    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final query = _searchQuery.trim().toLowerCase();

    final filteredExpenses = expenseProvider.expenses.where((expense) {
      if (query.isNotEmpty) {
        final matchesText =
            expense.description.toLowerCase().contains(query) ||
                expense.categoryName.toLowerCase().contains(query);
        if (!matchesText) return false;
      }

      if (_typeFilter == ActivityTypeFilter.expenses && expense.isSettlement) {
        return false;
      }
      if (_typeFilter == ActivityTypeFilter.settlements &&
          !expense.isSettlement) {
        return false;
      }

      if (_scopeFilter == ActivityScopeFilter.friends) {
        if (_selectedFriendId != null) {
          final parts = _participantsByExpense[expense.id];
          final hasFriend = (parts != null && parts.contains(_selectedFriendId)) ||
              expense.createdBy == _selectedFriendId;
          if (!hasFriend) return false;
        } else if (expense.groupId != null) {
          return false;
        }
      } else if (_scopeFilter == ActivityScopeFilter.groups) {
        if (expense.groupId == null) return false;
        if (_selectedGroupId != null && expense.groupId != _selectedGroupId) {
          return false;
        }
      }

      final expDate =
          DateTime(expense.date.year, expense.date.month, expense.date.day);
      switch (_dateFilter) {
        case ActivityDateFilter.all:
          break;
        case ActivityDateFilter.today:
          if (expDate != todayStart) return false;
          break;
        case ActivityDateFilter.last7Days:
          if (expDate.isBefore(todayStart.subtract(const Duration(days: 6)))) {
            return false;
          }
          break;
        case ActivityDateFilter.last30Days:
          if (expDate.isBefore(todayStart.subtract(const Duration(days: 29)))) {
            return false;
          }
          break;
        case ActivityDateFilter.custom:
          if (_customDateRange != null) {
            final start = DateTime(_customDateRange!.start.year,
                _customDateRange!.start.month, _customDateRange!.start.day);
            final end = DateTime(_customDateRange!.end.year,
                _customDateRange!.end.month, _customDateRange!.end.day);
            if (expDate.isBefore(start) || expDate.isAfter(end)) return false;
          }
          break;
      }

      return true;
    }).toList();

    final Map<int, String> groupNamesById = {
      for (final g in groupProvider.groups)
        g['id'] as int: (g['name'] ?? 'Group').toString(),
    };
    final grouped = <String, List<Expense>>{};
    for (final expense in filteredExpenses) {
      final key = _formatDateKey(expense.date);
      (grouped[key] ??= []).add(expense);
    }

    final sortedDates = grouped.keys.toList()
      ..sort((a, b) {
        if (a == 'Today') return -1;
        if (b == 'Today') return 1;
        if (a == 'Yesterday') return -1;
        if (b == 'Yesterday') return 1;
        final da = DateFormat('MMM d, yyyy').tryParse(a);
        final db = DateFormat('MMM d, yyyy').tryParse(b);
        if (da != null && db != null) return db.compareTo(da);
        return b.compareTo(a);
      });

    String friendChipLabel = 'Friend';
    if (_scopeFilter == ActivityScopeFilter.friends) {
      if (_selectedFriendId != null) {
        final f = friendProvider.friends
            .where((fr) =>
                (fr['linked_user_id'] ?? fr['id']).toString() ==
                _selectedFriendId)
            .firstOrNull;
        friendChipLabel =
            f?['full_name'] ?? f?['username'] ?? 'Selected friend';
      } else {
        friendChipLabel = 'Direct';
      }
    }

    String groupChipLabel = 'Group';
    if (_scopeFilter == ActivityScopeFilter.groups) {
      if (_selectedGroupId != null) {
        final g = groupProvider.groups
            .where((gr) => gr['id'] == _selectedGroupId)
            .firstOrNull;
        groupChipLabel = g?['name'] ?? 'Selected group';
      } else {
        groupChipLabel = 'All groups';
      }
    }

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
                  onPressed: () => _toggleSelectAll(filteredExpenses),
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
              title: const Text('All Activity'),
            ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search by description or category',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                isDense: true,
              ),
              onChanged: (value) => setState(() => _searchQuery = value),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                FilterChip(
                  label: const Text('All'),
                  selected: !_hasActiveFilters,
                  onSelected: (_) => _clearFilters(),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('Expenses'),
                  selected: _typeFilter == ActivityTypeFilter.expenses,
                  onSelected: (selected) => setState(() {
                    _typeFilter = selected
                        ? ActivityTypeFilter.expenses
                        : ActivityTypeFilter.all;
                  }),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('Settlements'),
                  selected: _typeFilter == ActivityTypeFilter.settlements,
                  onSelected: (selected) => setState(() {
                    _typeFilter = selected
                        ? ActivityTypeFilter.settlements
                        : ActivityTypeFilter.all;
                  }),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  avatar: const Icon(Icons.person_outline, size: 16),
                  label: Text(friendChipLabel),
                  selected: _scopeFilter == ActivityScopeFilter.friends,
                  onSelected: (_) => _pickFriendFilter(),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  avatar: const Icon(Icons.group_outlined, size: 16),
                  label: Text(groupChipLabel),
                  selected: _scopeFilter == ActivityScopeFilter.groups,
                  onSelected: (_) => _pickGroupFilter(),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  avatar: const Icon(Icons.calendar_today, size: 15),
                  label: Text(_dateFilterLabel()),
                  selected: _dateFilter != ActivityDateFilter.all,
                  onSelected: (_) => _pickDateFilter(),
                ),
                if (_hasActiveFilters) ...[
                  const SizedBox(width: 8),
                  ActionChip(
                    avatar: const Icon(Icons.close, size: 16),
                    label: const Text('Clear'),
                    onPressed: _clearFilters,
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: sortedDates.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(32, 80, 32, 32),
                          child: Column(
                            children: [
                              Icon(
                                Icons.receipt_long_outlined,
                                size: 56,
                                color: theme.colorScheme.outline,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                (query.isEmpty && !_hasActiveFilters)
                                    ? 'No activity yet'
                                    : 'No matching activity',
                                style: theme.textTheme.titleMedium,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                (query.isEmpty && !_hasActiveFilters)
                                    ? 'Expenses you add or participate in will appear here.'
                                    : 'Try adjusting your search or filters.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: sortedDates.length,
                      itemBuilder: (context, dateIndex) {
                        final dateKey = sortedDates[dateIndex];
                        final items = grouped[dateKey]!;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
                              child: Text(
                                dateKey,
                                style: theme.textTheme.titleSmall!.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            for (final expense in items)
                              Card(
                                margin: const EdgeInsets.symmetric(
                                    horizontal: 16.0, vertical: 4.0),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () {
                                    if (_selectionMode) {
                                      setState(() {
                                        if (_selectedExpenseIds
                                            .contains(expense.id)) {
                                          _selectedExpenseIds
                                              .remove(expense.id);
                                        } else {
                                          _selectedExpenseIds.add(expense.id);
                                        }
                                      });
                                      return;
                                    }
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => ExpenseDetailsScreen(
                                            expense: expense),
                                      ),
                                    ).then((_) {
                                      if (mounted) _refresh();
                                    });
                                  },
                                  onLongPress: () {
                                    HapticFeedback.lightImpact();
                                    if (_selectionMode) {
                                      setState(() {
                                        if (_selectedExpenseIds
                                            .contains(expense.id)) {
                                          _selectedExpenseIds
                                              .remove(expense.id);
                                        } else {
                                          _selectedExpenseIds.add(expense.id);
                                        }
                                      });
                                    } else {
                                      _showExpenseContextMenu(expense);
                                    }
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 12),
                                    child: Row(
                                      children: [
                                        if (_selectionMode)
                                          Checkbox(
                                            value: _selectedExpenseIds
                                                .contains(expense.id),
                                            onChanged: (val) {
                                              setState(() {
                                                if (val == true) {
                                                  _selectedExpenseIds
                                                      .add(expense.id);
                                                } else {
                                                  _selectedExpenseIds
                                                      .remove(expense.id);
                                                }
                                              });
                                            },
                                          ),
                                        Builder(builder: (context) {
                                          final badge = AppPalette.categoryColors(
                                            context,
                                            expense.categoryName,
                                            isSettlement: expense.isSettlement,
                                          );
                                          return CircleAvatar(
                                            radius: 20,
                                            backgroundColor: badge.background,
                                            child: Icon(
                                              expense.isSettlement
                                                  ? Icons.handshake
                                                  : _getCategoryIcon(
                                                      expense.categoryName),
                                              color: badge.foreground,
                                            ),
                                          );
                                        }),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                expense.description,
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.bold),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              Text(
                                                '${expenseProvider.isPersonalExpense(expense) ? 'Personal' : expenseProvider.payerLabelFor(expense)} • ${expense.categoryName}${expense.groupId != null && groupNamesById.containsKey(expense.groupId) ? ' • ${groupNamesById[expense.groupId]}' : ''}',
                                                style:
                                                    theme.textTheme.bodySmall,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            currencyProvider.formatIn(
                                                expense.totalAmount,
                                                expense.currency),
                                            style: const TextStyle(
                                                fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    ),
    );
  }
}
