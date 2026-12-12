import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../database/group_event.dart';
import '../theme/theme.dart';

/// Indented tree-style list of live and soon-upcoming events rendered directly
/// underneath a parent group card on the Groups screen.
class GroupEventTreeSection extends StatelessWidget {
  final List<GroupEvent> events;
  final void Function(GroupEvent event) onTapEvent;
  final DateTime? now;

  const GroupEventTreeSection({
    super.key,
    required this.events,
    required this.onTapEvent,
    this.now,
  });

  /// Returns live events followed by soon upcoming events (within
  /// [upcomingWindowDays] days, defaulting to 30), sorted with live first and
  /// soonest upcoming next.
  static List<GroupEvent> visibleTreeEvents(
    List<GroupEvent> all, {
    DateTime? now,
    int upcomingWindowDays = 30,
  }) {
    final ref = now ?? DateTime.now();
    final refDay = DateTime(ref.year, ref.month, ref.day);
    final live = all.where((e) => e.isLiveAt(ref)).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final upcoming = all.where((e) {
      if (!e.isUpcomingAt(ref) || e.startDate == null) return false;
      final startDay =
          DateTime(e.startDate!.year, e.startDate!.month, e.startDate!.day);
      return startDay.difference(refDay).inDays <= upcomingWindowDays;
    }).toList()
      ..sort((a, b) => a.startDate!.compareTo(b.startDate!));

    return [...live, ...upcoming.take(3)];
  }

  @override
  Widget build(BuildContext context) {
    final ref = now ?? DateTime.now();
    final items = visibleTreeEvents(events, now: ref);
    if (items.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final lineColor = colorScheme.outlineVariant;

    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 16, 8),
      child: Column(
        children: [
          for (int i = 0; i < items.length; i++)
            _GroupEventTreeRow(
              event: items[i],
              isLive: items[i].isLiveAt(ref),
              isLast: i == items.length - 1,
              lineColor: lineColor,
              onTap: () => onTapEvent(items[i]),
            ),
        ],
      ),
    );
  }
}

class _GroupEventTreeRow extends StatelessWidget {
  final GroupEvent event;
  final bool isLive;
  final bool isLast;
  final Color lineColor;
  final VoidCallback onTap;

  const _GroupEventTreeRow({
    required this.event,
    required this.isLive,
    required this.isLast,
    required this.lineColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final emoji = event.emoji?.trim();
    final hasEmoji = emoji != null && emoji.isNotEmpty;
    final dateHint = isLive
        ? (event.endDate != null
            ? 'Ends ${DateFormat('MMM d').format(event.endDate!)}'
            : '${event.members.length} going')
        : (event.startDate != null
            ? 'Starts ${DateFormat('MMM d').format(event.startDate!)}'
            : '${event.members.length} going');

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 24,
            child: CustomPaint(
              painter: _TreeBranchPainter(
                isLast: isLast,
                color: lineColor,
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Material(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 9),
                    child: Row(
                      children: [
                        if (hasEmoji)
                          Text(emoji, style: const TextStyle(fontSize: 18))
                        else
                          Icon(
                            Icons.event_outlined,
                            size: 18,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                event.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '$dateHint · ${event.members.length} going',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: isLive
                                ? AppSemanticColors.positiveFill
                                : colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isLive ? 'LIVE' : 'SOON',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: isLive
                                  ? AppSemanticColors.onPositiveFill
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TreeBranchPainter extends CustomPainter {
  final bool isLast;
  final Color color;

  const _TreeBranchPainter({required this.isLast, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    const double spineX = 6;
    final double midY = size.height / 2 + 2;

    // Vertical spine: full height if more siblings below, half height if last.
    canvas.drawLine(
      const Offset(spineX, 0),
      Offset(spineX, isLast ? midY - 6 : size.height),
      paint,
    );

    // Curved L-connector into the child card.
    final path = Path()
      ..moveTo(spineX, midY - 6)
      ..quadraticBezierTo(spineX, midY, spineX + 6, midY)
      ..lineTo(size.width - 2, midY);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _TreeBranchPainter oldDelegate) =>
      oldDelegate.isLast != isLast || oldDelegate.color != color;
}
