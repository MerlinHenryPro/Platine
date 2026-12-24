import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/audio_handler.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/sticker.dart';
import '../widgets/cassette_deck.dart';
import '../widgets/cover_deck.dart';
import '../widgets/scrubber.dart';
import '../widgets/vinyl_disc.dart';
import '../widgets/track_tile.dart' show formatDuration;
import 'artist_screen.dart';
import 'cast_sheet.dart';
import 'lyrics_screen.dart';
import 'queue_sheet.dart';
import 'sleeve_screen.dart';
import 'track_actions.dart';

/// Rotation visuelle pendant la lecture : 1,8 s par tour (aspect d'un 33 tours).
const double visualSecondsPerTurn = 1.8;

/// Quand on tourne le disque à la main : un tour = 4 s de musique,
/// pour pouvoir revenir en arrière vite sans perdre la sensation de vinyle.
const double scratchSecondsPerTurn = 4.0;

/// Écran de lecture : la platine (en haut ou à gauche) et
/// l'interface classique (en bas ou à droite).
class PlayerScreen extends StatefulWidget {
  /// Forcer la cassette (true) ou le vinyle (false) ; null = automatique.
  final bool? cassette;
  const PlayerScreen({super.key, this.cassette});

  /// [fade] : apparition en fondu (après l'animation de la cassette sortie du rack).
  static Route<void> route({bool? cassette, bool fade = false}) => PageRouteBuilder(
    transitionDuration: const Duration(milliseconds: 400),
    pageBuilder: (_, _, _) => PlayerScreen(cassette: cassette),
    transitionsBuilder: (_, a, _, child) => fade
        ? FadeTransition(opacity: a, child: child)
        : SlideTransition(
      position: Tween(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
      child: child,
    ),
  );

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  /// null = automatique : cassette pour les morceaux hors album, vinyle sinon.
  late bool? _cassetteForced = widget.cassette;

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final audio = context.read<PlatineAudioHandler>();
    final size = MediaQuery.sizeOf(context);
    final wide = size.width > size.height * 1.1;
    // Mode « jaquette seule » : réglage gardé d'une session à l'autre.
    final coverOnly = context.select<LibraryService, bool>((l) => l.pref<bool>(kCoverOnlyPref) ?? false);

    return StreamBuilder<MediaItem?>(
      stream: audio.mediaItem,
      initialData: audio.mediaItem.value,
      builder: (context, _) {
        final cassette = _cassetteForced ?? (audio.currentTrack?.isLoose ?? false);
        final deck = coverOnly
            ? const CoverDeck()
            : cassette
                ? const CassetteDeck()
                : const Turntable();
        return _scaffold(context, theme, wide, deck, cassette, coverOnly);
      },
    );
  }

  Widget _scaffold(BuildContext context, PlatineTheme theme, bool wide, Widget deck, bool cassette, bool coverOnly) {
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
                  Sticker('En lecture', theme: theme, size: 18),
                  const Spacer(),
                  _ViewMenu(
                    theme: theme,
                    current: coverOnly ? _View.cover : (cassette ? _View.cassette : _View.vinyl),
                    onSelected: (v) {
                      final lib = context.read<LibraryService>();
                      if (v == _View.cover) {
                        lib.setPref(kCoverOnlyPref, true);
                        return;
                      }
                      if (coverOnly) lib.setPref(kCoverOnlyPref, false);
                      setState(() => _cassetteForced = v == _View.cassette);
                    },
                  ),
                  IconButton(
                    tooltip: 'Paroles',
                    icon: Icon(Icons.lyrics_outlined, color: theme.paper),
                    onPressed: () {
                      final t = context.read<PlatineAudioHandler>().currentTrack;
                      if (t != null) Navigator.of(context).push(LyricsScreen.route(t));
                    },
                  ),
                  IconButton(
                    tooltip: 'File d\'attente',
                    icon: Icon(Icons.queue_music_rounded, color: theme.paper),
                    onPressed: () => showQueueSheet(context),
                  ),
                  IconButton(
                    icon: Icon(Icons.more_vert_rounded, color: theme.paper),
                    onPressed: () {
                      final t = context.read<PlatineAudioHandler>().currentTrack;
                      if (t != null) showTrackActions(context, t);
                    },
                  ),
                ],
              ),
              Expanded(
                child: wide
                    ? Row(
                        children: [
                          // La platine s'anime à chaque image : on l'isole pour ne pas
                          // redessiner les boutons et le texte avec elle.
                          Expanded(
                            flex: 5,
                            child: Center(
                              child: RepaintBoundary(
                                child: WheelSeek(audio: context.read<PlatineAudioHandler>(), child: deck),
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 4,
                            child: Center(child: ClassicControls(theme: theme)),
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          Expanded(
                            child: Center(
                              child: RepaintBoundary(
                                child: WheelSeek(audio: context.read<PlatineAudioHandler>(), child: deck),
                              ),
                            ),
                          ),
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
}

/// Clé de préférence du mode « jaquette seule » (aussi dans Réglages).
const String kCoverOnlyPref = 'coverOnly';

enum _View { vinyl, cassette, cover }

/// Choix de l'affichage du lecteur : vinyle, cassette ou jaquette seule.
class _ViewMenu extends StatelessWidget {
  final PlatineTheme theme;
  final _View current;
  final ValueChanged<_View> onSelected;
  const _ViewMenu({required this.theme, required this.current, required this.onSelected});

  static const _labels = {
    _View.vinyl: ('Vinyle', Icons.album_rounded),
    _View.cassette: ('Cassette', Icons.radio_rounded),
    _View.cover: ('Jaquette seule', Icons.image_outlined),
  };

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<_View>(
      tooltip: 'Affichage du lecteur',
      icon: Icon(_labels[current]!.$2, color: theme.paper),
      initialValue: current,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final v in _View.values)
          PopupMenuItem(
            value: v,
            child: Row(
              children: [
                Icon(_labels[v]!.$2, size: 20),
                const SizedBox(width: 12),
                Expanded(child: Text(_labels[v]!.$1)),
                if (v == current) const Icon(Icons.check_rounded, size: 18),
              ],
            ),
          ),
      ],
    );
  }
}

/// La platine : socle, plateau, disque (à tourner à la main) et bras de lecture.
class Turntable extends StatefulWidget {
  const Turntable({super.key});

  @override
  State<Turntable> createState() => _TurntableState();
}

class _TurntableState extends State<Turntable> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final PlatineAudioHandler _audio;
  late final Scrubber _scrub;

  double _angle = 0; // angle affiché du disque
  double _lastPos = 0;
  double _lastFingerAngle = 0;
  Duration _lastTick = Duration.zero;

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
    final wasSpinning = _scrub.engaged && !_fingerDown;
    _scrub.tick(dt);
    final pos = _scrub.position;
    if (wasSpinning) {
      // Élan : le disque continue sur sa lancée.
      _angle += (pos - _lastPos) / scratchSecondsPerTurn * 2 * pi;
    } else if (!_scrub.engaged) {
      final d = pos - _lastPos;
      // Rotation normale ; un saut (piste suivante, seek) ne fait pas tourner le disque.
      if (d.abs() < 1.0) _angle += d / visualSecondsPerTurn * 2 * pi;
    }
    _lastPos = pos;
    // Ne reconstruire que si quelque chose bouge vraiment : en pause,
    // la platine ne consomme plus rien (avant, 60 reconstructions par seconde).
    final dur = _scrub.duration;
    final progress = dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0;
    final state = (_angle, (progress * 2000).round(), _scrub.engaged, _audio.currentTrack);
    if (state != _shown) {
      _shown = state;
      _idleFrames = 0;
      setState(() {});
    } else if (!_audio.playing && !_scrub.engaged && ++_idleFrames > 30) {
      // À l'arrêt depuis une demi-seconde : plus aucune image calculée.
      _ticker.muted = true;
    }
  }

  /// Dernier état affiché (angle, progression, bras levé, morceau).
  Object? _shown;
  int _idleFrames = 0;

  bool _fingerDown = false;

  @override
  void dispose() {
    for (final sub in _wakeSubs) {
      sub.cancel();
    }
    _ticker.dispose();
    super.dispose();
  }

  double _angleAt(Offset local, Offset center) => atan2(local.dy - center.dy, local.dx - center.dx);

  void _onPanStart(DragStartDetails d, Offset center) {
    _fingerDown = true;
    _wake();
    _lastFingerAngle = _angleAt(d.localPosition, center);
    _scrub.start();
    _lastPos = _scrub.position;
  }

  void _onPanUpdate(DragUpdateDetails d, Offset center) {
    final a = _angleAt(d.localPosition, center);
    var delta = a - _lastFingerAngle;
    if (delta > pi) delta -= 2 * pi;
    if (delta < -pi) delta += 2 * pi;
    _lastFingerAngle = a;
    // Le disque suit exactement le doigt ; la musique avance/recule en proportion.
    _angle += delta;
    _scrub.move(delta / (2 * pi) * scratchSecondsPerTurn);
    _lastPos = _scrub.position;
    setState(() {});
  }

  void _onPanEnd() {
    _fingerDown = false;
    _scrub.end();
    _lastPos = _scrub.position;
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final track = _audio.currentTrack;
    final pos = _scrub.position;
    final dur = _scrub.duration;
    final progress = dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0;

    return LayoutBuilder(
      builder: (context, c) {
        final deckW = min(c.maxWidth - 24, c.maxHeight / 0.86).clamp(200.0, 720.0);
        final deckH = deckW * 0.86;
        final disc = deckW * 0.74;
        final discCenter = Offset(deckW * 0.43, deckH * 0.5);
        final center = Offset(disc / 2, disc / 2);

        return SizedBox(
          width: deckW,
          height: deckH,
          child: Stack(
            children: [
              // Socle en noyer
              // (RepaintBoundary : le socle et son ombre floue ne sont dessinés qu'une fois,
              // pas à chaque image de la rotation.)
              Positioned.fill(
                child: RepaintBoundary(
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [theme.woodLight, theme.wood, theme.woodDark],
                      ),
                      borderRadius: BorderRadius.circular(deckW * 0.03),
                      boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 30, offset: Offset(0, 16))],
                    ),
                  ),
                ),
              ),
              // Plateau
              Positioned(
                left: discCenter.dx - disc * 0.53,
                top: discCenter.dy - disc * 0.53,
                child: RepaintBoundary(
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
              ),
              // Disque : on le tourne à la main
              Positioned(
                left: discCenter.dx - disc / 2,
                top: discCenter.dy - disc / 2,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {}, // un simple appui ne fait rien
                  onPanStart: track == null ? null : (d) => _onPanStart(d, center),
                  onPanUpdate: track == null ? null : (d) => _onPanUpdate(d, center),
                  onPanEnd: track == null ? null : (_) => _onPanEnd(),
                  onPanCancel: track == null ? null : _onPanEnd,
                  child: VinylDisc(
                    size: disc,
                    theme: theme,
                    angle: _angle,
                    title: track?.title ?? '',
                    coverPath: track?.coverPath,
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
                      angle: track == null ? 1.62 : _lerp(1.97, 2.29, progress),
                      lifted: _scrub.engaged,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

double _lerp(double a, double b, double t) => a + (b - a) * t;

/// Bras : contrepoids + pivot + tube + cellule. [angle] mesuré depuis l'axe X.
class _TonearmPainter extends CustomPainter {
  final PlatineTheme theme;
  final Offset pivot;
  final double length;
  final double angle;
  final bool lifted;
  _TonearmPainter({
    required this.theme,
    required this.pivot,
    required this.length,
    required this.angle,
    required this.lifted,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final dir = Offset(cos(angle), sin(angle));
    final lift = lifted ? const Offset(4, -6) : Offset.zero;
    final end = pivot + dir * length + lift;
    final counter = pivot - dir * (length * 0.12);

    // Ombre
    canvas.drawLine(
      pivot + const Offset(6, 8),
      end + const Offset(6, 8) + lift * 2,
      Paint()
        ..color = Colors.black54
        ..strokeWidth = length * 0.035
        ..strokeCap = StrokeCap.round,
    );
    // Tube
    canvas.drawLine(
      counter,
      end,
      Paint()
        ..color = const Color(0xFFD9DADF)
        ..strokeWidth = length * 0.028
        ..strokeCap = StrokeCap.round,
    );
    // Contrepoids
    canvas.drawCircle(counter, length * 0.06, Paint()..color = const Color(0xFF1F2024));
    canvas.drawCircle(
      counter,
      length * 0.06,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.black,
    );
    // Pivot
    canvas.drawCircle(pivot, length * 0.09, Paint()..color = const Color(0xFF2C2D33));
    canvas.drawCircle(pivot, length * 0.045, Paint()..color = const Color(0xFFBFC0C5));
    // Cellule (tête)
    canvas.save();
    canvas.translate(end.dx, end.dy);
    canvas.rotate(angle + 0.35);
    final head = Rect.fromCenter(center: Offset.zero, width: length * 0.14, height: length * 0.07);
    canvas.drawRRect(RRect.fromRectAndRadius(head, const Radius.circular(3)), Paint()..color = theme.ink);
    canvas.drawRRect(
      RRect.fromRectAndRadius(head.deflate(2), const Radius.circular(2)),
      Paint()..color = const Color(0xFF3A3A3E),
    );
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
                    Text(
                      item?.title ?? 'Aucun disque',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.display(32),
                    ),
                    const SizedBox(height: 2),
                    // Toucher l'artiste ou l'album ouvre sa fiche.
                    Builder(
                      builder: (context) {
                        final t = audio.currentTrack;
                        final link = theme.body(17, color: theme.neonAlt);
                        if (t == null) return Text('', style: link);
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: GestureDetector(
                                onTap: () => Navigator.of(context).push(ArtistScreen.route(t.artist)),
                                child: Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: link),
                              ),
                            ),
                            if (t.albumSleeveId != null) ...[
                              Text(' · ', style: link),
                              Flexible(
                                child: GestureDetector(
                                  onTap: () => Navigator.of(context).push(SleeveScreen.route(t.albumSleeveId!, trackId: t.id)),
                                  child: Text(t.album!, maxLines: 1, overflow: TextOverflow.ellipsis, style: link),
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            StreamBuilder<Duration>(
              stream: audio.positionStream,
              builder: (context, snap) {
                final pos = snap.data ?? Duration.zero;
                final dur = audio.duration ?? Duration.zero;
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
                          Text(formatDuration(Duration(milliseconds: value.round())), style: theme.body(14)),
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
                      icon: Icon(
                        Icons.shuffle_rounded,
                        color: shuffle ? theme.neon : theme.paper.withValues(alpha: 0.6),
                      ),
                      onPressed: () =>
                          audio.setShuffleMode(shuffle ? AudioServiceShuffleMode.none : AudioServiceShuffleMode.all),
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
                          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 14, offset: Offset(0, 6))],
                        ),
                        child: Icon(
                          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          size: 44,
                          color: theme.ink,
                        ),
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
            const SizedBox(height: 4),
            const CastButton(label: true),
          ],
        ),
      ),
    );
  }
}
