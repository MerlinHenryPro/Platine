import 'dart:math';

import 'package:flutter/material.dart';

import '../../theme/platine_theme.dart';
import 'cover_art.dart';

/// Disque vinyle : sillons peints, reflet, et étiquette centrale = pochette.
/// [angle] en radians, piloté par la position de lecture.
class VinylDisc extends StatelessWidget {
  final double size;
  final double angle;
  final String? coverPath;
  final String title;
  final PlatineTheme theme;
  const VinylDisc({
    super.key,
    required this.size,
    required this.theme,
    required this.title,
    this.coverPath,
    this.angle = 0,
  });

  @override
  Widget build(BuildContext context) {
    final label = size * 0.36;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.rotate(
            angle: angle,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(size: Size.square(size), painter: _GroovePainter(theme)),
                ClipOval(child: CoverArt(path: coverPath, title: title, theme: theme, size: label)),
                // Trou central
                Container(
                  width: size * 0.025 + 3,
                  height: size * 0.025 + 3,
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFFCFCFD4)),
                ),
              ],
            ),
          ),
          // Reflet fixe (ne tourne pas, comme une lumière dans la pièce)
          IgnorePointer(
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: SweepGradient(
                  colors: [
                    Colors.transparent,
                    Colors.white.withValues(alpha: 0.10),
                    Colors.transparent,
                    Colors.transparent,
                    Colors.white.withValues(alpha: 0.07),
                    Colors.transparent,
                  ],
                  stops: const [0.05, 0.13, 0.22, 0.55, 0.63, 0.72],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroovePainter extends CustomPainter {
  final PlatineTheme t;
  _GroovePainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = t.vinyl);
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7;
    final rnd = Random(11);
    for (double rr = r * 0.2; rr < r * 0.97; rr += 2.2) {
      groove.color = Colors.white.withValues(alpha: 0.025 + rnd.nextDouble() * 0.04);
      canvas.drawCircle(c, rr, groove);
    }
    // Pistes séparées (zones plus lisses)
    for (final f in [0.48, 0.63, 0.78]) {
      canvas.drawCircle(c, r * f, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.black);
    }
    // Petite marque pour voir la rotation
    canvas.drawCircle(c + Offset(0, -r * 0.9), 1.6, Paint()..color = Colors.white24);
    canvas.drawCircle(c, r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.black);
  }

  @override
  bool shouldRepaint(covariant _GroovePainter old) => old.t != t;
}
