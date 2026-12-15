import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../../services/audio_handler.dart';
import '../../theme/platine_theme.dart';
import '../../services/cover_colors.dart';
import 'cassette.dart';
import 'cover_art.dart';
import 'scrubber.dart';

/// Une rotation de bobine = 1,5 s de musique (visuel).
const double _secondsPerReelTurn = 1.5;

/// Glisser sur toute la largeur de la cassette = 20 s de musique.
const double _secondsPerWidth = 20;

/// Lecteur de cassettes : la cassette est dans la trappe d'un radiocassette,
/// les bobines tournent, la bande passe de la bobine gauche à la droite.
/// On rembobine ou avance en faisant glisser la cassette vers la gauche ou la droite.
class CassetteDeck extends StatefulWidget {
  const CassetteDeck({super.key});

  @override
  State<CassetteDeck> createState() => _CassetteDeckState();
}

class _CassetteDeckState extends State<CassetteDeck> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final PlatineAudioHandler _audio;
  late final Scrubber _scrub;
  double _reelAngle = 0;
  double _lastPos = 0;
  Duration _lastTick = Duration.zero;
  double _width = 300;

  @override
  void initState() {
    super.initState();
    _audio = context.read<PlatineAudioHandler>();
    _scrub = Scrubber(_audio);
    _lastPos = _scrub.position;
    _ticker = createTicker(_onTick)..start();
    // Le ticker se met en veille quand rien ne bouge ; lecture, pause,
    // seek ou changement de morceau le réveillent.
    _wakeSubs = [_audio.playbackState.listen((_) => _wake()), _audio.mediaItem.listen((_) => _wake())];
  }

  late final List<StreamSubscription<Object?>> _wakeSubs;

  void _wake() {
    if (mounted) _ticker.muted = false;
  }

  void _onTick(Duration elapsed) {
    final dt = ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _lastTick = elapsed;
    _scrub.tick(dt);
    final pos = _scrub.position;
    final d = pos - _lastPos;
    if (_scrub.engaged || d.abs() < 1.0) _reelAngle += d / _secondsPerReelTurn * 2 * pi;
    _lastPos = pos;
    // Ne reconstruire que si quelque chose bouge (rien en pause).
    final state = (
      _reelAngle,
      pos.floor(),
      _scrub.engaged,
      _scrub.velocity < 0,
      _audio.player.playing,
      _audio.currentTrack,
      (_scrub.duration > 0 ? pos / _scrub.duration * 2000 : 0).round(),
    );
    if (state != _shown) {
      _shown = state;
      _idleFrames = 0;
      setState(() {});
    } else if (!_audio.player.playing && !_scrub.engaged && ++_idleFrames > 30) {
      // À l'arrêt depuis une demi-seconde : plus aucune image calculée.
      _ticker.muted = true;
    }
  }

  /// Dernier état affiché.
  Object? _shown;
  int _idleFrames = 0;

  @override
  void dispose() {
    for (final sub in _wakeSubs) {
      sub.cancel();
    }
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final track = _audio.currentTrack;
    final pos = _scrub.position;
    final dur = _scrub.duration;
    final progress = dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0;
    final playing = _audio.player.playing || _scrub.engaged;

    return LayoutBuilder(
      builder: (context, c) {
        final w = min(c.maxWidth - 24, c.maxHeight / 0.78).clamp(220.0, 680.0);
        final h = w * 0.78;
        _width = w * 0.86;
        return SizedBox(
          width: w,
          height: h,
          child: Container(
            // Façade du radiocassette
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF3A302A), Color(0xFF2A221E), Color(0xFF1E1815)],
              ),
              borderRadius: BorderRadius.circular(w * 0.04),
              boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 30, offset: Offset(0, 16))],
            ),
            padding: EdgeInsets.all(w * 0.05),
            child: Column(
              children: [
                // Trappe vitrée avec la cassette
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF14100E),
                      borderRadius: BorderRadius.circular(w * 0.025),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
                    ),
                    alignment: Alignment.center,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {},
                      onHorizontalDragStart: track == null
                          ? null
                          : (_) {
                              _wake();
                              _scrub.start();
                            },
                      onHorizontalDragUpdate: track == null
                          ? null
                          : (d) => _scrub.move(d.delta.dx / _width * _secondsPerWidth),
                      onHorizontalDragEnd: track == null ? null : (_) => _scrub.end(),
                      onHorizontalDragCancel: track == null ? null : _scrub.end,
                      child: Stack(
                        children: [
                          RepaintBoundary(
                            child: CoverColorBuilder(
                              path: track?.coverPath,
                              builder: (context, dominant) => CustomPaint(
                                size: Size(_width, _width * 0.63),
                                painter: _CassettePainter(
                                  shell: shellColor(dominant, track?.title ?? ''),
                                  label: dominant == null ? null : Color.lerp(dominant, Colors.black, 0.3),
                                  theme: theme,
                                  title: track?.title ?? 'Pas de cassette',
                                  artist: track?.artist ?? '',
                                  progress: progress,
                                  reelAngle: _reelAngle,
                                  coverSpace: track?.coverPath != null ? _width * 0.63 * 0.24 : 0,
                                ),
                              ),
                            ),
                          ),
                          // Pochette du morceau collée sur l'étiquette.
                          if (track?.coverPath != null)
                            Positioned(
                              right: _width * 0.09,
                              top: _width * 0.63 * 0.1,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: CoverArt(
                                  path: track!.coverPath,
                                  title: track.title,
                                  theme: theme,
                                  size: _width * 0.63 * 0.21,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: w * 0.04),
                // Compteur et voyant
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: playing ? theme.neon : const Color(0xFF4A3B32),
                        boxShadow: playing
                            ? [BoxShadow(color: theme.neon.withValues(alpha: 0.6), blurRadius: 8)]
                            : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      _scrub.engaged ? (_scrub.velocity < 0 ? 'REW' : 'FF') : (playing ? 'PLAY' : 'STOP'),
                      style: theme
                          .body(14, color: theme.paper.withValues(alpha: 0.7), weight: FontWeight.w600)
                          .copyWith(letterSpacing: 2),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(4)),
                      child: Text(
                        (pos.floor()).toString().padLeft(4, '0'),
                        style: theme
                            .body(15, color: theme.neon, weight: FontWeight.w600)
                            .copyWith(fontFeatures: const [FontFeature.tabularFigures()], letterSpacing: 2),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CassettePainter extends CustomPainter {
  final PlatineTheme theme;
  final Color shell; // boîtier : couleur dominante de la pochette
  final Color? label; // étiquette teintée (null : papier crème)
  final String title;
  final String artist;
  final double progress;
  final double reelAngle;
  final double coverSpace; // place laissée à droite de l'étiquette pour la pochette
  _CassettePainter({
    required this.shell,
    this.label,
    this.coverSpace = 0,
    required this.theme,
    required this.title,
    required this.artist,
    required this.progress,
    required this.reelAngle,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final body = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(w * 0.035));
    // Boîtier
    canvas.drawRRect(body, Paint()..color = shell);
    canvas.drawRRect(
      body.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white.withValues(alpha: 0.06),
    );
    // Vis
    for (final p in [
      Offset(w * 0.04, h * 0.06),
      Offset(w * 0.96, h * 0.06),
      Offset(w * 0.04, h * 0.94),
      Offset(w * 0.96, h * 0.94),
    ]) {
      canvas.drawCircle(p, w * 0.01, Paint()..color = const Color(0xFF6B625C));
    }
    // Étiquette
    final label = Rect.fromLTWH(w * 0.07, h * 0.08, w * 0.86, h * 0.6);
    final tinted = this.label != null;
    canvas.drawRRect(
      RRect.fromRectAndRadius(label, Radius.circular(w * 0.015)),
      Paint()..color = this.label ?? const Color(0xFFF1E6D2),
    );
    canvas.drawRect(
      Rect.fromLTWH(label.left, label.top + h * 0.13, label.width, h * 0.012),
      Paint()..color = theme.brick.withValues(alpha: 0.7),
    );
    _text(
      canvas,
      title,
      Offset(label.left + w * 0.03, label.top + h * 0.03),
      label.width - w * 0.06 - coverSpace,
      theme.display(w * 0.06, color: tinted ? const Color(0xFFF8F1E6) : const Color(0xFF2A201B)),
    );
    _text(
      canvas,
      artist,
      Offset(label.left + w * 0.03, label.top + h * 0.17),
      label.width - w * 0.06 - coverSpace,
      theme.body(w * 0.045, color: tinted ? const Color(0xDDF8F1E6) : const Color(0xFF5A4A40)),
    );

    // Fenêtre des bobines
    final win = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.22, h * 0.33, w * 0.56, h * 0.28),
      Radius.circular(h * 0.14),
    );
    canvas.drawRRect(win, Paint()..color = const Color(0xFF15110F));

    // Bobines : la bande passe de gauche à droite avec la progression.
    final hubR = h * 0.075;
    final maxR = h * 0.2;
    final leftC = Offset(w * 0.33, h * 0.47);
    final rightC = Offset(w * 0.67, h * 0.47);
    final leftR = hubR + (maxR - hubR) * (1 - progress);
    final rightR = hubR + (maxR - hubR) * progress;
    canvas.save();
    canvas.clipRRect(win);
    final tape = Paint()..color = const Color(0xFF3B2A20);
    canvas.drawCircle(leftC, leftR, tape);
    canvas.drawCircle(rightC, rightR, tape);
    // Brillance de la bande
    final sheen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.05);
    for (var r = hubR + 3; r < leftR; r += 3) {
      canvas.drawCircle(leftC, r, sheen);
    }
    for (var r = hubR + 3; r < rightR; r += 3) {
      canvas.drawCircle(rightC, r, sheen);
    }
    canvas.restore();
    _hub(canvas, leftC, hubR, reelAngle);
    _hub(canvas, rightC, hubR, reelAngle);

    // Fenêtre inférieure (têtes de lecture)
    final bottom = Path()
      ..moveTo(w * 0.2, h)
      ..lineTo(w * 0.26, h * 0.78)
      ..lineTo(w * 0.74, h * 0.78)
      ..lineTo(w * 0.8, h)
      ..close();
    canvas.drawPath(bottom, Paint()..color = const Color(0xFF231D1A));
    canvas.drawRect(Rect.fromLTWH(w * 0.27, h * 0.9, w * 0.46, h * 0.02), Paint()..color = const Color(0xFF3B2A20));
  }

  void _hub(Canvas canvas, Offset c, double r, double angle) {
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFFE9DFD0));
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(angle);
    final tooth = Paint()..color = const Color(0xFF2B2522);
    for (var i = 0; i < 6; i++) {
      canvas.rotate(pi / 3);
      canvas.drawRect(Rect.fromCenter(center: Offset(0, -r * 0.55), width: r * 0.22, height: r * 0.4), tooth);
    }
    canvas.restore();
    canvas.drawCircle(c, r * 0.3, Paint()..color = const Color(0xFF2B2522));
  }

  void _text(Canvas canvas, String text, Offset at, double maxWidth, TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxWidth);
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(covariant _CassettePainter old) =>
      old.shell != shell ||
      old.label != label ||
      old.progress != progress ||
      old.reelAngle != reelAngle ||
      old.title != title ||
      old.artist != artist ||
      old.coverSpace != coverSpace;
}
