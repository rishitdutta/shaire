import 'package:flutter/material.dart';

import 'rounded_donut_chart.dart';

class PaidSlice {
  final String label;
  final double amount;
  final Color color;

  const PaidSlice({
    required this.label,
    required this.amount,
    required this.color,
  });
}

/// Reusable statistics + pie chart card showing who paid what fraction
/// of shared expenses.
class PaidBreakdownPieCard extends StatelessWidget {
  final String title;
  final int totalExpensesCount;
  final double totalAmount;
  final List<PaidSlice> slices;
  final String Function(double) formatAmount;
  final List<MapEntry<String, String>> extraRows;

  const PaidBreakdownPieCard({
    super.key,
    this.title = 'Expense Statistics',
    required this.totalExpensesCount,
    required this.totalAmount,
    required this.slices,
    required this.formatAmount,
    this.extraRows = const [],
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final positiveSlices = slices.where((s) => s.amount > 0.01).toList();
    final totalPaid = positiveSlices.fold<double>(0.0, (sum, s) => sum + s.amount);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            _StatRow(
              label: 'Total Shared Expenses',
              value: '$totalExpensesCount',
            ),
            const SizedBox(height: 8),
            _StatRow(
              label: 'Total Amount',
              value: formatAmount(totalAmount),
            ),
            for (final row in extraRows) ...[
              const SizedBox(height: 8),
              _StatRow(label: row.key, value: row.value),
            ],
            if (positiveSlices.isNotEmpty && totalPaid > 0.01) ...[
              const Divider(height: 28),
              Text(
                'Who Paid',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 175,
                child: RoundedDonutChart(
                  centerSpaceRadius: 44,
                  sectionThickness: 36,
                  sectionSpace: 4,
                  cornerRadius: 6,
                  slices: [
                    for (final s in positiveSlices)
                      RoundedDonutSlice(
                        value: s.amount,
                        color: s.color,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              for (final s in positiveSlices)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: s.color,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${formatAmount(s.amount)} (${((s.amount / totalPaid) * 100).toStringAsFixed(0)}%)',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
            ] else ...[
              const SizedBox(height: 12),
              Text(
                'No shared expense payments to chart yet.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  final String label;
  final String value;

  const _StatRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: theme.textTheme.bodyMedium),
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}
