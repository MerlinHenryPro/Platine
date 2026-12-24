import 'dart:math';

import 'package:flutter/material.dart';

import '../../models/sleeve.dart';
import '../../theme/platine_theme.dart';
import '../screens/sleeve_screen.dart';
import 'cover_art.dart';
import 'track_tile.dart';
import 'wood_shelf.dart';

/// Taille d'une pochette et nombre de pochettes par planche selon la largeur.
(double size, int perShelf) shelfLayout(double width) {
  final size = width < 500 ? (width - 24 - 3 * 14) / 3 : 150.0;
  final per = width < 500 ? 3 : max(1, ((width - 24) / (size + 14)).floor());
  return (size, per);
}

/// Toutes les pochettes, rangées sur des planches successives.
class ShelfRows extends StatelessWidget {
  final PlatineTheme theme;
  final List<Sleeve> sleeves;
  const ShelfRows({super.key, required this.theme, required this.sleeves});

  @override
  Widget build(BuildContext context) {
    final (size, per) = shelfLayout(MediaQuery.sizeOf(context).width);
    return Column(
      children: [
        for (var row = 0; row * per < sleeves.length; row++)
          ShelfRow(theme: theme, sleeves: sleeves.skip(row * per).take(per).toList(), sleeveSize: size),
      ],
    );
  }
}

/// Une étagère : pochettes debout, légèrement penchées, posées sur la planche.
class ShelfRow extends StatelessWidget {
  final PlatineTheme theme;
  final List<Sleeve> sleeves;
  final double sleeveSize;
  const ShelfRow({super.key, required this.theme, required this.sleeves, required this.sleeveSize});

  static const _gap = 14.0;

  /// Hauteur d'une étagère pour des pochettes de taille [sleeveSize].
  static double heightFor(double sleeveSize) => _gap + sleeveSize + WoodPlank.totalHeight();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: _gap),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, s) in sleeves.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: SleeveOnShelf(
                      theme: theme,
                      sleeve: s,
                      size: sleeveSize,
                      tilt: ((s.id.hashCode % 5) - 2) * 0.012 + (i.isEven ? 0.0 : 0.006),
                    ),
                  ),
              ],
            ),
          ),
          WoodPlank(theme: theme),
        ],
      ),
    );
  }
}

class SleeveOnShelf extends StatelessWidget {
  final PlatineTheme theme;
  final Sleeve sleeve;
  final double size;
  final double tilt;
  const SleeveOnShelf({super.key, required this.theme, required this.sleeve, required this.size, required this.tilt});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).push(SleeveScreen.route(sleeve.id)),
      child: Transform.rotate(
        angle: tilt,
        alignment: Alignment.bottomCenter,
        child: Hero(
          tag: 'sleeve-${sleeve.id}',
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(2),
              boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 10, offset: Offset(2, 4))],
            ),
            child: Stack(
              children: [
                if (sleeve.kind == SleeveKind.playlist)
                  PlaylistCover(emoji: sleeve.emoji, name: sleeve.title, coverPath: sleeve.coverPath, size: size)
                else
                  CoverArt(path: sleeve.coverPath, title: sleeve.title, theme: theme, size: size),
                // Usure du carton sur les bords
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.white.withValues(alpha: 0.12),
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.25),
                        ],
                        stops: const [0, 0.25, 1],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
