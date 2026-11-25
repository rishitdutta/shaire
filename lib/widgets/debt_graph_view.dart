import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../services/debt_simplification_service.dart';
import '../theme/theme.dart';

/// Interactive directed graph of group debts.
///
/// Members are arranged in a circle; directed arrows point from debtor to
/// creditor with amount badges. Tapping a member node highlights only that
/// member's debts.
class DebtGraphView extends StatefulWidget {
  final List<Map<String, dynamic>> members;
  final List<DebtEdge> edges;
  final Map<String, double> netBalances;
  final String? currentUserId;
  final String Function(double) formatAmount;
  final void Function(DebtEdge edge)? onEdgeTap;

  const DebtGraphView({
    super.key,
    required this.members,
    required this.edges,
    required this.netBalances,
    required this.currentUserId,
    required this.formatAmount,
    this.onEdgeTap,
  });

  @override
  State<DebtGraphView> createState() => _DebtGraphViewState();
}

class _DebtGraphViewState extends State<DebtGraphView> {
  String? _selectedUserId;

  List<Offset> _computeNodePositions(Size size, int count) {
    if (count == 0) return const [];
    final center = Offset(size.width / 2, size.height / 2);
    if (count == 1) return [center];
    if (count == 2) {
      final dx = size.width * 0.27;
      return [
        Offset(center.dx - dx, center.dy),
        Offset(center.dx + dx, center.dy),
      ];
    }
    final radius = math.min(size.width, size.height) * 0.34;
    return List.generate(count, (i) {
      final angle = -math.pi / 2 + (2 * math.pi * i / count);
      return Offset(
        center.dx + radius * math.cos(angle),
        center.dy + radius * math.sin(angle),
      );
    });
  }

  String _displayName(Map<String, dynamic> member) {
    final full = (member['full_name'] as String?)?.trim();
    if (full != null && full.isNotEmpty) {
      return full.split(' ').first;
    }
    return (member['username'] as String?) ?? 'Member';
  }

  String _initials(Map<String, dynamic> member) {
    final name =
        (member['full_name'] as String?) ?? (member['username'] as String?) ?? '?';
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return name.isNotEmpty ? name[0].toUpperCase() : '?';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (widget.members.isEmpty) {
      return const SizedBox.shrink();
    }

    final Map<String, Map<String, dynamic>> memberById = {
      for (final m in widget.members) m['user_id'] as String: m,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 290,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              final positions =
                  _computeNodePositions(size, widget.members.length);
              final Map<String, Offset> posById = {
                for (int i = 0; i < widget.members.length; i++)
                  widget.members[i]['user_id'] as String: positions[i],
              };

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  final tap = details.localPosition;
                  String? hitId;
                  for (final entry in posById.entries) {
                    if ((entry.value - tap).distance <= 30) {
                      hitId = entry.key;
                      break;
                    }
                  }
                  if (hitId != null) {
                    setState(() {
                      _selectedUserId =
                          hitId == _selectedUserId ? null : hitId;
                    });
                    return;
                  }
                  if (widget.onEdgeTap != null) {
                    for (final edge in widget.edges) {
                      final from = posById[edge.fromUserId];
                      final to = posById[edge.toUserId];
                      if (from == null || to == null) continue;
                      final delta = to - from;
                      final dist = delta.distance;
                      if (dist < 56) continue;
                      final dir = delta / dist;
                      final start = from + dir * 24;
                      final end = to - dir * 28;
                      final perp = Offset(-dir.dy, dir.dx);
                      final mid = Offset(
                          (start.dx + end.dx) / 2, (start.dy + end.dy) / 2);
                      final ctrl = mid + perp * 18;
                      final labelCenter = Offset(
                        0.25 * start.dx + 0.5 * ctrl.dx + 0.25 * end.dx,
                        0.25 * start.dy + 0.5 * ctrl.dy + 0.25 * end.dy,
                      );
                      if ((labelCenter - tap).distance <= 28) {
                        widget.onEdgeTap!(edge);
                        return;
                      }
                    }
                  }
                  setState(() => _selectedUserId = null);
                },
                child: Stack(
                  children: [
                    CustomPaint(
                      size: size,
                      painter: _DebtGraphPainter(
                        edges: widget.edges,
                        posById: posById,
                        currentUserId: widget.currentUserId,
                        selectedUserId: _selectedUserId,
                        positiveColor: AppSemanticColors.positive(context),
                        negativeColor: AppSemanticColors.negative(context),
                        neutralColor: colorScheme.primary,
                        surfaceColor: colorScheme.surface,
                        outlineColor: colorScheme.outlineVariant,
                        textColor: colorScheme.onSurface,
                        formatAmount: widget.formatAmount,
                      ),
                    ),
                    for (int i = 0; i < widget.members.length; i++)
                      _buildNodeOverlay(
                        context,
                        widget.members[i],
                        positions[i],
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        if (_selectedUserId != null && memberById.containsKey(_selectedUserId))
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Builder(builder: (context) {
              final m = memberById[_selectedUserId!]!;
              final net = widget.netBalances[_selectedUserId!] ?? 0.0;
              final pos = net >= 0;
              return Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '${_displayName(m)}: ',
                    style: theme.textTheme.labelLarge
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    net.abs() < 0.01
                        ? 'Settled up'
                        : pos
                            ? 'Owed ${widget.formatAmount(net)}'
                            : 'Owes ${widget.formatAmount(-net)}',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: net.abs() < 0.01
                          ? colorScheme.onSurfaceVariant
                          : pos
                              ? AppSemanticColors.positive(context)
                              : AppSemanticColors.negative(context),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '(tap node to clear)',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              );
            }),
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              'Tap a member to highlight • Tap an amount to settle',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildNodeOverlay(
    BuildContext context,
    Map<String, dynamic> member,
    Offset center,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final userId = member['user_id'] as String;
    final isSelected = _selectedUserId == userId;
    final isMe = userId == widget.currentUserId;
    final net = widget.netBalances[userId] ?? 0.0;

    final Color ringColor = net > 0.01
        ? AppSemanticColors.positive(context)
        : net < -0.01
            ? AppSemanticColors.negative(context)
            : colorScheme.outlineVariant;

    const double radius = 22;

    return Positioned(
      left: center.dx - 44,
      top: center.dy - radius,
      width: 88,
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: radius * 2,
              height: radius * 2,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isSelected
                    ? colorScheme.primary
                    : isMe
                        ? colorScheme.primaryContainer
                        : colorScheme.surface,
                border: Border.all(
                  color: isSelected ? colorScheme.primary : ringColor,
                  width: isSelected ? 3 : 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Text(
                _initials(member),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: isSelected
                      ? colorScheme.onPrimary
                      : isMe
                          ? colorScheme.onPrimaryContainer
                          : colorScheme.onSurface,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: colorScheme.surface.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                isMe ? 'You' : _displayName(member),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: isMe || isSelected ? FontWeight.bold : FontWeight.w500,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DebtGraphPainter extends CustomPainter {
  final List<DebtEdge> edges;
  final Map<String, Offset> posById;
  final String? currentUserId;
  final String? selectedUserId;
  final Color positiveColor;
  final Color negativeColor;
  final Color neutralColor;
  final Color surfaceColor;
  final Color outlineColor;
  final Color textColor;
  final String Function(double) formatAmount;

  _DebtGraphPainter({
    required this.edges,
    required this.posById,
    required this.currentUserId,
    required this.selectedUserId,
    required this.positiveColor,
    required this.negativeColor,
    required this.neutralColor,
    required this.surfaceColor,
    required this.outlineColor,
    required this.textColor,
    required this.formatAmount,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const double nodeRadius = 24;

    for (final edge in edges) {
      final from = posById[edge.fromUserId];
      final to = posById[edge.toUserId];
      if (from == null || to == null) continue;

      final bool isHighlighted = selectedUserId == null ||
          edge.fromUserId == selectedUserId ||
          edge.toUserId == selectedUserId;

      Color edgeColor;
      if (edge.fromUserId == currentUserId) {
        edgeColor = negativeColor;
      } else if (edge.toUserId == currentUserId) {
        edgeColor = positiveColor;
      } else {
        edgeColor = neutralColor;
      }

      if (!isHighlighted) {
        edgeColor = outlineColor.withValues(alpha: 0.25);
      }

      final delta = to - from;
      final dist = delta.distance;
      if (dist < nodeRadius * 2 + 8) continue;

      final dir = delta / dist;
      final start = from + dir * nodeRadius;
      final end = to - dir * (nodeRadius + 4);

      // Slight perpendicular curve so labels stay readable
      final perp = Offset(-dir.dy, dir.dx);
      final mid = Offset((start.dx + end.dx) / 2, (start.dy + end.dy) / 2);
      final ctrl = mid + perp * 18;

      final paint = Paint()
        ..color = edgeColor
        ..strokeWidth = isHighlighted ? 2.2 : 1.3
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;

      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, end.dx, end.dy);
      canvas.drawPath(path, paint);

      // Arrowhead along tangent at `end` (which is `end - ctrl`)
      final tangent = end - ctrl;
      final tLen = tangent.distance;
      if (tLen > 0) {
        final tDir = tangent / tLen;
        const arrowLen = 9.0;
        const arrowAngle = 0.48;
        final p1 = end -
            Offset(
              tDir.dx * math.cos(arrowAngle) - tDir.dy * math.sin(arrowAngle),
              tDir.dx * math.sin(arrowAngle) + tDir.dy * math.cos(arrowAngle),
            ) *
                arrowLen;
        final p2 = end -
            Offset(
              tDir.dx * math.cos(-arrowAngle) - tDir.dy * math.sin(-arrowAngle),
              tDir.dx * math.sin(-arrowAngle) + tDir.dy * math.cos(-arrowAngle),
            ) *
                arrowLen;

        final arrowPaint = Paint()
          ..color = edgeColor
          ..style = PaintingStyle.fill;
        final arrowPath = Path()
          ..moveTo(end.dx, end.dy)
          ..lineTo(p1.dx, p1.dy)
          ..lineTo(p2.dx, p2.dy)
          ..close();
        canvas.drawPath(arrowPath, arrowPaint);
      }

      // Amount pill at quadratic curve midpoint (t = 0.5)
      if (isHighlighted) {
        final labelCenter = Offset(
          0.25 * start.dx + 0.5 * ctrl.dx + 0.25 * end.dx,
          0.25 * start.dy + 0.5 * ctrl.dy + 0.25 * end.dy,
        );
        final tp = TextPainter(
          text: TextSpan(
            text: formatAmount(edge.amount),
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: edgeColor,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();

        final pillRect = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: labelCenter,
            width: tp.width + 10,
            height: tp.height + 4,
          ),
          const Radius.circular(8),
        );
        canvas.drawRRect(
          pillRect,
          Paint()..color = surfaceColor,
        );
        canvas.drawRRect(
          pillRect,
          Paint()
            ..color = edgeColor.withValues(alpha: 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
        tp.paint(
          canvas,
          labelCenter - Offset(tp.width / 2, tp.height / 2),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DebtGraphPainter oldDelegate) {
    return oldDelegate.edges != edges ||
        oldDelegate.selectedUserId != selectedUserId ||
        oldDelegate.currentUserId != currentUserId ||
        oldDelegate.posById != posById;
  }
}
