import 'package:flutter/material.dart';

import '../../theme/platine_theme.dart';

/// Étiquette autocollante penchée, bord noir épais (style « affiche de rue »).
class Sticker extends StatelessWidget {
  final String text;
  final PlatineTheme theme;
  final Color? color;
  final double angle;
  final double size;
  const Sticker(this.text,
      {super.key, required this.theme, this.color, this.angle = -0.04, this.size = 22});

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: angle,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: size * 0.45, vertical: size * 0.12),
        decoration: BoxDecoration(
          color: color ?? theme.neon,
          border: Border.all(color: theme.ink, width: 2.5),
          boxShadow: [BoxShadow(color: theme.ink, offset: const Offset(3, 3))],
        ),
        child: Text(text, style: theme.display(size, color: theme.ink)),
      ),
    );
  }
}

/// Bande de signalisation jaune/noire (barre de titre).
class HazardStripe extends StatelessWidget {
  final PlatineTheme theme;
  final double height;
  const HazardStripe({super.key, required this.theme, this.height = 8});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _StripePainter(theme)),
      );
}

class _StripePainter extends CustomPainter {
  final PlatineTheme t;
  _StripePainter(this.t);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = t.ink);
    final p = Paint()..color = t.neon;
    final w = size.height * 1.6;
    for (double x = -size.height; x < size.width + w; x += w * 2) {
      canvas.drawPath(
        Path()
          ..moveTo(x, size.height)
          ..lineTo(x + w, size.height)
          ..lineTo(x + w + size.height, 0)
          ..lineTo(x + size.height, 0)
          ..close(),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
