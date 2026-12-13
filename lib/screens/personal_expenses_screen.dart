import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../database/expense.dart';
import '../models/expense_category.dart';
import '../providers/currency_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/user_provider.dart';
import '../theme/theme.dart';
import '../widgets/friend_quick_action_modal.dart';
import '../widgets/paid_breakdown_pie_card.dart';
import 'add_expense_screen.dart';
import 'expense_details_screen.dart';

/// Friend-style detail view for your own account: lists only solo personal
/// expenses (no settlements or owe/get balances) and a category summary.
class PersonalExpensesScreen extends StatefulWidget {
  const PersonalExpensesScreen({super.key});

  @override
  State<PersonalExpensesScreen> createState() => _PersonalExpensesScreenState();
}

class _PersonalExpensesScreenState extends State<PersonalExpensesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _selectionMode = false;
  final Set<int> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final exp = Provider.of<ExpenseProvider>(context, listen: false);
    await Future.wait([
      exp.fetchExpenses(force: true),
      exp.fetchUserOverallBalances(force: true),
    ]);
  }

  void _openQuickPersonalExpense() {
    FriendQuickActionModal.showPersonal(
      context,
      onExpenseAdded: () {
        if (mounted) _refresh();
      },
    );
  }

  void _openFullPersonalExpense() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const AddExpenseScreen(initialPersonalMode: true),
      ),
    ).then((_) {
      if (mounted) _refresh();
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelectAll(List<Expense> items) {
    final allIds = items.where((e) => e.id > 0).map((e) => e.id).toSet();
    setState(() {
      if (allIds.isNotEmpty && allIds.every(_selectedIds.contains)) {
        _selectedIds.removeAll(allIds);
      } else {
        _selectedIds.addAll(allIds);
      }
    });
  }

  Future<void> _confirmDeleteSelected() async {
    if (_selectedIds.isEmpty) return;
    final count = _selectedIds.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $count Expense${count == 1 ? '' : 's'}'),
        content: Text(
          'Delete $count selected personal expense${count == 1 ? '' : 's'}?',
        ),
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
    if (confirmed != true || !mounted) return;

    final expProvider = Provider.of<ExpenseProvider>(context, listen: false);
    final ids = _selectedIds.toList();
    _exitSelectionMode();
    final deleted = await expProvider.deleteExpenses(ids);
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          deleted > 0
              ? 'Deleted $deleted expense${deleted == 1 ? '' : 's'}'
              : (expProvider.lastDeleteError ?? 'Could not delete expenses'),
        ),
      ),
    );
  }

  IconData _categoryIcon(ExpenseCategory cat) {
    switch (cat) {
      case ExpenseCategory.food:
        return Icons.restaurant;
      case ExpenseCategory.transportation:
        return Icons.directions_car;
      case ExpenseCategory.entertainment:
        return Icons.movie;
      case ExpenseCategory.shopping:
        return Icons.shopping_bag;
      case ExpenseCategory.utilities:
        return Icons.bolt;
      case ExpenseCategory.rent:
        return Icons.home;
      case ExpenseCategory.other:
        return Icons.receipt_long;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final primaryColor = colorScheme.primary;
    final onPrimaryColor = colorScheme.onPrimary;
    final currencyProvider = context.watch<CurrencyProvider>();
    final expenseProvider = context.watch<ExpenseProvider>();
    final userData = context.watch<UserProvider>().userData;

    final rawName = userData?['full_name']?.toString().trim() ?? '';
    final rawUsername = userData?['username']?.toString().trim() ?? '';
    final titleName = rawName.isNotEmpty
        ? rawName
        : (rawUsername.isNotEmpty ? rawUsername : 'Personal Expenses');

    final personalExpenses = expenseProvider.expenses
        .where((e) => !e.isSettlement && expenseProvider.isPersonalExpense(e))
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    final monthTotal = expenseProvider.personalSpendThisMonth();
    final homeCode = currencyProvider.currencyCode;
    final homeTotal = personalExpenses
        .where((e) => e.currency == homeCode)
        .fold<double>(0.0, (sum, e) => sum + e.totalAmount);

    return PopScope(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectionMode) _exitSelectionMode();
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
                title: Text('${_selectedIds.length} selected'),
                actions: [
                  IconButton(
                    icon: const Icon(Icons.select_all),
                    tooltip: 'Select all',
                    onPressed: () => _toggleSelectAll(personalExpenses),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: 'Delete selected',
                    onPressed:
                        _selectedIds.isEmpty ? null : _confirmDeleteSelected,
                  ),
                ],
              )
            : AppBar(
                backgroundColor: primaryColor,
                foregroundColor: onPrimaryColor,
                iconTheme: IconThemeData(color: onPrimaryColor),
                titleTextStyle:
                    theme.textTheme.titleLarge?.copyWith(color: onPrimaryColor),
                title: Text(titleName),
                actions: [
                  IconButton(
                    icon: const Icon(Icons.receipt_long_outlined),
                    tooltip: 'Full Personal Expense / Receipt Scan',
                    onPressed: _openFullPersonalExpense,
                  ),
                ],
                bottom: TabBar(
                  controller: _tabController,
                  indicatorColor: onPrimaryColor,
                  dividerColor: onPrimaryColor,
                  labelColor: onPrimaryColor,
                  unselectedLabelColor:
                      onPrimaryColor.withAlpha((0.7 * 255).round()),
                  tabs: const [
                    Tab(text: 'EXPENSES'),
                    Tab(text: 'SUMMARY'),
                  ],
                ),
              ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Column(
              children: [
                // Personal spending summary header card (no settlements/balances)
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
                              'This month',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              currencyProvider.format(monthTotal),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                                color: colorScheme.onSurface,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'All time (${personalExpenses.length})',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              currencyProvider.format(homeTotal),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _openQuickPersonalExpense,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Add personal expense'),
                            style: FilledButton.styleFrom(
                              backgroundColor: primaryColor,
                              foregroundColor: onPrimaryColor,
                              minimumSize: const Size.fromHeight(46),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      // EXPENSES TAB
                      personalExpenses.isEmpty
                          ? const Center(
                              child: Text('No personal expenses yet'),
                            )
                          : RefreshIndicator(
                              onRefresh: _refresh,
                              child: _buildGroupedExpensesList(
                                context,
                                personalExpenses,
                                currencyProvider,
                              ),
                            ),

                      // SUMMARY TAB
                      SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: _buildSummaryTab(
                          context,
                          personalExpenses,
                          currencyProvider,
                          homeCode,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroupedExpensesList(
    BuildContext context,
    List<Expense> items,
    CurrencyProvider currencyProvider,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final Map<String, List<Expense>> grouped = {};
    for (final e in items) {
      final monthKey = DateFormat('MMMM yyyy').format(e.date);
      grouped.putIfAbsent(monthKey, () => []).add(e);
    }

    final rows = <Object>[];
    for (final entry in grouped.entries) {
      rows.add(entry.key);
      rows.addAll(entry.value);
    }

    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        if (row is String) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 16, 6),
            child: Text(
              row,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          );
        }

        final exp = row as Expense;
        final cat = ExpenseCategory.fromId(exp.categoryId);
        final catColors =
            AppPalette.categoryColorsFor(cat.label, theme.brightness);
        final selected = _selectedIds.contains(exp.id);

        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: catColors.background,
              child: Icon(_categoryIcon(cat), color: catColors.foreground),
            ),
            title: Text(
              exp.description,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${cat.label} · ${DateFormat.MMMd().format(exp.date)}',
              style: TextStyle(color: colorScheme.onSurfaceVariant),
            ),
            trailing: _selectionMode
                ? Checkbox(
                    value: selected,
                    onChanged: (_) {
                      setState(() {
                        if (selected) {
                          _selectedIds.remove(exp.id);
                        } else {
                          _selectedIds.add(exp.id);
                        }
                      });
                    },
                  )
                : Text(
                    currencyProvider.formatIn(exp.totalAmount, exp.currency),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
            onTap: () {
              if (_selectionMode) {
                setState(() {
                  if (selected) {
                    _selectedIds.remove(exp.id);
                  } else {
                    _selectedIds.add(exp.id);
                  }
                });
                return;
              }
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ExpenseDetailsScreen(expense: exp),
                ),
              ).then((_) {
                if (mounted) _refresh();
              });
            },
            onLongPress: exp.id > 0
                ? () {
                    setState(() {
                      _selectionMode = true;
                      _selectedIds.add(exp.id);
                    });
                  }
                : null,
          ),
        );
      },
    );
  }

  Widget _buildSummaryTab(
    BuildContext context,
    List<Expense> items,
    CurrencyProvider currencyProvider,
    String homeCode,
  ) {
    final brightness = Theme.of(context).brightness;
    final homeItems = items.where((e) => e.currency == homeCode).toList();
    final Map<ExpenseCategory, double> byCat = {};
    double total = 0.0;
    for (final e in homeItems) {
      final cat = ExpenseCategory.fromId(e.categoryId);
      byCat[cat] = (byCat[cat] ?? 0.0) + e.totalAmount;
      total += e.totalAmount;
    }

    final slices = byCat.entries.map((entry) {
      final colors = AppPalette.categoryColorsFor(entry.key.label, brightness);
      return PaidSlice(
        label: entry.key.label,
        amount: entry.value,
        color: colors.foreground,
      );
    }).toList()
      ..sort((a, b) => b.amount.compareTo(a.amount));

    return PaidBreakdownPieCard(
      title: 'Personal Spending by Category',
      totalExpensesCount: homeItems.length,
      totalAmount: total,
      formatAmount: (v) => currencyProvider.formatIn(v, homeCode),
      slices: slices,
    );
  }
}
