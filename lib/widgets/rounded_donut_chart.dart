import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Computed angular placement for one slice in [RoundedDonutChart].
class DonutSliceLayout {
  final double startAngle;
  final double sweepAngle;
  final double fraction;

  const DonutSliceLayout({
    required this.startAngle,
    required this.sweepAngle,
    required this.fraction,
  });
}

/// Computes non-overlapping, uniformly gapped arc angles for positive [slices].
///
/// Any slice smaller than the visual minimum sweep is boosted to a clean pill
/// width and the remaining larger slices share the remaining angular budget so
/// every gap (left, right, and wrap-around) stays equal.
@visibleForTesting
List<DonutSliceLayout> computeDonutSliceLayouts({
  required List<RoundedDonutSlice> slices,
  required double midRadius,
  required double sectionSpace,
}) {
  final n = slices.length;
  if (n == 0) return const [];
  final total = slices.fold<double>(0.0, (sum, s) => sum + s.value);
  if (total <= 0) return const [];

  if (n == 1) {
    return const [
      DonutSliceLayout(
        startAngle: -math.pi / 2,
        sweepAngle: 2 * math.pi,
        fraction: 1.0,
      ),
    ];
  }

  final rawGapAngle =
      sectionSpace > 0 ? sectionSpace / math.max(midRadius, 1.0) : 0.0;
  final maxGapTotal = 2 * math.pi * 0.28;
  final gapAngle = math.min(rawGapAngle, maxGapTotal / n);
  final totalAvailable = 2 * math.pi - n * gapAngle;
  final minSweep = math.min(0.065, totalAvailable / (n * 1.5));

  final sweeps = List<double>.filled(n, 0.0);
  final fixed = List<bool>.filled(n, false);
  double remainingBudget = totalAvailable;
  double remainingValue = total;

  while (true) {
    bool changed = false;
    for (int i = 0; i < n; i++) {
      if (fixed[i]) continue;
      final share = remainingValue > 0
          ? (slices[i].value / remainingValue) * remainingBudget
          : remainingBudget / n;
      if (share < minSweep) {
        sweeps[i] = minSweep;
        fixed[i] = true;
        remainingBudget -= minSweep;
        remainingValue -= slices[i].value;
        changed = true;
      }
    }
    if (!changed) break;
  }

  for (int i = 0; i < n; i++) {
    if (!fixed[i]) {
      sweeps[i] = remainingValue > 0
          ? (slices[i].value / remainingValue) * remainingBudget
          : 0.0;
    }
  }

  final result = <DonutSliceLayout>[];
  var currentAngle = -math.pi / 2 + gapAngle / 2;
  for (int i = 0; i < n; i++) {
    result.add(DonutSliceLayout(
      startAngle: currentAngle,
      sweepAngle: sweeps[i],
      fraction: slices[i].value / total,
    ));
    currentAngle += sweeps[i] + gapAngle;
  }
  return result;
}

/// Data point for a single slice in [RoundedDonutChart].
class RoundedDonutSlice {
  final double value;
  final Color color;

  const RoundedDonutSlice({
    required this.value,
    required this.color,
  });
}

/// Donut chart whose annular sections render with smooth rounded corners.
class RoundedDonutChart extends StatelessWidget {
  final List<RoundedDonutSlice> slices;
  final double centerSpaceRadius;
  final double sectionThickness;
  final double sectionSpace;
  final double cornerRadius;

  const RoundedDonutChart({
    super.key,
    required this.slices,
    this.centerSpaceRadius = 44,
    this.sectionThickness = 36,
    this.sectionSpace = 3.5,
    this.cornerRadius = 6.0,
  });

  @override
  Widget build(BuildContext context) {
    final positive = slices.where((s) => s.value > 0).toList();
    if (positive.isEmpty) return const SizedBox.shrink();

    return CustomPaint(
      painter: _RoundedDonutPainter(
        slices: positive,
        centerSpaceRadius: centerSpaceRadius,
        sectionThickness: sectionThickness,
        sectionSpace: sectionSpace,
        cornerRadius: cornerRadius,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _RoundedDonutPainter extends CustomPainter {
  final List<RoundedDonutSlice> slices;
  final double centerSpaceRadius;
  final double sectionThickness;
  final double sectionSpace;
  final double cornerRadius;

  _RoundedDonutPainter({
    required this.slices,
    required this.centerSpaceRadius,
    required this.sectionThickness,
    required this.sectionSpace,
    required this.cornerRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final total = slices.fold<double>(0.0, (sum, s) => sum + s.value);
    if (total <= 0) return;

    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = math.min(size.width, size.height) / 2;
    final outerR = math.min(maxRadius, centerSpaceRadius + sectionThickness);
    final innerR = math.max(0.0, outerR - sectionThickness);
    final thickness = outerR - innerR;
    if (thickness <= 1) return;

    final paint = Paint()..style = PaintingStyle.fill;

    if (slices.length == 1) {
      final slice = slices.first;
      paint.color = slice.color;
      final path = Path()
        ..fillType = PathFillType.evenOdd
        ..addOval(Rect.fromCircle(center: center, radius: outerR))
        ..addOval(Rect.fromCircle(center: center, radius: innerR));
      canvas.drawPath(path, paint);
      _drawLabel(
        canvas,
        center: center,
        midAngle: -math.pi / 2,
        midRadius: (innerR + outerR) / 2,
        text: '100%',
        sliceColor: slice.color,
      );
      return;
    }

    final midR = (innerR + outerR) / 2;
    final layouts = computeDonutSliceLayouts(
      slices: slices,
      midRadius: midR,
      sectionSpace: sectionSpace,
    );

    for (int i = 0; i < slices.length; i++) {
      final slice = slices[i];
      final layout = layouts[i];
      final path = _buildRoundedArcPath(
        center: center,
        innerR: innerR,
        outerR: outerR,
        startAngle: layout.startAngle,
        sweepAngle: layout.sweepAngle,
        cornerRadius: cornerRadius,
      );
      paint.color = slice.color;
      canvas.drawPath(path, paint);

      if (layout.fraction >= 0.06) {
        _drawLabel(
          canvas,
          center: center,
          midAngle: layout.startAngle + layout.sweepAngle / 2,
          midRadius: midR,
          text: '${(layout.fraction * 100).round()}%',
          sliceColor: slice.color,
        );
      }
    }
  }

  Path _buildRoundedArcPath({
    required Offset center,
    required double innerR,
    required double outerR,
    required double startAngle,
    required double sweepAngle,
    required double cornerRadius,
  }) {
    final thickness = outerR - innerR;
    final r = cornerRadius.clamp(0.0, (thickness / 2) - 0.5);
    final endAngle = startAngle + sweepAngle;

    final maxHalfSweep = (sweepAngle / 2) - 0.004;
    final dThetaOut =
        math.min(maxHalfSweep, r / math.max(outerR, 1.0)).clamp(0.0, maxHalfSweep);
    final dThetaIn =
        math.min(maxHalfSweep, r / math.max(innerR, 1.0)).clamp(0.0, maxHalfSweep);

    Offset pointAt(double radius, double angle) => Offset(
          center.dx + radius * math.cos(angle),
          center.dy + radius * math.sin(angle),
        );

    final outerStartRad = pointAt(outerR - r, startAngle);
    final outerStartCorner = pointAt(outerR, startAngle);
    final outerStartArc = pointAt(outerR, startAngle + dThetaOut);

    final outerEndCorner = pointAt(outerR, endAngle);
    final outerEndRad = pointAt(outerR - r, endAngle);

    final innerEndRad = pointAt(innerR + r, endAngle);
    final innerEndCorner = pointAt(innerR, endAngle);
    final innerEndArc = pointAt(innerR, endAngle - dThetaIn);

    final innerStartCorner = pointAt(innerR, startAngle);
    final innerStartRad = pointAt(innerR + r, startAngle);

    final outerSweep = math.max(0.002, sweepAngle - 2 * dThetaOut);
    final innerSweep = math.max(0.002, sweepAngle - 2 * dThetaIn);

    return Path()
      ..moveTo(outerStartRad.dx, outerStartRad.dy)
      ..quadraticBezierTo(
        outerStartCorner.dx,
        outerStartCorner.dy,
        outerStartArc.dx,
        outerStartArc.dy,
      )
      ..arcTo(
        Rect.fromCircle(center: center, radius: outerR),
        startAngle + dThetaOut,
        outerSweep,
        false,
      )
      ..quadraticBezierTo(
        outerEndCorner.dx,
        outerEndCorner.dy,
        outerEndRad.dx,
        outerEndRad.dy,
      )
      ..lineTo(innerEndRad.dx, innerEndRad.dy)
      ..quadraticBezierTo(
        innerEndCorner.dx,
        innerEndCorner.dy,
        innerEndArc.dx,
        innerEndArc.dy,
      )
      ..arcTo(
        Rect.fromCircle(center: center, radius: innerR),
        endAngle - dThetaIn,
        -innerSweep,
        false,
      )
      ..quadraticBezierTo(
        innerStartCorner.dx,
        innerStartCorner.dy,
        innerStartRad.dx,
        innerStartRad.dy,
      )
      ..close();
  }

  void _drawLabel(
    Canvas canvas, {
    required Offset center,
    required double midAngle,
    required double midRadius,
    required String text,
    required Color sliceColor,
  }) {
    final textColor =
        ThemeData.estimateBrightnessForColor(sliceColor) == Brightness.dark
            ? Colors.white
            : const Color(0xFF14351D);
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: textColor,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final pos = Offset(
      center.dx + midRadius * math.cos(midAngle) - painter.width / 2,
      center.dy + midRadius * math.sin(midAngle) - painter.height / 2,
    );
    painter.paint(canvas, pos);
  }

  @override
  bool shouldRepaint(covariant _RoundedDonutPainter oldDelegate) {
    if (oldDelegate.centerSpaceRadius != centerSpaceRadius ||
        oldDelegate.sectionThickness != sectionThickness ||
        oldDelegate.sectionSpace != sectionSpace ||
        oldDelegate.cornerRadius != cornerRadius ||
        oldDelegate.slices.length != slices.length) {
      return true;
    }
    for (int i = 0; i < slices.length; i++) {
      if (oldDelegate.slices[i].value != slices[i].value ||
          oldDelegate.slices[i].color != slices[i].color) {
        return true;
      }
    }
    return false;
  }
}
