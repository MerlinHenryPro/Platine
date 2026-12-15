import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../services/cover_colors.dart';
import '../../theme/platine_theme.dart';

/// Couleur de boîtier de secours (pas de pochette ou couleur pas encore calculée).
Color fallbackShell(String seed) {
  const shells = [Color(0xFF2B2522), Color(0xFF5B4636), Color(0xFF8A7A62), Color(0xFF6B3B2E)];
  return shells[seed.hashCode.abs() % shells.length];
}

/// Couleur du boîtier : la couleur la plus présente de la pochette, un peu
/// assombrie pour garder l'aspect plastique.
Color shellColor(Color? dominant, String seed) {
  if (dominant == null) return fallbackShell(seed);
  final hsl = HSLColor.fromColor(dominant);
  return hsl.withLightness(hsl.lightness.clamp(0.16, 0.62)).toColor();
}

/// Voile posé sur la pochette floutée de l'étiquette : la couleur dominante
/// (pour qu'il ne reste qu'elle), assombrie pour que le texte clair se lise.
Color labelTint(Color? dominant) {
  if (dominant == null) return Colors.black.withValues(alpha: 0.25);
  return Color.lerp(dominant, Colors.black, 0.3)!.withValues(alpha: 0.6);
}

/// La pochette en fond, zoomée et floutée : il n'en reste que les couleurs.
class BlurredCover extends StatelessWidget {
  final String path;
  final double sigma;
  final double zoom;
  const BlurredCover({super.key, required this.path, this.sigma = 8, this.zoom = 2.2});

  @override
  Widget build(BuildContext context) {
    // Décodée en tout petit : le flou n'a pas besoin de plus, et c'est très léger.
    // Sans flou (sigma 0), l'agrandissement d'une image de 12 px suffit à
    // la rendre floue, sans le coût d'un filtre (utile pour les longues listes).
    final img = Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: sigma > 0 ? 40 : 12,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    final zoomed = Transform.scale(
      scale: zoom,
      child: SizedBox.expand(child: img),
    );
    if (sigma <= 0) return ClipRect(child: zoomed);
    return ClipRect(
      child: ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
        child: zoomed,
      ),
    );
  }
}

/// Cassette audio vue de face : boîtier à la couleur de la pochette, étiquette
/// faite de la pochette floutée, fenêtre aux deux bobines.
class CassetteTape extends StatelessWidget {
  final String title;
  final String artist;
  final PlatineTheme theme;
  final double width;
  final double reelAngle;

  /// Pochette du morceau (fond de l'étiquette et couleur du boîtier).
  final String? coverPath;
  const CassetteTape({
    this.coverPath,
    super.key,
    required this.title,
    required this.artist,
    required this.theme,
    this.width = 150,
    this.reelAngle = 0,
  });

  @override
  Widget build(BuildContext context) =>
      CoverColorBuilder(path: coverPath, builder: (context, dominant) => _build(shellColor(dominant, title), dominant));

  Widget _build(Color shell, Color? dominant) {
    final h = width * 0.63;
    final hasCover = coverPath != null;
    final textColor = hasCover ? const Color(0xFFF8F1E6) : theme.ink;
    final shadows = hasCover ? const [Shadow(color: Colors.black54, blurRadius: 4)] : null;
    return Container(
      width: width,
      height: h,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.lerp(shell, Colors.white, 0.12)!, shell, Color.lerp(shell, Colors.black, 0.25)!],
        ),
        borderRadius: BorderRadius.circular(width * 0.05),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 6, offset: Offset(1, 3))],
      ),
      padding: EdgeInsets.all(width * 0.06),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Stack(
          children: [
            if (hasCover) ...[
              Positioned.fill(
                child: BlurredCover(path: coverPath!, sigma: width * 0.05, zoom: 1.5),
              ),
              Positioned.fill(child: ColoredBox(color: labelTint(dominant))),
            ] else
              Positioned.fill(child: ColoredBox(color: const Color(0xFFF1E6D2))),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: width * 0.04, vertical: width * 0.025),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme
                        .body(width * 0.095, color: textColor, weight: FontWeight.w700)
                        .copyWith(shadows: shadows),
                  ),
                  Container(height: 1, color: textColor.withValues(alpha: 0.4)),
                  const Spacer(),
                  // Fenêtre avec bobines
                  Center(
                    child: Container(
                      width: width * 0.62,
                      height: h * 0.26,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1B1B1F),
                        borderRadius: BorderRadius.circular(h * 0.15),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [_reel(h * 0.22), _reel(h * 0.22)],
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme
                        .body(width * 0.075, color: textColor.withValues(alpha: 0.85))
                        .copyWith(shadows: shadows),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _reel(double s) => Transform.rotate(
    angle: reelAngle,
    child: Container(
      width: s,
      height: s,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: theme.paper,
        border: Border.all(color: Colors.black, width: s * 0.12),
      ),
      child: Icon(Icons.settings, size: s * 0.6, color: Colors.black54),
    ),
  );
}

/// Tranche d'une cassette rangée dans le rack : boîtier à la couleur de la
/// pochette, bande d'étiquette (pochette floutée) avec titre et artiste.
class CassetteSpine extends StatelessWidget {
  final String title;
  final String artist;
  final String? coverPath;
  final PlatineTheme theme;
  final double height;
  final Widget? trailing;
  const CassetteSpine({
    super.key,
    required this.title,
    required this.artist,
    required this.coverPath,
    required this.theme,
    this.height = 40,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) =>
      CoverColorBuilder(path: coverPath, builder: (context, dominant) => _build(shellColor(dominant, title), dominant));

  Widget _build(Color shell, Color? dominant) {
    final hasCover = coverPath != null;
    final textColor = hasCover ? const Color(0xFFF8F1E6) : theme.ink;
    final shadows = hasCover ? const [Shadow(color: Colors.black54, blurRadius: 3)] : null;
    return Container(
      height: height,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.lerp(shell, Colors.white, 0.18)!, shell, Color.lerp(shell, Colors.black, 0.35)!],
          stops: const [0, 0.45, 1],
        ),
        borderRadius: BorderRadius.circular(3),
        boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 3, offset: Offset(0, 2))],
      ),
      padding: EdgeInsets.symmetric(horizontal: height * 0.22, vertical: height * 0.16),
      child: Row(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: Stack(
                children: [
                  if (hasCover) ...[
                    Positioned.fill(child: BlurredCover(path: coverPath!, sigma: 0, zoom: 1.5)),
                    Positioned.fill(child: ColoredBox(color: labelTint(dominant))),
                  ] else
                    const Positioned.fill(child: ColoredBox(color: Color(0xFFF1E6D2))),
                  Positioned.fill(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: height * 0.22),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: title,
                                style: theme.body(height * 0.34, color: textColor, weight: FontWeight.w700),
                              ),
                              if (artist.isNotEmpty)
                                TextSpan(
                                  text: '   $artist',
                                  style: theme.body(height * 0.3, color: textColor.withValues(alpha: 0.8)),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(shadows: shadows),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
