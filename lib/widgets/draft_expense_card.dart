import 'package:flutter/material.dart';

import '../services/expense_draft_service.dart';
import '../theme/theme.dart';

/// Material 3 card surfacing an unfinished expense draft with quick Resume and
/// Discard actions.
class DraftExpenseCard extends StatelessWidget {
  final ExpenseDraft draft;
  final String formattedAmount;
  final VoidCallback onResume;
  final VoidCallback onDiscard;
  final EdgeInsetsGeometry margin;

  const DraftExpenseCard({
    super.key,
    required this.draft,
    required this.formattedAmount,
    required this.onResume,
    required this.onDiscard,
    this.margin = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final warningColor = AppSemanticColors.warning(context);
    final title = draft.description.trim().isNotEmpty
        ? draft.description.trim()
        : 'Untitled Expense';
    final hasAmount = draft.totalAmount != null && draft.totalAmount! > 0;
    final subtitle = hasAmount ? formattedAmount : 'Draft in progress';

    return Card(
      margin: margin,
      elevation: 1,
      surfaceTintColor: Colors.transparent,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: warningColor.withValues(alpha: 0.28),
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onResume,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: warningColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.edit_note_rounded,
                  color: warningColor,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: warningColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'DRAFT',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: warningColor,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: onResume,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 17),
                label: const Text('Resume'),
              ),
              IconButton(
                icon: Icon(
                  Icons.close,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                tooltip: 'Discard draft',
                onPressed: onDiscard,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
