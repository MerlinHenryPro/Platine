import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/audio_handler.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/sticker.dart';
import '../widgets/vinyl_disc.dart';
import 'sleeve_screen.dart' show formatDuration;

/// Un tour de disque à 33 ⅓ tours/min = 1,8 s de musique.
/// C'est ce qui relie l'angle du disque à la position dans le morceau :
/// tourner le disque d'un tour en arrière recule de 1,8 s, comme une vraie platine.
const double secondsPerTurn = 60 / (100 / 3);

/// Écran de lecture : la platine (en haut ou à gauche) et
/// l'interface classique (en bas ou à droite).
class PlayerScreen extends StatelessWidget {
  const PlayerScreen({super.key});

  static Route<void> route() => PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 400),
        pageBuilder: (_, _, _) => const PlayerScreen(),
        transitionsBuilder: (_, a, _, child) => SlideTransition(
          position: Tween(begin: const Offset(0, 1), end: Offset.zero)
              .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: child,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final size = MediaQuery.sizeOf(context);
    final wide = size.width > size.height * 1.1;

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.keyboard_arrow_down_rounded, color: theme.paper, size: 32),
                    onPressed: () => Navigator.pop(context),
                  ),
                  const Spacer(),
                  Sticker('SUR LA PLATINE', theme: theme, size: 18),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.queue_music_rounded, color: theme.paper),
                    onPressed: () => _showQueue(context),
                  ),
                ],
              ),
              Expanded(
                child: wide
                    ? Row(
                        children: [
                          const Expanded(flex: 5, child: Center(child: Turntable())),
                          Expanded(flex: 4, child: Center(child: ClassicControls(theme: theme))),
                        ],
                      )
                    : Column(
                        children: [
                          const Expanded(child: Center(child: Turntable())),
                          ClassicControls(theme: theme),
                          const SizedBox(height: 12),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showQueue(BuildContext context) {
    final audio = context.read<PlatineAudioHandler>();
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => StreamBuilder<List<MediaItem>>(
        stream: audio.queue,
        builder: (c, snap) {
          final q = snap.data ?? const [];
          final current = audio.player.currentIndex;
          return ListView.builder(
            itemCount: q.length,
            itemBuilder: (c, i) => ListTile(
              selected: i == current,
              leading: Icon(i == current ? Icons.album : Icons.music_note),
              title: Text(q[i].title),
              subtitle: Text(q[i].artist ?? ''),
              onTap: () {
                audio.skipToQueueItem(i);
                Navigator.pop(c);
              },
            ),
          );
        },
      ),
    );
  }
}

/// La platine : socle, plateau, disque (scratchable) et bras de lecture.
class Turntable extends StatefulWidget {
  const Turntable({super.key});

  @override
  State<Turntable> createState() => _TurntableState();
}

class _TurntableState extends State<Turntable> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final PlatineAudioHandler _audio;

  // Scratch
  bool _scratching = false;
  bool _wasPlaying = false;
  double _lastAngle = 0;
  double _scratchSeconds = 0; // position pendant le scratch
  double _turnAccum = 0; // pour le retour haptique
  DateTime _lastSeek = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _audio = context.read<PlatineAudioHandler>();
    // Redessine à chaque image : l'angle du disque suit la position de lecture.
    _ticker = createTicker((_) => setState(() {}))..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  double get _positionSeconds =>
      _scratching ? _scratchSeconds : _audio.livePosition.inMilliseconds / 1000.0;

  double get _durationSeconds {
    final d = _audio.player.duration ?? _audio.currentTrack?.duration ?? Duration.zero;
    return d.inMilliseconds / 1000.0;
  }

  double _angleAt(Offset local, Offset center) => atan2(local.dy - center.dy, local.dx - center.dx);

  void _onScratchStart(DragStartDetails d, Offset center) {
    _wasPlaying = _audio.player.playing;
    _scratching = true;
    _scratchSeconds = _audio.livePosition.inMilliseconds / 1000.0;
    _lastAngle = _angleAt(d.localPosition, center);
    _turnAccum = 0;
    _audio.pause();
  }

  void _onScratchUpdate(DragUpdateDetails d, Offset center) {
    final a = _angleAt(d.localPosition, center);
    var delta = a - _lastAngle;
    // Ramène dans ]-π, π] pour gérer le passage par ±π.
    if (delta > pi) delta -= 2 * pi;
    if (delta < -pi) delta += 2 * pi;
    _lastAngle = a;

    // Sens horaire = avance, sens anti-horaire = recul.
    _scratchSeconds = (_scratchSeconds + delta / (2 * pi) * secondsPerTurn)
        .clamp(0.0, max(0.0, _durationSeconds - 0.05));

    _turnAccum += delta.abs();
    if (_turnAccum > pi / 3) {
      _turnAccum = 0;
      HapticFeedback.selectionClick();
    }
    // Seek limité à ~12 fois/s pour ne pas saturer le lecteur.
    final now = DateTime.now();
    if (now.difference(_lastSeek).inMilliseconds > 80) {
      _lastSeek = now;
      _audio.seek(Duration(milliseconds: (_scratchSeconds * 1000).round()));
    }
  }

  Future<void> _onScratchEnd() async {
    if (!_scratching) return;
    final target = Duration(milliseconds: (_scratchSeconds * 1000).round());
    await _audio.seek(target);
    _scratching = false;
    if (_wasPlaying) await _audio.play();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final track = _audio.currentTrack;
    final pos = _positionSeconds;
    final dur = _durationSeconds;
    final progress = dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0;
    final discAngle = pos / secondsPerTurn * 2 * pi;

    return LayoutBuilder(builder: (context, c) {
      // Socle carré-ish, le disque occupe ~78 % de la largeur.
      final deckW = min(c.maxWidth - 24, c.maxHeight / 0.86).clamp(200.0, 720.0);
      final deckH = deckW * 0.86;
      final disc = deckW * 0.74;
      final discCenter = Offset(deckW * 0.43, deckH * 0.5);

      return SizedBox(
        width: deckW,
        height: deckH,
        child: Stack(
          children: [
            // Socle
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [const Color(0xFF3B3C42), theme.platter, const Color(0xFF17171B)],
                  ),
                  borderRadius: BorderRadius.circular(deckW * 0.04),
                  border: Border.all(color: Colors.black, width: 3),
                  boxShadow: [
                    const BoxShadow(color: Colors.black, blurRadius: 30, offset: Offset(0, 16)),
                    BoxShadow(color: theme.neonAlt.withValues(alpha: 0.12), blurRadius: 40, spreadRadius: 2),
                  ],
                ),
              ),
            ),
            // Liseré néon façon platine moderne
            Positioned(
              left: deckW * 0.04,
              right: deckW * 0.04,
              bottom: deckH * 0.035,
              child: Container(
                height: 3,
                decoration: BoxDecoration(
                  color: theme.neonAlt,
                  boxShadow: [BoxShadow(color: theme.neonAlt, blurRadius: 10)],
                ),
              ),
            ),
            // Plateau
            Positioned(
              left: discCenter.dx - disc * 0.53,
              top: discCenter.dy - disc * 0.53,
              child: Container(
                width: disc * 1.06,
                height: disc * 1.06,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF0D0D10),
                  border: Border.all(color: const Color(0xFF55565C), width: 2),
                  boxShadow: const [BoxShadow(color: Colors.black, blurRadius: 12)],
                ),
              ),
            ),
            // Disque scratchable
            Positioned(
              left: discCenter.dx - disc / 2,
              top: discCenter.dy - disc / 2,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: track == null ? null : (d) => _onScratchStart(d, Offset(disc / 2, disc / 2)),
                onPanUpdate: track == null ? null : (d) => _onScratchUpdate(d, Offset(disc / 2, disc / 2)),
                onPanEnd: track == null ? null : (_) => _onScratchEnd(),
                onPanCancel: track == null ? null : _onScratchEnd,
                child: Hero(
                  tag: 'disc',
                  child: VinylDisc(
                    size: disc,
                    theme: theme,
                    angle: discAngle,
                    title: track?.title ?? 'PLATINE',
                    coverPath: track?.coverPath,
                  ),
                ),
              ),
            ),
            // Bras de lecture
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _TonearmPainter(
                    theme: theme,
                    pivot: Offset(deckW * 0.88, deckH * 0.16),
                    length: deckW * 0.62,
                    // De l'extérieur (début) vers l'intérieur (fin) du disque.
                    angle: track == null ? 1.62 : _lerp(1.97, 2.29, progress),
                    lifted: _scratching,
                  ),
                ),
              ),
            ),
            // Boutons de vitesse (décor)
            Positioned(
              left: deckW * 0.04,
              bottom: deckH * 0.08,
              child: Column(
                children: [
                  _speedButton(theme, '33', true, deckW),
                  SizedBox(height: deckW * 0.015),
                  _speedButton(theme, '45', false, deckW),
                ],
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _speedButton(PlatineTheme theme, String label, bool on, double deckW) => Container(
        width: deckW * 0.09,
        height: deckW * 0.05,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? theme.neon : const Color(0xFF2C2D33),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Colors.black),
          boxShadow: on ? [BoxShadow(color: theme.neon.withValues(alpha: 0.6), blurRadius: 8)] : null,
        ),
        child: Text(label, style: theme.display(deckW * 0.035, color: on ? theme.ink : theme.paper)),
      );
}

double _lerp(double a, double b, double t) => a + (b - a) * t;

/// Bras : contrepoids + pivot + tube + cellule. [angle] mesuré depuis l'axe X.
class _TonearmPainter extends CustomPainter {
  final PlatineTheme theme;
  final Offset pivot;
  final double length;
  final double angle;
  final bool lifted;
  _TonearmPainter({required this.theme, required this.pivot, required this.length, required this.angle, required this.lifted});

  @override
  void paint(Canvas canvas, Size size) {
    final dir = Offset(cos(angle), sin(angle));
    final lift = lifted ? const Offset(4, -6) : Offset.zero;
    final end = pivot + dir * length + lift;
    final counter = pivot - dir * (length * 0.12);

    // Ombre
    canvas.drawLine(pivot + const Offset(6, 8), end + const Offset(6, 8) + lift * 2,
        Paint()..color = Colors.black54..strokeWidth = length * 0.035..strokeCap = StrokeCap.round);
    // Tube
    canvas.drawLine(counter, end,
        Paint()..color = const Color(0xFFD9DADF)..strokeWidth = length * 0.028..strokeCap = StrokeCap.round);
    // Contrepoids
    canvas.drawCircle(counter, length * 0.06, Paint()..color = const Color(0xFF1F2024));
    canvas.drawCircle(counter, length * 0.06, Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = Colors.black);
    // Pivot
    canvas.drawCircle(pivot, length * 0.09, Paint()..color = const Color(0xFF2C2D33));
    canvas.drawCircle(pivot, length * 0.045, Paint()..color = theme.neon);
    // Cellule (tête)
    canvas.save();
    canvas.translate(end.dx, end.dy);
    canvas.rotate(angle + 0.35);
    final head = Rect.fromCenter(center: Offset.zero, width: length * 0.14, height: length * 0.07);
    canvas.drawRRect(RRect.fromRectAndRadius(head, const Radius.circular(3)), Paint()..color = theme.ink);
    canvas.drawRRect(RRect.fromRectAndRadius(head.deflate(2), const Radius.circular(2)), Paint()..color = theme.neon);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TonearmPainter old) =>
      old.angle != angle || old.lifted != lifted || old.pivot != pivot || old.length != length;
}

/// L'interface « appli de musique classique » : titre, barre de progression, boutons.
class ClassicControls extends StatefulWidget {
  final PlatineTheme theme;
  const ClassicControls({super.key, required this.theme});

  @override
  State<ClassicControls> createState() => _ClassicControlsState();
}

class _ClassicControlsState extends State<ClassicControls> {
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final audio = context.read<PlatineAudioHandler>();
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StreamBuilder<MediaItem?>(
              stream: audio.mediaItem,
              builder: (context, snap) {
                final item = snap.data;
                return Column(
                  children: [
                    Text(item?.title ?? 'Aucun disque', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: theme.display(32)),
                    const SizedBox(height: 2),
                    Text([item?.artist, item?.album].whereType<String>().join(' · '),
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: theme.body(17, color: theme.neonAlt)),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            StreamBuilder<Duration>(
              stream: audio.player.positionStream,
              builder: (context, snap) {
                final pos = snap.data ?? Duration.zero;
                final dur = audio.player.duration ?? Duration.zero;
                final maxMs = dur.inMilliseconds.toDouble().clamp(1.0, double.infinity);
                final value = (_dragValue ?? pos.inMilliseconds.toDouble()).clamp(0.0, maxMs);
                return Column(
                  children: [
                    Slider(
                      value: value,
                      max: maxMs,
                      onChanged: (v) => setState(() => _dragValue = v),
                      onChangeEnd: (v) {
                        audio.seek(Duration(milliseconds: v.round()));
                        setState(() => _dragValue = null);
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(formatDuration(Duration(milliseconds: value.round())),
                              style: theme.body(14)),
                          Text(formatDuration(dur), style: theme.body(14)),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 4),
            StreamBuilder<PlaybackState>(
              stream: audio.playbackState,
              builder: (context, snap) {
                final s = snap.data;
                final playing = s?.playing ?? false;
                final shuffle = s?.shuffleMode == AudioServiceShuffleMode.all;
                final repeat = s?.repeatMode ?? AudioServiceRepeatMode.none;
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(
                      icon: Icon(Icons.shuffle_rounded, color: shuffle ? theme.neon : theme.paper.withValues(alpha: 0.6)),
                      onPressed: () => audio.setShuffleMode(
                          shuffle ? AudioServiceShuffleMode.none : AudioServiceShuffleMode.all),
                    ),
                    IconButton(
                      iconSize: 38,
                      icon: Icon(Icons.skip_previous_rounded, color: theme.paper),
                      onPressed: audio.skipToPrevious,
                    ),
                    GestureDetector(
                      onTap: playing ? audio.pause : audio.play,
                      child: Container(
                        width: 74,
                        height: 74,
                        decoration: BoxDecoration(
                          color: theme.neon,
                          shape: BoxShape.circle,
                          border: Border.all(color: theme.ink, width: 3),
                          boxShadow: [BoxShadow(color: theme.neon.withValues(alpha: 0.5), blurRadius: 20)],
                        ),
                        child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 44, color: theme.ink),
                      ),
                    ),
                    IconButton(
                      iconSize: 38,
                      icon: Icon(Icons.skip_next_rounded, color: theme.paper),
                      onPressed: audio.skipToNext,
                    ),
                    IconButton(
                      icon: Icon(
                        repeat == AudioServiceRepeatMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                        color: repeat == AudioServiceRepeatMode.none ? theme.paper.withValues(alpha: 0.6) : theme.neon,
                      ),
                      onPressed: () => audio.setRepeatMode(switch (repeat) {
                        AudioServiceRepeatMode.none => AudioServiceRepeatMode.all,
                        AudioServiceRepeatMode.all => AudioServiceRepeatMode.one,
                        _ => AudioServiceRepeatMode.none,
                      }),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
