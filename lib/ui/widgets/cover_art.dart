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
    if (path != null && File(path!).existsSync()) {
      return Image.file(File(path!), width: size, height: size, fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _generated());
    }
    return _generated();
  }

  Widget _generated() {
    final palette = [theme.neon, theme.neonAlt, theme.brick, const Color(0xFFF2569B), const Color(0xFF6B5BFF)];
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
              decoration: BoxDecoration(shape: BoxShape.circle, color: theme.ink.withValues(alpha: 0.85)),
            ),
          ),
          Text(
            title.toUpperCase(),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.display(size * 0.16, color: theme.ink),
          ),
        ],
      ),
    );
  }
}
