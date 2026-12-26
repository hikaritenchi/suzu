import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/suzu_theme.dart';

class SuzuBellLogo extends StatelessWidget {
  const SuzuBellLogo({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _SuzuBellPainter()),
    );
  }
}

class _SuzuBellPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    final cx = size.width / 2;
    final cy = size.height * 0.56;
    final r = s * 0.36;

    // Top ring loop of the suzu chime bell
    final ringPaint = Paint()
      ..color = SuzuColors.moonGold
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.08;
    canvas.drawCircle(Offset(cx, cy - r - s * 0.05), s * 0.09, ringPaint);

    // Main golden bell body
    final bellPaint = Paint()
      ..shader = const RadialGradient(
        center: Alignment(-0.35, -0.35),
        radius: 0.9,
        colors: [Color(0xFFFEF3C7), SuzuColors.moonGold, Color(0xFFD97706)],
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r));
    canvas.drawCircle(Offset(cx, cy), r, bellPaint);

    // Horizontal ridge band
    final bandPaint = Paint()
      ..color = const Color(0xFFB45309).withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.045;
    canvas.drawLine(
      Offset(cx - r * 0.94, cy - r * 0.04),
      Offset(cx + r * 0.94, cy - r * 0.04),
      bandPaint,
    );

    // Dark crescent-moon chime slit cutout on lower half
    final slitPaint = Paint()
      ..color = SuzuColors.bg
      ..style = PaintingStyle.fill;
    final moonCenter = Offset(cx, cy + r * 0.34);
    final moonPath = Path()
      ..addOval(Rect.fromCircle(center: moonCenter, radius: r * 0.34));
    final moonCut = Path()
      ..addOval(
        Rect.fromCircle(
          center: Offset(cx + r * 0.14, cy + r * 0.22),
          radius: r * 0.30,
        ),
      );
    final crescent = Path.combine(PathOperation.difference, moonPath, moonCut);
    canvas.drawPath(crescent, slitPaint);

    // Frost-cyan 4-point snow glint top-right
    final glintCenter = Offset(cx + r * 0.72, cy - r * 0.76);
    final g = s * 0.12;
    final glintPath = Path()
      ..moveTo(glintCenter.dx, glintCenter.dy - g)
      ..quadraticBezierTo(
        glintCenter.dx,
        glintCenter.dy,
        glintCenter.dx + g,
        glintCenter.dy,
      )
      ..quadraticBezierTo(
        glintCenter.dx,
        glintCenter.dy,
        glintCenter.dx,
        glintCenter.dy + g,
      )
      ..quadraticBezierTo(
        glintCenter.dx,
        glintCenter.dy,
        glintCenter.dx - g,
        glintCenter.dy,
      )
      ..quadraticBezierTo(
        glintCenter.dx,
        glintCenter.dy,
        glintCenter.dx,
        glintCenter.dy - g,
      )
      ..close();
    canvas.drawPath(glintPath, Paint()..color = SuzuColors.frost);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
