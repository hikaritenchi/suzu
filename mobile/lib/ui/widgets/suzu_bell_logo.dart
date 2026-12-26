import 'dart:math' as math;

import 'package:flutter/material.dart';

class SuzuBellLogo extends StatelessWidget {
  const SuzuBellLogo({super.key, this.size = 46});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 28 / 128),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: size * 0.36,
            offset: Offset(0, size * 0.12),
          ),
        ],
      ),
      child: CustomPaint(painter: _SuzuBellPainter()),
    );
  }
}

class _SuzuBellPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    canvas.save();
    canvas.scale(s / 128.0, s / 128.0);

    // Clean dark midnight rounded tile (matches server/public/icons/suzu-bell.svg)
    final tileRect = const Rect.fromLTWH(3, 3, 122, 122);
    final tileRRect = RRect.fromRectAndRadius(tileRect, const Radius.circular(28));
    canvas.drawRRect(
      tileRRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF161F33), Color(0xFF0D121E)],
        ).createShader(tileRect),
    );
    canvas.drawRRect(
      tileRRect,
      Paint()
        ..color = const Color(0xFF2B3954)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    // Sculpted silver top suspension ring
    const ringRect = Rect.fromLTWH(56, 11, 16, 16);
    canvas.drawCircle(
      const Offset(64, 19),
      8,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.2
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: [0.0, 0.55, 1.0],
          colors: [Color(0xFFF8FAFC), Color(0xFFCBD5E1), Color(0xFF64748B)],
        ).createShader(ringRect),
    );

    // Silver crown collar
    const collarRect = Rect.fromLTWH(55, 24, 18, 6.5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(collarRect, const Radius.circular(3.2)),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          stops: [0.0, 0.35, 0.7, 1.0],
          colors: [
            Color(0xFF64748B),
            Color(0xFFF8FAFC),
            Color(0xFFCBD5E1),
            Color(0xFF475569),
          ],
        ).createShader(collarRect),
    );

    // Large silver suzu bell sphere
    const bellCenter = Offset(64, 73);
    const bellRadius = 45.0;
    final bellRect = Rect.fromCircle(center: bellCenter, radius: bellRadius);
    canvas.drawCircle(
      bellCenter,
      bellRadius,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.30, -0.46),
          radius: 1.44,
          stops: [0.0, 0.28, 0.62, 0.88, 1.0],
          colors: [
            Color(0xFFFFFFFF),
            Color(0xFFF1F5F9),
            Color(0xFFCBD5E1),
            Color(0xFF64748B),
            Color(0xFF334155),
          ],
        ).createShader(bellRect),
    );

    // Specular sheen along upper-left rim
    final sheenPath = Path()
      ..moveTo(29, 53)
      ..arcToPoint(
        const Offset(56, 32),
        radius: const Radius.circular(39),
        largeArc: false,
        clockwise: true,
      );
    canvas.drawPath(
      sheenPath,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );

    // Prominent crescent moon carved into the silver bell face
    final crescentPath = Path()
      ..moveTo(64.85, 35.08)
      ..arcToPoint(
        const Offset(82.33, 64.21),
        radius: const Radius.circular(21.0),
        largeArc: true,
        clockwise: false,
      )
      ..arcToPoint(
        const Offset(64.85, 35.08),
        radius: const Radius.circular(17.0),
        largeArc: true,
        clockwise: true,
      )
      ..close();
    canvas.drawPath(crescentPath, Paint()..color = const Color(0xFF0F1420));
    canvas.drawPath(
      crescentPath,
      Paint()
        ..color = const Color(0xFFF8FAFC).withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Classic suzu equator chime band
    final bandDark = Path()
      ..moveTo(19.6, 80)
      ..quadraticBezierTo(64, 90, 108.4, 80);
    canvas.drawPath(
      bandDark,
      Paint()
        ..color = const Color(0xFF475569).withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.4,
    );
    final bandLight = Path()
      ..moveTo(20.4, 77.5)
      ..quadraticBezierTo(64, 87, 107.6, 77.5);
    canvas.drawPath(
      bandLight,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    // Lower suzu resonator slit & dual end-holes
    final slitPaint = Paint()..color = const Color(0xFF0F1420);
    final slitPath = Path()
      ..moveTo(40, 97)
      ..quadraticBezierTo(64, 108, 88, 97)
      ..quadraticBezierTo(64, 102, 40, 97)
      ..close();
    canvas.drawPath(slitPath, slitPaint);
    canvas.drawCircle(const Offset(40, 97), 4.8, slitPaint);
    canvas.drawCircle(const Offset(88, 97), 4.8, slitPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
