import 'dart:math' as math;

import 'package:flutter/material.dart';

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
    final rawGapAngle = sectionSpace / math.max(midR, 1.0);
    // Never let gaps consume more than 28% of the circle when many slices exist.
    final maxGapTotal = 2 * math.pi * 0.28;
    final gapAngle = math.min(rawGapAngle, maxGapTotal / slices.length);

    var currentAngle = -math.pi / 2;

    for (final slice in slices) {
      final fraction = slice.value / total;
      final rawSweep = fraction * 2 * math.pi;
      final startAngle = currentAngle + gapAngle / 2;
      final sweep = math.max(0.015, rawSweep - gapAngle);

      final path = _buildRoundedArcPath(
        center: center,
        innerR: innerR,
        outerR: outerR,
        startAngle: startAngle,
        sweepAngle: sweep,
        cornerRadius: cornerRadius,
      );
      paint.color = slice.color;
      canvas.drawPath(path, paint);

      if (fraction >= 0.06) {
        _drawLabel(
          canvas,
          center: center,
          midAngle: startAngle + sweep / 2,
          midRadius: midR,
          text: '${(fraction * 100).round()}%',
          sliceColor: slice.color,
        );
      }

      currentAngle += rawSweep;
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
