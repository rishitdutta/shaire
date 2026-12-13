import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shaire/providers/prediction_provider.dart';
import '../providers/currency_provider.dart';
import '../widgets/draft_expense_card.dart';
import '../widgets/friend_quick_action_modal.dart';
import '../widgets/weekly_spending_chart.dart';
import '../widgets/category_breakdown_list.dart';
import '../widgets/loading_spinner.dart';
import '../database/expense.dart';
import '../providers/expense_provider.dart';
import 'package:intl/intl.dart';
import 'package:shaire/services/logger_service.dart';
import '../services/expense_draft_service.dart';
import '../theme/theme.dart';
import 'home_screen.dart' show routeObserver;
import 'add_expense_screen.dart';
import 'expense_details_screen.dart';

class ExpensesScreen extends StatefulWidget {
  final bool showAppBar;
  final bool initialPersonalFilter;

  const ExpensesScreen({
    super.key,
    this.showAppBar = false,
    this.initialPersonalFilter = false,
  });

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

enum _RecentFilter { all, personal, shared }

class _ExpensesScreenState extends State<ExpensesScreen> with RouteAware {
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  double _expenseChangePercent = 0;
  // A "-100%" against an empty week is noise, not a trend.
  bool _hasThisWeekSpend = false;
  List<List<double>> _weeklyExpensesData = [];
  List<String> _weekLabels = [];
  int _currentWeekIndex = 0;
  double _maxChartExpense = 50.0;
  List<Map<String, dynamic>> _cachedCategories = [];
  String _highestCategory = 'Unknown';
  String _lowestCategory = 'Unknown';
  List<Expense> _cachedRecentExpenses = [];
  List<Expense>? _lastProcessedExpenses;
  ExpenseDraft? _activeDraft;
  _RecentFilter _recentFilter = _RecentFilter.all;

  @override
  void initState() {
    super.initState();
    if (widget.initialPersonalFilter) {
      _recentFilter = _RecentFilter.personal;
    }

    // Load cached data and drafts first, then fetch if needed
    _loadDataAndFetch();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    routeObserver.subscribe(this, ModalRoute.of(context)! as PageRoute);
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    super.dispose();
  }

  /// Come back into view (new expense added, details popped) — refresh
  /// silently in place instead of showing a full-screen loader.
  @override
  void didPopNext() {
    super.didPopNext();
    _checkDraft();
    _fetchExpenses();
  }

  Future<void> _checkDraft() async {
    final draft = await ExpenseDraftService.getDraft();
    if (mounted) {
      setState(() {
        _activeDraft = draft;
      });
    }
  }

  Future<void> _loadDataAndFetch() async {
    final predictionProvider =
        Provider.of<PredictionProvider>(context, listen: false);

    // First load cached predictions & draft
    await Future.wait([
      predictionProvider.loadCachedPredictions(),
      _checkDraft(),
    ]);

    // Then fetch fresh expenses & predictions if needed
    await _fetchExpenses();
  }

  Future<void> _fetchExpenses() async {
    if (!_hasLoadedOnce) setState(() => _isLoading = true);

    try {
      final expenseProvider =
          Provider.of<ExpenseProvider>(context, listen: false);
      final predictionProvider =
          Provider.of<PredictionProvider>(context, listen: false);
      await expenseProvider.fetchExpenses();

      if (!mounted) return;
      _processExpensesData(expenseProvider.expenses);
      setState(() {
        _isLoading = false;
        _hasLoadedOnce = true;
      });

      // Fetch predictions in the background without blocking the expenses UI
      if (predictionProvider.needsRefresh) {
        predictionProvider.fetchPredictions(expenseProvider.mySpending());
      }
    } catch (e) {
      LoggerService.error(
          'Error fetching expenses or processing predictions', e);
      if (mounted) {
        setState(() {
          _isLoading = false;
          _hasLoadedOnce = true;
        });
      }
    }
  }

  // Pull-to-refresh handler that forces prediction refresh
  Future<void> _refreshWithForcedUpdate() async {
    try {
      final expenseProvider =
          Provider.of<ExpenseProvider>(context, listen: false);
      final predictionProvider =
          Provider.of<PredictionProvider>(context, listen: false);
      await expenseProvider.fetchExpenses(force: true);

      await predictionProvider.fetchPredictions(expenseProvider.mySpending(),
          forceRefresh: true);

      if (!mounted) return;
      _processExpensesData(expenseProvider.expenses);
      setState(() {});
    } catch (e) {
      LoggerService.error('Error refreshing data', e);
    }
  }

  void _processExpensesData(List<Expense> allExpenses) {
    // Spending means your own share of each bill (what Splitwise shows), not
    // the whole bill, and only in your currency: amounts in different
    // currencies can't be added up.
    final expenseProvider =
        Provider.of<ExpenseProvider>(context, listen: false);
    final home = CurrencyProvider.homeCode;
    final expenses = allExpenses
        .where((e) => !e.isSettlement && e.currency == home)
        .toList();
    double spent(Expense e) => expenseProvider.myShareOf(e);
    _lastProcessedExpenses = expenses;
    final now = DateTime.now();

    // Generate week labels for the last 2 weeks and 2 future weeks
    _weekLabels = [];
    final weeklyData = List<double>.filled(5, 0); // 5 weeks total
    _currentWeekIndex = 2; // "This week" index is in the middle

    for (int i = -2; i <= 2; i++) {
      final weekLabel = i == 0
          ? 'This week'
          : i == -1
              ? 'Last week'
              : i < 0
                  ? '${i.abs()}w ago'
                  : 'In ${i}w';
      _weekLabels.add(weekLabel);
    }

    // Group expenses by week
    for (var expense in expenses) {
      final weekDiff = _getWeekDifference(expense.date, now);
      if (weekDiff >= -2 && weekDiff <= 0) {
        final index = weekDiff + 2; // Convert to array index (0-2)
        weeklyData[index] += spent(expense);
      }
    }

    // Calculate week-over-week change percentage
    _hasThisWeekSpend = weeklyData[2] > 0;
    if (weeklyData[1] > 0 && _hasThisWeekSpend) {
      _expenseChangePercent =
          ((weeklyData[2] - weeklyData[1]) / weeklyData[1]) * 100;
    } else {
      _expenseChangePercent = 0;
    }

    _weeklyExpensesData = [weeklyData];

    // Update future predictions in weekly data
    final predictionProvider =
        Provider.of<PredictionProvider>(context, listen: false);
    if (!predictionProvider.hasError &&
        predictionProvider.futurePredictions.isNotEmpty) {
      final daysUntilNextMonday = 8 - now.weekday;
      final startOfNextWeek =
          DateTime(now.year, now.month, now.day + daysUntilNextMonday);
      final startOfWeekAfterNext = startOfNextWeek.add(const Duration(days: 7));
      final startOfTwoWeeksAfterNext =
          startOfWeekAfterNext.add(const Duration(days: 7));

      double nextWeekPredictedTotal = 0;
      double weekAfterNextPredictedTotal = 0;

      for (final prediction in predictionProvider.futurePredictions) {
        final predictionDate = prediction.date;
        if (!predictionDate.isBefore(startOfNextWeek) &&
            predictionDate.isBefore(startOfWeekAfterNext)) {
          nextWeekPredictedTotal += prediction.predictedAmount;
        } else if (!predictionDate.isBefore(startOfWeekAfterNext) &&
            predictionDate.isBefore(startOfTwoWeeksAfterNext)) {
          weekAfterNextPredictedTotal += prediction.predictedAmount;
        }
      }

      _weeklyExpensesData[0][3] = nextWeekPredictedTotal; // In 1w
      _weeklyExpensesData[0][4] = weekAfterNextPredictedTotal; // In 2w
    }

    // Precompute chart max expense
    if (_weeklyExpensesData.isNotEmpty && _weeklyExpensesData[0].isNotEmpty) {
      final maxVal =
          _weeklyExpensesData[0].reduce((max, v) => v > max ? v : max);
      _maxChartExpense = maxVal > 0 ? maxVal * 1.2 : 50.0;
    } else {
      _maxChartExpense = 50.0;
    }

    // Precompute category breakdown and spending insights
    final Map<String, double> categoryTotals = {};
    double totalAmount = 0;
    for (var expense in expenses) {
      String category = _getCategoryName(expense.categoryId);
      final amount = spent(expense);
      if (amount <= 0) continue;
      categoryTotals.update(category, (val) => val + amount,
          ifAbsent: () => amount);
      totalAmount += amount;
    }

    _cachedCategories = categoryTotals.entries.map((entry) {
      int percent =
          totalAmount > 0 ? ((entry.value / totalAmount) * 100).round() : 0;
      return {
        'name': entry.key,
        'amount': entry.value,
        'percent': percent,
        'icon': _getCategoryIcon(entry.key),
      };
    }).toList()
      ..sort((a, b) => (b['amount'] as num).compareTo(a['amount'] as num));

    String highCat = 'Unknown';
    String lowCat = 'Unknown';
    double highestAmount = 0;
    double lowestAmount = double.infinity;

    categoryTotals.forEach((category, amount) {
      if (amount > highestAmount) {
        highestAmount = amount;
        highCat = category;
      }
      if (amount < lowestAmount && amount > 0) {
        lowestAmount = amount;
        lowCat = category;
      }
    });
    _highestCategory = highCat;
    _lowestCategory = lowCat;

    // Precompute recent expenses (top 12 sorted by date so Personal/Shared filters have items)
    _cachedRecentExpenses = (allExpenses.where((e) => !e.isSettlement).toList()
          ..sort((a, b) => b.date.compareTo(a.date)))
        .take(12)
        .toList();
  }

  // Helper to get week number from date
  int _getWeekNumber(DateTime date) {
    final firstDayOfYear = DateTime(date.year, 1, 1);
    final dayOfYear = date.difference(firstDayOfYear).inDays;
    return (dayOfYear / 7).floor() + 1;
  }

  // Helper to get week difference between two dates
  int _getWeekDifference(DateTime date1, DateTime date2) {
    final week1 = _getWeekNumber(date1);
    final week2 = _getWeekNumber(date2);
    return date1.year == date2.year
        ? week1 - week2
        : ((date1.year - date2.year) * 52) + (week1 - week2);
  }

  // Add a new method to build the prediction section
  Widget _buildPredictions(
      BuildContext context, CurrencyProvider currencyProvider) {
    final predictionProvider = Provider.of<PredictionProvider>(context);

    if (predictionProvider.isLoading) {
      return Card(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: const Padding(
          padding: EdgeInsets.all(16.0),
          child: LoadingSpinner(
            compact: true,
            initialMessage: 'Generating AI spending forecast...',
            wakeUpMessage: 'Please wait as the AI backend wakes up...',
          ),
        ),
      );
    }

    if (predictionProvider.hasError) {
      // An error card with no way out is a dead end — give it a retry.
      return Card(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.error_outline,
                      size: 20, color: Theme.of(context).colorScheme.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('AI forecast unavailable',
                        style: Theme.of(context).textTheme.titleMedium),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                predictionProvider.errorMessage,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  onPressed: () {
                    final expenses =
                        Provider.of<ExpenseProvider>(context, listen: false)
                            .mySpending();
                    predictionProvider.fetchPredictions(expenses,
                        forceRefresh: true);
                  },
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Try again'),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final futurePredictions = predictionProvider.futurePredictions;

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Predicted Spending',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    'AI Powered',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            // Monthly prediction summary
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Monthly prediction',
                        style: TextStyle(
                          fontSize: 14,
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        currencyProvider
                            .format(predictionProvider.totalPredictedSpending),
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        ),
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'Daily average',
                        style: TextStyle(
                          fontSize: 14,
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        currencyProvider
                            .format(predictionProvider.averageDailySpending),
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Next 14 Days Forecast',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            futurePredictions.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16.0),
                      child: Text('No prediction data available'),
                    ),
                  )
                : Column(
                    children: futurePredictions.take(7).map((prediction) {
                      final date = prediction.date;
                      final formattedDate = _formatPredictionDate(date);

                      return _buildPredictionItem(
                        context,
                        currencyProvider,
                        formattedDate,
                        prediction.predictedAmount,
                      );
                    }).toList(),
                  ),
          ],
        ),
      ),
    );
  }

  // Helper method to format prediction dates
  String _formatPredictionDate(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final dateToCheck = DateTime(date.year, date.month, date.day);

    if (dateToCheck == today) {
      return 'Today';
    } else if (dateToCheck == tomorrow) {
      return 'Tomorrow';
    } else {
      return DateFormat('EEE, MMM d').format(date); // "Mon, Apr 8"
    }
  }

  // Helper method to build a single prediction item
  Widget _buildPredictionItem(BuildContext context,
      CurrencyProvider currencyProvider, String date, double amount) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        children: [
          Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            padding: const EdgeInsets.all(8),
            child: Icon(
              Icons.calendar_today_outlined,
              size: 20,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  date,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
                Text(
                  'Predicted expense',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          Text(
            currencyProvider.format(amount),
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.tertiary,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currencyProvider = Provider.of<CurrencyProvider>(context);
    final expenseProvider = Provider.of<ExpenseProvider>(context);
    final expenses = expenseProvider.expenses;

    if (!identical(expenses, _lastProcessedExpenses)) {
      _processExpensesData(expenses);
    }

    return Scaffold(
      appBar: widget.showAppBar
          ? AppBar(
              title: Text(
                widget.initialPersonalFilter ? 'Personal Expenses' : 'Expenses',
              ),
            )
          : null,
      // Only block on the very first load; subsequent refreshes update the
      // cards in place so the screen never flashes to a spinner.
      body: _isLoading && !_hasLoadedOnce
          ? const LoadingSpinner(
              initialMessage: 'Loading expenses & analytics...',
              wakeUpMessage: 'Please wait as the backend wakes up...',
            )
          : RefreshIndicator(
              onRefresh: _refreshWithForcedUpdate,
              child: SingleChildScrollView(
                // Allows the refresh gesture even if content is short.
                physics: const AlwaysScrollableScrollPhysics(),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 116.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildExpenseChangeSummary(context, currencyProvider),
                      const SizedBox(height: 16),
                      WeeklySpendingChart(
                        weeklyExpensesData: _weeklyExpensesData,
                        weekLabels: _weekLabels,
                        currentWeekIndex: _currentWeekIndex,
                        maxExpense: _maxChartExpense,
                        currencyProvider: currencyProvider,
                      ),
                      const SizedBox(height: 24),
                      _buildPredictions(context, currencyProvider),
                      const SizedBox(height: 24),
                      CategoryBreakdownList(
                        categories: _cachedCategories,
                        currencyProvider: currencyProvider,
                      ),
                      const SizedBox(height: 24),
                      _buildAIInsights(context),
                      const SizedBox(height: 24),
                      _buildRecentExpenses(context, currencyProvider),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildRecentExpenses(
      BuildContext context, CurrencyProvider currencyProvider) {
    final expenseProvider = Provider.of<ExpenseProvider>(context);
    final filtered = _cachedRecentExpenses.where((e) {
      if (_recentFilter == _RecentFilter.personal) {
        return expenseProvider.isPersonalExpense(e);
      }
      if (_recentFilter == _RecentFilter.shared) {
        return !expenseProvider.isPersonalExpense(e);
      }
      return true;
    }).take(5).toList();

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Recent Expenses',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () {
                    FriendQuickActionModal.showPersonal(
                      context,
                      onExpenseAdded: () {
                        if (mounted) _fetchExpenses();
                      },
                    );
                  },
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 16),
                  label: const Text('Personal', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SegmentedButton<_RecentFilter>(
              segments: const [
                ButtonSegment<_RecentFilter>(
                  value: _RecentFilter.all,
                  label: Text('All'),
                ),
                ButtonSegment<_RecentFilter>(
                  value: _RecentFilter.personal,
                  label: Text('Personal'),
                ),
                ButtonSegment<_RecentFilter>(
                  value: _RecentFilter.shared,
                  label: Text('Shared'),
                ),
              ],
              selected: {_recentFilter},
              showSelectedIcon: false,
              onSelectionChanged: (sel) {
                setState(() => _recentFilter = sel.first);
              },
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(height: 10),
            if (_activeDraft != null) ...[
              _buildDraftItem(context, currencyProvider),
              const SizedBox(height: 12),
            ],
            filtered.isEmpty && _activeDraft == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Text(
                        _recentFilter == _RecentFilter.personal
                            ? 'No personal expenses yet'
                            : 'No recent expenses',
                      ),
                    ),
                  )
                : Column(
                    children: filtered.map((expense) {
                      final isPersonal =
                          expenseProvider.isPersonalExpense(expense);
                      return _buildExpenseItem(
                        context,
                        currencyProvider,
                        expense,
                        expense.description,
                        isPersonal
                            ? '${_formatExpenseDate(expense.date)} · Personal'
                            : _formatExpenseDate(expense.date),
                        expense.totalAmount,
                        expense.categoryName,
                        _getCategoryIcon(expense.categoryName),
                      );
                    }).toList(),
                  ),
          ],
        ),
      ),
    );
  }

  Widget _buildDraftItem(
      BuildContext context, CurrencyProvider currencyProvider) {
    final draft = _activeDraft!;
    final formattedAmount =
        (draft.totalAmount != null && draft.totalAmount! > 0)
            ? currencyProvider.format(draft.totalAmount!)
            : '';

    return DraftExpenseCard(
      draft: draft,
      formattedAmount: formattedAmount,
      onResume: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => const AddExpenseScreen(resumeDraft: true),
          ),
        ).then((_) => _checkDraft());
      },
      onDiscard: () async {
        final confirm = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Discard Draft?'),
            content: const Text(
              'Are you sure you want to discard this unfinished expense?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                style: TextButton.styleFrom(
                    foregroundColor: AppSemanticColors.negative(context)),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Discard'),
              ),
            ],
          ),
        );
        if (confirm == true) {
          await ExpenseDraftService.clearDraft();
          _checkDraft();
        }
      },
    );
  }

  Widget _buildAIInsights(BuildContext context) {
    final hasNoExpenses =
        _lastProcessedExpenses == null || _lastProcessedExpenses!.isEmpty;

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.lightbulb_outline,
                  color: Theme.of(context).primaryColor,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Text(
                  'Spending Insights',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ],
            ),
            const SizedBox(height: 16),
            _buildInsightTile(
              context,
              _getCategoryIcon(_highestCategory),
              '$_highestCategory is your biggest expense category overall.',
              'Consider setting a budget for this category.',
            ),
            const SizedBox(height: 12),
            _buildInsightTile(
              context,
              Icons.trending_down,
              'You\'ve spent least on $_lowestCategory recently.',
              'Great work on controlling these expenses!',
            ),
            if (hasNoExpenses) const SizedBox(height: 12),
            if (hasNoExpenses)
              _buildInsightTile(
                context,
                Icons.add_circle_outline,
                'No expenses recorded yet.',
                'Start adding your expenses to see personalized insights.',
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildInsightTile(BuildContext context, IconData icon, String insight,
      String recommendation) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 20,
            color: Theme.of(context).iconTheme.color,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  insight,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  recommendation,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _getCategoryName(int? categoryId) {
    switch (categoryId) {
      case 1:
        return 'Food & Drinks';
      case 2:
        return 'Transportation';
      case 3:
        return 'Entertainment';
      case 4:
        return 'Shopping';
      case 5:
        return 'Utilities';
      case 6:
        return 'Rent';
      case 7:
        return 'Other';
      default:
        return 'Other';
    }
  }

  Widget _buildExpenseChangeSummary(
      BuildContext context, CurrencyProvider currencyProvider) {
    if (!_hasThisWeekSpend || _expenseChangePercent == 0) {
      final muted = Theme.of(context).colorScheme.onSurfaceVariant;
      return Card(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('This Week vs Last Week',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      _hasThisWeekSpend
                          ? 'No change from last week'
                          : 'No spending yet this week',
                      style: TextStyle(color: muted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.trending_flat, color: muted, size: 36),
            ],
          ),
        ),
      );
    }
    final bool isPositive = _expenseChangePercent >= 0;
    final String changeText = isPositive
        ? '+${_expenseChangePercent.toStringAsFixed(1)}%'
        : '${_expenseChangePercent.toStringAsFixed(1)}%';

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('This Week vs Last Week',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      isPositive ? Icons.arrow_upward : Icons.arrow_downward,
                      color: isPositive
                          ? AppSemanticColors.negative(context)
                          : AppSemanticColors.positive(context),
                      size: 16,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      changeText,
                      style: TextStyle(
                        color: isPositive
                            ? AppSemanticColors.negative(context)
                            : AppSemanticColors.positive(context),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            Icon(
              isPositive ? Icons.trending_up : Icons.trending_down,
              color: isPositive
                  ? AppSemanticColors.negative(context)
                  : AppSemanticColors.positive(context),
              size: 36,
            ),
          ],
        ),
      ),
    );
  }

  String _formatExpenseDate(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final dateToCheck = DateTime(date.year, date.month, date.day);

    if (dateToCheck == today) {
      return 'Today';
    } else if (dateToCheck == yesterday) {
      return 'Yesterday';
    } else if (now.difference(date).inDays < 7) {
      return DateFormat('EEEE').format(date); // Day name
    } else {
      return DateFormat('MMM d').format(date); // "Apr 8"
    }
  }

  Widget _buildExpenseItem(
      BuildContext context,
      CurrencyProvider currencyProvider,
      Expense expense,
      String description,
      String date,
      double amount,
      String category,
      IconData icon) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ExpenseDetailsScreen(expense: expense),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
        child: Row(
          children: [
            Builder(builder: (context) {
              final badge = AppPalette.categoryColors(
                context,
                category,
                isSettlement: expense.isSettlement,
              );
              return Container(
                decoration: BoxDecoration(
                  color: badge.background,
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.all(8),
                child: Icon(
                  icon,
                  size: 24,
                  color: badge.foreground,
                ),
              );
            }),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    description,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  Text(
                    '$date · $category',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Text(
              currencyProvider.formatIn(amount, expense.currency),
              style: const TextStyle(
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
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
}
