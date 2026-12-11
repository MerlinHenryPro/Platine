import 'package:flutter/material.dart';

import '../../theme/platine_theme.dart';

/// Intitulé de section sobre : petites capitales espacées, sans cadre.
/// [color] et [angle] sont gardés pour compatibilité mais l'étiquette reste droite.
class Sticker extends StatelessWidget {
  final String text;
  final PlatineTheme theme;
  final Color? color;
  final double angle;
  final double size;
  const Sticker(this.text,
      {super.key, required this.theme, this.color, this.angle = 0, this.size = 22});

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: theme.body(size * 0.75, color: theme.paper.withValues(alpha: 0.85), weight: FontWeight.w600)
          .copyWith(letterSpacing: 2.4),
    );
  }
}

/// Petite pastille arrondie (ex. « Playlist » sur une pochette).
class Pill extends StatelessWidget {
  final String text;
  final PlatineTheme theme;
  const Pill(this.text, {super.key, required this.theme});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text, style: theme.body(12, color: theme.paper, weight: FontWeight.w600)),
      );
}
