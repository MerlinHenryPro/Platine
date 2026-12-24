import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../services/audio_handler.dart';
import '../../theme/platine_theme.dart';
import '../screens/player_screen.dart';
import '../screens/track_actions.dart';
import 'alpha_index.dart';
import 'cassette.dart';

/// Sur téléphone, l'appui long ouvre les options : pas de bouton « ⋮ ».
final bool _isMobile = Platform.isAndroid || Platform.isIOS;

/// Hauteur d'une case du rack (tranche + jeu).
const double rackSlotHeight = 46;

/// Le rack à cassettes : les titres rangés sur la tranche. Un appui sort la
/// cassette du rack, la montre de face puis la glisse dans le lecteur.
class CassetteRack extends StatefulWidget {
  final List<Track> tracks;
  final String label;

  /// Nom utilisé pour l'index alphabétique (null : pas d'index pour ce tri).
  final String? Function(Track)? alphaName;
  const CassetteRack({super.key, required this.tracks, required this.label, this.alphaName});

  @override
  State<CassetteRack> createState() => _CassetteRackState();
}

class _CassetteRackState extends State<CassetteRack> {
  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{};

  /// Cassette sortie du rack (sa case reste vide pendant l'animation).
  final _pulled = ValueNotifier<String?>(null);

  @override
  void dispose() {
    _scroll.dispose();
    _pulled.dispose();
    super.dispose();
  }

  int _cols(double width) => width < 640 ? 1 : max(2, (width / 420).floor());

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final tracks = widget.tracks;
    final name = widget.alphaName;
    return LayoutBuilder(
      builder: (context, c) {
        final cols = _cols(c.maxWidth);
        return AlphaScroll(
          controller: _scroll,
          positions: name == null ? null : alphaPositions<Track>(tracks, name),
          onJump: (i) {
            if (!_scroll.hasClients) return;
            final target = (i ~/ cols) * rackSlotHeight;
            _scroll.jumpTo(min(target, _scroll.position.maxScrollExtent));
          },
          child: Scrollbar(
            controller: _scroll,
            child: GridView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 110),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisExtent: rackSlotHeight,
                crossAxisSpacing: 14,
              ),
              itemCount: tracks.length,
              itemBuilder: (context, i) {
                final t = tracks[i];
                final key = _keys.putIfAbsent(t.id, GlobalKey.new);
                return _RackSlot(
                  theme: theme,
                  first: i < cols,
                  child: ValueListenableBuilder<String?>(
                    valueListenable: _pulled,
                    builder: (context, pulled, child) => Opacity(opacity: pulled == t.id ? 0 : 1, child: child),
                    child: GestureDetector(
                      onTap: () => _play(context, i, key),
                      onLongPress: () => showTrackActions(context, t),
                      onSecondaryTap: () => showTrackActions(context, t), // clic droit (PC)
                      child: CassetteSpine(
                        key: key,
                        title: t.title,
                        artist: t.artist,
                        coverPath: t.coverPath,
                        theme: theme,
                        height: rackSlotHeight - 8,
                        trailing: _isMobile
                            ? null
                            : IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                tooltip: 'Options',
                                icon: const Icon(Icons.more_vert_rounded, size: 18, color: Colors.white70),
                                onPressed: () => showTrackActions(context, t),
                              ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _play(BuildContext context, int index, GlobalKey key) async {
    if (_pulled.value != null) return;
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    final audio = context.read<PlatineAudioHandler>();
    final tracks = List.of(widget.tracks);
    if (box == null || !box.hasSize) {
      await audio.playTracks(tracks, startIndex: index, label: widget.label);
      return;
    }
    _pulled.value = tracks[index].id;
    await playCassetteFromRack(
      context,
      track: tracks[index],
      from: box.localToGlobal(Offset.zero) & box.size,
      onInsert: () => audio.playTracks(tracks, startIndex: index, label: widget.label),
    );
    if (mounted) _pulled.value = null;
  }
}

/// Une case du rack : montants en bois de chaque côté, fond sombre, rainure.
class _RackSlot extends StatelessWidget {
  final PlatineTheme theme;
  final bool first;
  final Widget child;
  const _RackSlot({required this.theme, required this.first, required this.child});

  @override
  Widget build(BuildContext context) {
    final wood = theme.wood;
    final side = BorderSide(color: wood, width: 6);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF14100E).withValues(alpha: 0.82),
        border: Border(
          left: side,
          right: side,
          top: first ? side : BorderSide.none,
          bottom: BorderSide(color: Color.lerp(wood, Colors.black, 0.45)!, width: 2),
        ),
      ),
      child: Padding(padding: const EdgeInsets.fromLTRB(4, 3, 4, 3), child: child),
    );
  }
}

/// Animation : la tranche sort du rack, la cassette pivote pour se montrer de
/// face au centre de l'écran, puis descend dans le lecteur qui s'ouvre.
/// [onInsert] lance la lecture au moment où la cassette entre dans le lecteur.
Future<void> playCassetteFromRack(
  BuildContext context, {
  required Track track,
  required Rect from,
  required Future<void> Function() onInsert,
}) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  final navigator = Navigator.of(context, rootNavigator: true);
  final theme = context.read<PlatineTheme>();
  final controller = AnimationController(vsync: navigator, duration: const Duration(milliseconds: 1500));
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => CassettePullOut(animation: controller, track: track, from: from, theme: theme),
  );
  overlay.insert(entry);
  try {
    // Sortie du rack puis présentation de face.
    await controller.animateTo(0.72);
    // Dans le lecteur : on ouvre l'écran de lecture (cassette) sous l'animation.
    final playing = onInsert();
    entry.remove();
    navigator.push(PlayerScreen.route(cassette: true, fade: true));
    overlay.insert(entry);
    await controller.animateTo(1);
    await playing;
  } finally {
    if (entry.mounted) entry.remove();
    entry.dispose();
    controller.dispose();
  }
}

@visibleForTesting
class CassettePullOut extends StatelessWidget {
  final Animation<double> animation;
  final Track track;
  final Rect from;
  final PlatineTheme theme;
  const CassettePullOut({required this.animation, required this.track, required this.from, required this.theme});

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final faceW = min(screen.width * 0.78, 360.0);
    final faceH = faceW * 0.63;
    final spine = CassetteSpine(
      title: track.title,
      artist: track.artist,
      coverPath: track.coverPath,
      theme: theme,
      height: from.height,
    );
    final face = CassetteTape(
      title: track.title,
      artist: track.artist,
      coverPath: track.coverPath,
      theme: theme,
      width: faceW,
    );
    final wide = screen.width > screen.height * 1.1;
    // Où se trouve la trappe du lecteur sur l'écran de lecture.
    final deckCenter = wide
        ? Offset(screen.width * 0.27, screen.height * 0.5)
        : Offset(screen.width / 2, screen.height * 0.3);

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final t = animation.value;
          double phase(double a, double b, [Curve curve = Curves.easeInOut]) =>
              curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));
          final pull = phase(0, 0.22, Curves.easeOut); // sort du rack
          final turn = phase(0.22, 0.55); // vient au centre et pivote
          final drop = phase(0.72, 1, Curves.easeInCubic); // entre dans le lecteur

          final pulledCenter = from.center + Offset(from.width * 0.18 * pull, -from.height * 0.6 * pull);
          final screenCenter = Offset(screen.width / 2, screen.height * 0.42);
          var center = Offset.lerp(pulledCenter, screenCenter, turn)!;
          center = Offset.lerp(center, deckCenter, drop)!;

          final angle = turn * pi; // 0 → tranche, π → face
          final showFace = angle > pi / 2;
          // Échelle : la tranche grandit vers la largeur de la face.
          final grow = 1 + (faceW / from.width - 1) * turn;
          final shrink = 1 - 0.15 * drop;
          final Widget card;
          if (showFace) {
            final s = (from.width / faceW) + (1 - from.width / faceW) * turn;
            card = Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..rotateX(angle - pi)
                ..scaleByDouble(s * shrink, s * shrink, 1, 1),
              child: SizedBox(width: faceW, height: faceH, child: face),
            );
          } else {
            card = Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..rotateX(angle)
                ..scaleByDouble(grow, grow, 1, 1),
              child: SizedBox(width: from.width, height: from.height, child: spine),
            );
          }
          final w = showFace ? faceW : from.width;
          final h = showFace ? faceH : from.height;
          final dim = 0.55 * (pull * 0.4 + turn * 0.6) * (1 - drop);
          return Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(color: Colors.black.withValues(alpha: dim)),
              ),
              Positioned(
                left: center.dx - w / 2,
                top: center.dy - h / 2,
                width: w,
                height: h,
                child: Opacity(opacity: 1 - phase(0.9, 1), child: card),
              ),
            ],
          );
        },
      ),
    );
  }
}
