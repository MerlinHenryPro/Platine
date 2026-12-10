import 'dart:math';

import 'package:flutter/material.dart';

import '../../theme/platine_theme.dart';

/// Mur de briques peint (pas d'image : léger et recolorable par thème).
class BrickWall extends StatelessWidget {
  final PlatineTheme theme;
  final Widget? child;
  const BrickWall({super.key, required this.theme, this.child});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _BrickPainter(theme),
      child: Container(
        // Éclairage : halo chaud en haut, ombre en bas (ambiance boutique le soir).
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.9),
            radius: 1.3,
            colors: [
              theme.neon.withValues(alpha: 0.06),
              Colors.transparent,
              Colors.black.withValues(alpha: 0.55),
            ],
            stops: const [0, 0.55, 1],
          ),
        ),
        child: child,
      ),
    );
  }
}

class _BrickPainter extends CustomPainter {
  final PlatineTheme t;
  _BrickPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = t.mortar);
    const bw = 64.0, bh = 26.0, gap = 4.0;
    final rnd = Random(7);
    final paint = Paint();
    var row = 0;
    for (double y = 0; y < size.height; y += bh + gap, row++) {
      final offset = row.isEven ? 0.0 : -(bw + gap) / 2;
      for (double x = offset; x < size.width; x += bw + gap) {
        final k = rnd.nextDouble();
        paint.color = Color.lerp(t.brickDark, t.brick, 0.35 + k * 0.65)!;
        final r = RRect.fromRectAndRadius(Rect.fromLTWH(x, y, bw, bh), const Radius.circular(2));
        canvas.drawRRect(r, paint);
        // Arête éclairée + grain
        canvas.drawLine(Offset(x + 2, y + 1.5), Offset(x + bw - 2, y + 1.5),
            Paint()..color = Colors.white.withValues(alpha: 0.06)..strokeWidth = 1.5);
        if (k > 0.8) {
          canvas.drawCircle(Offset(x + rnd.nextDouble() * bw, y + rnd.nextDouble() * bh), 2,
              Paint()..color = Colors.black.withValues(alpha: 0.18));
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BrickPainter old) => old.t != t;
}
