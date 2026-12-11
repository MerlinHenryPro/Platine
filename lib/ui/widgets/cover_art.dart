import 'dart:io';

import 'package:flutter/material.dart';

import '../../theme/platine_theme.dart';

/// Pochette : image extraite des tags, sinon pochette générée (couleur + titre).
class CoverArt extends StatelessWidget {
  final String? path;
  final String title;
  final PlatineTheme theme;
  final double size;
  const CoverArt({super.key, required this.path, required this.title, required this.theme, required this.size});

  @override
  Widget build(BuildContext context) {
    if (path != null) {
      // Image décodée à la taille affichée (et non en pleine résolution, parfois
      // 3000 px pour une pochette intégrée aux tags) : bien plus léger en mémoire
      // et en temps de décodage. Pas de test d'existence du fichier à chaque
      // reconstruction : un fichier absent passe par errorBuilder.
      final px = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
      return Image.file(
        File(path!),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: px,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _generated(),
      );
    }
    return _generated();
  }

  Widget _generated() {
    final palette = [
      const Color(0xFFB5654A),
      const Color(0xFF7D8A6A),
      const Color(0xFFC9A15A),
      const Color(0xFF6E4B5E),
      const Color(0xFF4F6470),
      const Color(0xFFD8C3A0),
    ];
    final c = palette[title.hashCode.abs() % palette.length];
    return Container(
      width: size,
      height: size,
      color: c,
      padding: EdgeInsets.all(size * 0.08),
      child: Stack(
        children: [
          Positioned(
            right: -size * 0.25,
            bottom: -size * 0.25,
            child: Container(
              width: size * 0.8,
              height: size * 0.8,
              decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: 0.18)),
            ),
          ),
          Text(
            title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.display(size * 0.16, color: theme.ink),
          ),
        ],
      ),
    );
  }
}
