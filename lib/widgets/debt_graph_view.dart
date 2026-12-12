import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../services/debt_simplification_service.dart';
import '../theme/theme.dart';

/// Interactive directed graph of group debts.
///
/// Members are arranged in a circle; directed arrows point from debtor to
/// creditor with non-overlapping amount badges. Tapping a member node
/// highlights only that member's debts; pinch-to-zoom is supported for larger
/// groups.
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

  double _graphHeightFor(int memberCount) {
    if (memberCount <= 3) return 300;
    if (memberCount <= 5) return 360;
    return 420;
  }

  List<Offset> _computeNodePositions(Size size, int count) {
    if (count == 0) return const [];
    final center = Offset(size.width / 2, size.height / 2 - 6);
    if (count == 1) return [center];
    if (count == 2) {
      final dx = size.width * 0.28;
      return [
        Offset(center.dx - dx, center.dy),
        Offset(center.dx + dx, center.dy),
      ];
    }
    final radius = math.min(size.width * 0.36, (size.height - 80) * 0.44);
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
    final double graphHeight = _graphHeightFor(widget.members.length);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: graphHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              final positions =
                  _computeNodePositions(size, widget.members.length);
              final Map<String, Offset> posById = {
                for (int i = 0; i < widget.members.length; i++)
                  widget.members[i]['user_id'] as String: positions[i],
              };

              final layout = _computeEdgeLayout(
                edges: widget.edges,
                posById: posById,
                selectedUserId: _selectedUserId,
                formatAmount: widget.formatAmount,
                canvasSize: size,
              );

              return InteractiveViewer(
                minScale: 0.9,
                maxScale: 2.4,
                boundaryMargin: const EdgeInsets.all(24),
                child: GestureDetector(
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
                      for (final item in layout) {
                        if (item.pillRect != null &&
                            item.pillRect!.inflate(8).contains(tap)) {
                          widget.onEdgeTap!(item.edge);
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
                          layout: layout,
                          currentUserId: widget.currentUserId,
                          selectedUserId: _selectedUserId,
                          positiveColor: AppSemanticColors.positive(context),
                          negativeColor: AppSemanticColors.negative(context),
                          neutralColor: colorScheme.onSurfaceVariant,
                          surfaceColor: colorScheme.surface,
                          outlineColor: colorScheme.outlineVariant,
                        ),
                      ),
                      for (int i = 0; i < widget.members.length; i++)
                        _buildNodeOverlay(
                          context,
                          widget.members[i],
                          positions[i],
                        ),
                      // Amount pills above the nodes so they are never hidden.
                      IgnorePointer(
                        child: CustomPaint(
                          size: size,
                          painter: _DebtGraphPainter(
                            layout: layout,
                            currentUserId: widget.currentUserId,
                            selectedUserId: _selectedUserId,
                            positiveColor: AppSemanticColors.positive(context),
                            negativeColor: AppSemanticColors.negative(context),
                            neutralColor: colorScheme.onSurfaceVariant,
                            surfaceColor: colorScheme.surface,
                            outlineColor: colorScheme.outlineVariant,
                            pillsOnly: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        if (_selectedUserId != null && memberById.containsKey(_selectedUserId))
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: Builder(builder: (context) {
              final m = memberById[_selectedUserId!]!;
              final net = widget.netBalances[_selectedUserId!] ?? 0.0;
              final pos = net >= 0;
              return Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  Text(
                    '${_displayName(m)}:',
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
                ],
              );
            }),
          ),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 14,
          runSpacing: 4,
          children: [
            _legendItem(
              context,
              AppSemanticColors.negative(context),
              'You owe',
            ),
            _legendItem(
              context,
              AppSemanticColors.positive(context),
              'Owed to you',
            ),
            _legendItem(
              context,
              colorScheme.onSurfaceVariant,
              'Between others',
            ),
          ],
        ),
      ],
    );
  }

  Widget _legendItem(BuildContext context, Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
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
    final avatarColors = AppPalette.avatarColors(context, userId);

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
                        : avatarColors.background,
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
                          : avatarColors.foreground,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: colorScheme.surface.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.45),
                  width: 0.5,
                ),
              ),
              child: Text(
                isMe ? 'You' : _displayName(member),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight:
                      isMe || isSelected ? FontWeight.bold : FontWeight.w600,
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

class _EdgeLayoutItem {
  final DebtEdge edge;
  final Offset start;
  final Offset ctrl;
  final Offset end;
  final bool isHighlighted;
  final Rect? pillRect;
  final String label;

  const _EdgeLayoutItem({
    required this.edge,
    required this.start,
    required this.ctrl,
    required this.end,
    required this.isHighlighted,
    required this.pillRect,
    required this.label,
  });
}

List<_EdgeLayoutItem> _computeEdgeLayout({
  required List<DebtEdge> edges,
  required Map<String, Offset> posById,
  required String? selectedUserId,
  required String Function(double) formatAmount,
  required Size canvasSize,
}) {
  const double nodeRadius = 24;
  final List<_EdgeLayoutItem> items = [];
  final List<Rect> occupiedRects = [
    for (final pos in posById.values)
      Rect.fromCenter(center: pos + const Offset(0, 8), width: 80, height: 68),
  ];

  // Build base geometry for each edge
  for (int idx = 0; idx < edges.length; idx++) {
    final edge = edges[idx];
    final from = posById[edge.fromUserId];
    final to = posById[edge.toUserId];
    if (from == null || to == null) continue;

    final delta = to - from;
    final dist = delta.distance;
    if (dist < nodeRadius * 2 + 8) continue;

    final bool isHighlighted = selectedUserId == null ||
        edge.fromUserId == selectedUserId ||
        edge.toUserId == selectedUserId;

    final dir = delta / dist;
    final start = from + dir * nodeRadius;
    final end = to - dir * (nodeRadius + 4);
    final perp = Offset(-dir.dy, dir.dx);
    final mid = Offset((start.dx + end.dx) / 2, (start.dy + end.dy) / 2);

    // Slightly stronger curve for long edges so labels separate from center
    final curveMag = (dist * 0.14).clamp(18.0, 38.0);
    final ctrl = mid + perp * curveMag;

    Rect? pillRect;
    final label = formatAmount(edge.amount);

    if (isHighlighted) {
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final pillW = tp.width + 16;
      final pillH = tp.height + 8;

      // Try candidate t positions along the curve so pills don't overlap
      // each other or member nodes.
      const candidateTs = [0.5, 0.42, 0.58, 0.34, 0.66, 0.27, 0.73, 0.2, 0.8, 0.15, 0.85];
      Rect? chosen;
      for (final t in candidateTs) {
        final oneMinusT = 1.0 - t;
        final c = Offset(
          oneMinusT * oneMinusT * start.dx +
              2 * oneMinusT * t * ctrl.dx +
              t * t * end.dx,
          oneMinusT * oneMinusT * start.dy +
              2 * oneMinusT * t * ctrl.dy +
              t * t * end.dy,
        );
        final clamped = Offset(
          c.dx.clamp(pillW / 2 + 4, canvasSize.width - pillW / 2 - 4),
          c.dy.clamp(pillH / 2 + 4, canvasSize.height - pillH / 2 - 4),
        );
        final candidate =
            Rect.fromCenter(center: clamped, width: pillW, height: pillH);
        final overlaps =
            occupiedRects.any((r) => r.inflate(3).overlaps(candidate));
        if (!overlaps) {
          chosen = candidate;
          break;
        }
      }

      if (chosen == null) {
        // Fallback: nudge along perpendicular from t=0.5
        final baseCenter = Offset(
          0.25 * start.dx + 0.5 * ctrl.dx + 0.25 * end.dx,
          0.25 * start.dy + 0.5 * ctrl.dy + 0.25 * end.dy,
        );
        for (int step = 1; step <= 2; step++) {
          for (final sign in [1.0, -1.0]) {
            final shifted = baseCenter + perp * (sign * step * 14.0);
            final clamped = Offset(
              shifted.dx.clamp(pillW / 2 + 4, canvasSize.width - pillW / 2 - 4),
              shifted.dy
                  .clamp(pillH / 2 + 4, canvasSize.height - pillH / 2 - 4),
            );
            final candidate =
                Rect.fromCenter(center: clamped, width: pillW, height: pillH);
            if (!occupiedRects.any((r) => r.inflate(2).overlaps(candidate))) {
              chosen = candidate;
              break;
            }
          }
          if (chosen != null) break;
        }
      }

      // No fully clear spot: every amount must still show. Avoid only other
      // amount pills (pills are painted above the member nodes).
      if (chosen == null) {
        final pillRects = occupiedRects.skip(posById.length).toList();
        const ts = [0.5, 0.4, 0.6, 0.3, 0.7, 0.22, 0.78];
        search:
        for (final off in [0.0, 14.0, -14.0, 28.0, -28.0]) {
          for (final t in ts) {
            final omt = 1.0 - t;
            final c = Offset(
                  omt * omt * start.dx + 2 * omt * t * ctrl.dx + t * t * end.dx,
                  omt * omt * start.dy + 2 * omt * t * ctrl.dy + t * t * end.dy,
                ) +
                perp * off;
            final candidate = Rect.fromCenter(
              center: Offset(
                c.dx.clamp(pillW / 2 + 4, canvasSize.width - pillW / 2 - 4),
                c.dy.clamp(pillH / 2 + 4, canvasSize.height - pillH / 2 - 4),
              ),
              width: pillW,
              height: pillH,
            );
            if (!pillRects.any((r) => r.inflate(2).overlaps(candidate))) {
              chosen = candidate;
              break search;
            }
          }
        }
        chosen ??= Rect.fromCenter(
            center: Offset(
              ((start.dx + end.dx) / 2 + ctrl.dx) / 2,
              ((start.dy + end.dy) / 2 + ctrl.dy) / 2,
            ),
            width: pillW,
            height: pillH);
      }
      occupiedRects.add(chosen);
      pillRect = chosen;
    }

    items.add(_EdgeLayoutItem(
      edge: edge,
      start: start,
      ctrl: ctrl,
      end: end,
      isHighlighted: isHighlighted,
      pillRect: pillRect,
      label: label,
    ));
  }

  return items;
}

class _DebtGraphPainter extends CustomPainter {
  final List<_EdgeLayoutItem> layout;
  final String? currentUserId;
  final String? selectedUserId;
  final Color positiveColor;
  final Color negativeColor;
  final Color neutralColor;
  final Color surfaceColor;
  final Color outlineColor;
  final bool pillsOnly;

  _DebtGraphPainter({
    required this.layout,
    required this.currentUserId,
    required this.selectedUserId,
    required this.positiveColor,
    required this.negativeColor,
    required this.neutralColor,
    required this.surfaceColor,
    required this.outlineColor,
    this.pillsOnly = false,
  });

  Color _colorFor(DebtEdge edge, bool isHighlighted) {
    if (!isHighlighted) {
      return outlineColor.withValues(alpha: 0.22);
    }
    if (edge.fromUserId == currentUserId) {
      return negativeColor;
    }
    if (edge.toUserId == currentUserId) {
      return positiveColor;
    }
    return neutralColor;
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Pass 1: Draw all curves & arrowheads (dimmed edges first, highlighted on top)
    final ordered = [
      ...layout.where((i) => !i.isHighlighted),
      ...layout.where((i) => i.isHighlighted),
    ];

    for (final item in pillsOnly ? const <_EdgeLayoutItem>[] : ordered) {
      final edgeColor = _colorFor(item.edge, item.isHighlighted);
      final paint = Paint()
        ..color = edgeColor
        ..strokeWidth = item.isHighlighted ? 2.5 : 1.3
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.butt;

      final tangent = item.end - item.ctrl;
      final tLen = tangent.distance;
      final arrowLen = item.isHighlighted ? 11.0 : 8.0;
      final tDir = tLen > 0 ? tangent / tLen : Offset.zero;
      // Terminate the curved stroke cleanly inside the arrowhead base so
      // neither the curve nor a round cap ever peeks past the arrow tip.
      final lineEnd = tLen > arrowLen ? item.end - tDir * (arrowLen * 0.65) : item.end;

      final path = Path()
        ..moveTo(item.start.dx, item.start.dy)
        ..quadraticBezierTo(item.ctrl.dx, item.ctrl.dy, lineEnd.dx, lineEnd.dy);
      canvas.drawPath(path, paint);

      if (tLen > 0) {
        const arrowAngle = 0.46;
        final p1 = item.end -
            Offset(
              tDir.dx * math.cos(arrowAngle) - tDir.dy * math.sin(arrowAngle),
              tDir.dx * math.sin(arrowAngle) + tDir.dy * math.cos(arrowAngle),
            ) *
                arrowLen;
        final p2 = item.end -
            Offset(
              tDir.dx * math.cos(-arrowAngle) - tDir.dy * math.sin(-arrowAngle),
              tDir.dx * math.sin(-arrowAngle) + tDir.dy * math.cos(-arrowAngle),
            ) *
                arrowLen;

        final arrowPaint = Paint()
          ..color = edgeColor
          ..style = PaintingStyle.fill;
        final arrowPath = Path()
          ..moveTo(item.end.dx, item.end.dy)
          ..lineTo(p1.dx, p1.dy)
          ..lineTo(p2.dx, p2.dy)
          ..close();
        canvas.drawPath(arrowPath, arrowPaint);
      }
    }

    // Pass 2: Draw all amount pills on top so lines never cut across text
    for (final item in pillsOnly ? ordered : const <_EdgeLayoutItem>[]) {
      if (!item.isHighlighted || item.pillRect == null) continue;
      final edgeColor = _colorFor(item.edge, true);

      final tp = TextPainter(
        text: TextSpan(
          text: item.label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: edgeColor,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final pillRRect = RRect.fromRectAndRadius(
        item.pillRect!,
        const Radius.circular(9),
      );
      canvas.drawRRect(
        pillRRect,
        Paint()..color = surfaceColor,
      );
      canvas.drawRRect(
        pillRRect,
        Paint()
          ..color = edgeColor.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      tp.paint(
        canvas,
        item.pillRect!.center - Offset(tp.width / 2, tp.height / 2),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DebtGraphPainter oldDelegate) {
    return oldDelegate.layout != layout ||
        oldDelegate.selectedUserId != selectedUserId ||
        oldDelegate.currentUserId != currentUserId ||
        oldDelegate.pillsOnly != pillsOnly;
  }
}
