import 'dart:math';

import 'package:flutter/material.dart';

import '../../theme/platine_theme.dart';

/// Mur de briques façon texture : briques aux teintes variées, joints en retrait,
/// grain, et une lumière chaude de lampe en haut de l'écran.
class BrickWall extends StatelessWidget {
  final PlatineTheme theme;
  final Widget? child;
  const BrickWall({super.key, required this.theme, this.child});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _BrickPainter(theme),
      child: Container(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-0.3, -1.1),
            radius: 1.5,
            colors: [
              const Color(0xFFFFC98A).withValues(alpha: 0.16),
              Colors.transparent,
              Colors.black.withValues(alpha: 0.55),
            ],
            stops: const [0, 0.5, 1],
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
    const bw = 58.0, bh = 20.0, gap = 3.5;
    final rnd = Random(7);
    // Teintes de briques : du rouge brique au brun, avec quelques briques claires.
    final tones = [
      t.brick,
      t.brickDark,
      Color.lerp(t.brick, const Color(0xFFC08360), 0.5)!,
      Color.lerp(t.brickDark, const Color(0xFF5A3526), 0.5)!,
      Color.lerp(t.brick, t.brickDark, 0.5)!,
    ];
    final speck = Paint();
    var row = 0;
    for (double y = 0; y < size.height; y += bh + gap, row++) {
      final offset = row.isEven ? 0.0 : -(bw + gap) / 2;
      for (double x = offset; x < size.width; x += bw + gap) {
        final base = tones[rnd.nextInt(tones.length)];
        final shade = (rnd.nextDouble() - 0.5) * 0.12;
        final c = shade > 0
            ? Color.lerp(base, Colors.white, shade)!
            : Color.lerp(base, Colors.black, -shade)!;
        final rect = Rect.fromLTWH(x, y, bw, bh);
        final r = RRect.fromRectAndRadius(rect, const Radius.circular(1.5));
        // Brique avec léger dégradé (relief)
        canvas.drawRRect(
          r,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color.lerp(c, Colors.white, 0.06)!, c, Color.lerp(c, Colors.black, 0.12)!],
            ).createShader(rect),
        );
        // Ombre du joint (la brique dépasse du mortier)
        canvas.drawLine(Offset(x + 1, y + bh + 0.8), Offset(x + bw, y + bh + 0.8),
            Paint()
              ..color = Colors.black.withValues(alpha: 0.35)
              ..strokeWidth = 1.2);
        // Grain : petits points clairs et sombres
        for (var i = 0; i < 10; i++) {
          speck.color = (rnd.nextBool() ? Colors.black : Colors.white)
              .withValues(alpha: 0.05 + rnd.nextDouble() * 0.07);
          canvas.drawCircle(
              Offset(x + rnd.nextDouble() * bw, y + rnd.nextDouble() * bh), 0.6 + rnd.nextDouble() * 1.1, speck);
        }
        // Quelques éclats sur les bords
        if (rnd.nextDouble() > 0.85) {
          canvas.drawCircle(Offset(x + (rnd.nextBool() ? 2 : bw - 2), y + rnd.nextDouble() * bh), 2.2,
              Paint()..color = t.mortar.withValues(alpha: 0.8));
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BrickPainter old) => old.t != t;
}
