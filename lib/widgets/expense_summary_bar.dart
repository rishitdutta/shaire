import 'package:flutter/material.dart';
import '../theme/theme.dart';

/// Sticky summary bar pinned at the top of Add/Edit Expense so users can
/// always see Total, Paid by (tappable), and Split balance status without scrolling.
class ExpenseSummaryBar extends StatelessWidget {
  final String formattedTotal;
  final String payerSummary;
  final bool isDefaultPayer;
  final VoidCallback onTapPayer;
  final String statusText;
  final bool isBalanced;
  final String? groupName;

  const ExpenseSummaryBar({
    super.key,
    required this.formattedTotal,
    required this.payerSummary,
    required this.isDefaultPayer,
    required this.onTapPayer,
    required this.statusText,
    required this.isBalanced,
    this.groupName,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final payerBgColor = isDefaultPayer
        ? colorScheme.primaryContainer.withValues(alpha: 0.65)
        : colorScheme.secondaryContainer;
    final payerFgColor = isDefaultPayer
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSecondaryContainer;

    return Material(
      color: colorScheme.surface,
      elevation: 0,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: theme.dividerColor),
          ),
        ),
        child: Row(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  groupName != null && groupName!.isNotEmpty
                      ? groupName!
                      : 'Total',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: groupName != null && groupName!.isNotEmpty
                        ? AppSemanticColors.positive(context)
                        : colorScheme.onSurfaceVariant,
                    fontWeight: groupName != null && groupName!.isNotEmpty
                        ? FontWeight.w600
                        : FontWeight.w500,
                  ),
                ),
                Text(
                  formattedTotal,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(width: 10),
            Expanded(
              child: InkWell(
                onTap: onTapPayer,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: payerBgColor,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: payerFgColor.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.account_balance_wallet_outlined,
                        size: 16,
                        color: payerFgColor,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Paid by',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10,
                                color: payerFgColor.withValues(alpha: 0.8),
                              ),
                            ),
                            Text(
                              payerSummary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: payerFgColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.expand_more,
                        size: 16,
                        color: payerFgColor,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: isBalanced
                    ? AppSemanticColors.positive(context).withValues(alpha: 0.14)
                    : colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                statusText,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: isBalanced
                      ? AppSemanticColors.positive(context)
                      : colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
