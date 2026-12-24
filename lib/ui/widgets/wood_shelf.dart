import 'dart:math';

import 'package:flutter/material.dart';

import '../../theme/platine_theme.dart';

/// Une planche d'étagère en bois avec ses équerres.
class WoodPlank extends StatelessWidget {
  final PlatineTheme theme;
  final double height;
  const WoodPlank({super.key, required this.theme, this.height = _defaultHeight});

  static const _defaultHeight = 18.0;

  /// Place prise par la planche et ses équerres.
  static double totalHeight([double height = _defaultHeight]) => height + 14;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: totalHeight(height),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            bottom: 14,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [theme.woodLight, theme.wood, theme.woodDark],
                  stops: const [0, 0.35, 1],
                ),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: 14, offset: const Offset(0, 10)),
                ],
              ),
              child: CustomPaint(painter: _GrainPainter(theme)),
            ),
          ),
          for (final a in [const Alignment(-0.8, 1), const Alignment(0.8, 1)])
            Align(
              alignment: a,
              child: Container(
                width: 10,
                height: 16,
                decoration: BoxDecoration(
                  color: const Color(0xFF2E2E33),
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(4)),
                  border: Border.all(color: Colors.black54),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GrainPainter extends CustomPainter {
  final PlatineTheme t;
  _GrainPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = Random(3);
    final p = Paint()
      ..color = t.woodDark.withValues(alpha: 0.35)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < 5; i++) {
      final y = size.height * (0.2 + i * 0.15);
      final path = Path()..moveTo(0, y);
      for (double x = 0; x < size.width; x += 40) {
        path.quadraticBezierTo(x + 20, y + (rnd.nextDouble() - 0.5) * 4, x + 40, y);
      }
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
