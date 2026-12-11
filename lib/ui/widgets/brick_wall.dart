import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../theme/platine_theme.dart';

/// Mur de briques façon texture : briques aux teintes variées, joints en retrait,
/// grain, et une lumière chaude de lampe en haut de l'écran.
///
/// Performances : le motif est dessiné une seule fois dans une image (un « carreau »
/// qui se répète sans couture), puis posé en mosaïque. Le contenu est isolé dans un
/// [RepaintBoundary] : défiler une liste, survoler un bouton à la souris ou animer
/// la platine ne redessine plus le mur.
class BrickWall extends StatelessWidget {
  final PlatineTheme theme;
  final Widget? child;
  const BrickWall({super.key, required this.theme, this.child});

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return CustomPaint(
      painter: _WallPainter(theme, dpr),
      isComplex: true,
      child: RepaintBoundary(child: child ?? const SizedBox.expand()),
    );
  }
}

/// Dimensions d'une brique et du carreau répété (nombre entier de briques
/// et de paires de rangées, pour que les bords se raccordent).
const double _bw = 58.0, _bh = 20.0, _gap = 3.5;
const int _tileCols = 16, _tileRows = 12;
const double _tileW = (_bw + _gap) * _tileCols;
const double _tileH = (_bh + _gap) * _tileRows;

/// Carreaux déjà dessinés, par thème et densité de pixels.
final Map<(PlatineTheme, double), ui.Image> _tileCache = {};

ui.Image _tile(PlatineTheme t, double dpr) {
  return _tileCache.putIfAbsent((t, dpr), () {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(dpr);
    _paintTile(canvas, t);
    final picture = recorder.endRecording();
    final img = picture.toImageSync((_tileW * dpr).ceil(), (_tileH * dpr).ceil());
    picture.dispose();
    return img;
  });
}

void _paintTile(Canvas canvas, PlatineTheme t) {
  canvas.clipRect(const Rect.fromLTWH(0, 0, _tileW, _tileH));
  canvas.drawRect(const Rect.fromLTWH(0, 0, _tileW, _tileH), Paint()..color = t.mortar);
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
  final joint = Paint()
    ..color = Colors.black.withValues(alpha: 0.35)
    ..strokeWidth = 1.2;
  final chip = Paint()..color = t.mortar.withValues(alpha: 0.8);

  for (var row = 0; row < _tileRows; row++) {
    final y = row * (_bh + _gap);
    final offset = row.isEven ? 0.0 : -(_bw + _gap) / 2;
    for (var col = 0; col < _tileCols; col++) {
      final x = offset + col * (_bw + _gap);
      // Tirages aléatoires faits une fois par brique, pour pouvoir la
      // redessiner à l'identique de l'autre côté du carreau.
      final base = tones[rnd.nextInt(tones.length)];
      final shade = (rnd.nextDouble() - 0.5) * 0.12;
      final c = shade > 0 ? Color.lerp(base, Colors.white, shade)! : Color.lerp(base, Colors.black, -shade)!;
      final specks = [
        for (var i = 0; i < 10; i++)
          (
            rnd.nextBool(),
            0.05 + rnd.nextDouble() * 0.07,
            Offset(rnd.nextDouble() * _bw, rnd.nextDouble() * _bh),
            0.6 + rnd.nextDouble() * 1.1,
          ),
      ];
      Offset? chipAt;
      if (rnd.nextDouble() > 0.85) {
        chipAt = Offset(rnd.nextBool() ? 2 : _bw - 2, rnd.nextDouble() * _bh);
      }

      void brickAt(double bx) {
        final rect = Rect.fromLTWH(bx, y, _bw, _bh);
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
        canvas.drawLine(Offset(bx + 1, y + _bh + 0.8), Offset(bx + _bw, y + _bh + 0.8), joint);
        // Grain : petits points clairs et sombres
        for (final (dark, alpha, at, radius) in specks) {
          speck.color = (dark ? Colors.black : Colors.white).withValues(alpha: alpha);
          canvas.drawCircle(Offset(bx, y) + at, radius, speck);
        }
        // Quelques éclats sur les bords
        if (chipAt != null) canvas.drawCircle(Offset(bx, y) + chipAt, 2.2, chip);
      }

      brickAt(x);
      // Brique coupée par le bord gauche : sa suite apparaît à droite.
      if (x < 0) brickAt(x + _tileW);
    }
  }
}

class _WallPainter extends CustomPainter {
  final PlatineTheme t;
  final double dpr;
  _WallPainter(this.t, this.dpr);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final img = _tile(t, dpr);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ImageShader(
          img,
          TileMode.repeated,
          TileMode.repeated,
          (Matrix4.identity()..scaleByDouble(1 / dpr, 1 / dpr, 1, 1)).storage,
        )
        ..filterQuality = FilterQuality.low,
    );
    // Lumière chaude de lampe en haut, pénombre vers les bords.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -1.1),
          radius: 1.5,
          colors: [
            const Color(0xFFFFC98A).withValues(alpha: 0.16),
            Colors.transparent,
            Colors.black.withValues(alpha: 0.55),
          ],
          stops: const [0, 0.5, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _WallPainter old) => old.t != t || old.dpr != dpr;
}
