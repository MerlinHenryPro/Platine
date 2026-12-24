import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/audio_handler.dart';
import '../../theme/platine_theme.dart';
import '../screens/cast_sheet.dart';
import '../screens/player_screen.dart';
import 'track_tile.dart' show formatDuration;
import 'vinyl_disc.dart';

/// Lecteur toujours visible en bas de l'écran.
/// Sans morceau en cours, il affiche « Rien sur la platine ».
///
/// Écran étroit (téléphone) : pochette, titre, précédent / lecture / suivant,
/// puis une ligne aléatoire, temps, barre de progression, durée, répéter.
/// Écran large (PC) : titre à gauche, commandes et progression au centre,
/// volume et ouverture de la platine à droite.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final audio = context.read<PlatineAudioHandler>();
    return StreamBuilder<MediaItem?>(
      stream: audio.mediaItem,
      initialData: audio.mediaItem.value,
      builder: (context, snap) {
        final item = snap.data;
        void open() => Navigator.of(context).push(PlayerScreen.route());
        final info = _TrackInfo(item: item, audio: audio, theme: theme);
        return GestureDetector(
          onTap: open,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -200) open();
          },
          child: Container(
            margin: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            decoration: BoxDecoration(
              color: const Color(0xFF261D18),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: theme.paper.withValues(alpha: 0.08)),
              boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 16, offset: Offset(0, 6))],
            ),
            child: LayoutBuilder(
              builder: (context, c) {
                final enabled = item != null;
                if (c.maxWidth >= 760) {
                  return Row(
                    children: [
                      Expanded(flex: 3, child: info),
                      Expanded(
                        flex: 4,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _Transport(audio: audio, theme: theme, enabled: enabled, withModes: true),
                            _Progress(audio: audio, theme: theme, enabled: enabled),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            const CastButton(),
                            _Volume(audio: audio, theme: theme),
                            IconButton(
                              tooltip: 'Ouvrir la platine',
                              color: theme.paper.withValues(alpha: 0.8),
                              icon: const Icon(Icons.open_in_full_rounded, size: 20),
                              onPressed: open,
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(child: info),
                        _Transport(audio: audio, theme: theme, enabled: enabled, withModes: false),
                      ],
                    ),
                    Row(
                      children: [
                        _ShuffleButton(audio: audio, theme: theme, compact: true),
                        Expanded(child: _Progress(audio: audio, theme: theme, enabled: enabled)),
                        _RepeatButton(audio: audio, theme: theme, compact: true),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _TrackInfo extends StatelessWidget {
  const _TrackInfo({required this.item, required this.audio, required this.theme});
  final MediaItem? item;
  final PlatineAudioHandler audio;
  final PlatineTheme theme;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        VinylDisc(
          size: 48,
          theme: theme,
          title: item?.title ?? '',
          coverPath: audio.currentTrack?.coverPath,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(item?.title ?? 'Rien sur la platine',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(16, weight: FontWeight.w600)),
              Text(item?.artist ?? 'Choisis un disque ou une cassette',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.body(13, color: theme.paper.withValues(alpha: 0.6))),
            ],
          ),
        ),
      ],
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({required this.audio, required this.theme, required this.enabled, required this.withModes});
  final PlatineAudioHandler audio;
  final PlatineTheme theme;
  final bool enabled;
  final bool withModes;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (withModes) _ShuffleButton(audio: audio, theme: theme),
        IconButton(
          tooltip: 'Précédent',
          color: theme.paper,
          icon: const Icon(Icons.skip_previous_rounded),
          onPressed: enabled ? audio.skipToPrevious : null,
        ),
        StreamBuilder<PlaybackState>(
          stream: audio.playbackState,
          initialData: audio.playbackState.value,
          builder: (context, s) {
            final playing = s.data?.playing ?? false;
            return IconButton(
              tooltip: playing ? 'Pause' : 'Lecture',
              iconSize: 34,
              color: theme.neon,
              icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
              onPressed: enabled ? (playing ? audio.pause : audio.play) : null,
            );
          },
        ),
        IconButton(
          tooltip: 'Suivant',
          color: theme.paper,
          icon: const Icon(Icons.skip_next_rounded),
          onPressed: enabled ? audio.skipToNext : null,
        ),
        if (withModes) _RepeatButton(audio: audio, theme: theme),
      ],
    );
  }
}

class _ShuffleButton extends StatelessWidget {
  const _ShuffleButton({required this.audio, required this.theme, this.compact = false});
  final PlatineAudioHandler audio;
  final PlatineTheme theme;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PlaybackState>(
      stream: audio.playbackState,
      initialData: audio.playbackState.value,
      builder: (context, snap) {
        final on = snap.data?.shuffleMode == AudioServiceShuffleMode.all;
        return IconButton(
          tooltip: on ? 'Aléatoire activé' : 'Aléatoire',
          visualDensity: compact ? VisualDensity.compact : null,
          iconSize: compact ? 20 : 22,
          color: on ? theme.neon : theme.paper.withValues(alpha: 0.55),
          icon: const Icon(Icons.shuffle_rounded),
          onPressed: () =>
              audio.setShuffleMode(on ? AudioServiceShuffleMode.none : AudioServiceShuffleMode.all),
        );
      },
    );
  }
}

class _RepeatButton extends StatelessWidget {
  const _RepeatButton({required this.audio, required this.theme, this.compact = false});
  final PlatineAudioHandler audio;
  final PlatineTheme theme;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PlaybackState>(
      stream: audio.playbackState,
      initialData: audio.playbackState.value,
      builder: (context, snap) {
        final mode = snap.data?.repeatMode ?? AudioServiceRepeatMode.none;
        return IconButton(
          tooltip: switch (mode) {
            AudioServiceRepeatMode.none => 'Répéter',
            AudioServiceRepeatMode.one => 'Répéter ce morceau',
            _ => 'Répéter tout',
          },
          visualDensity: compact ? VisualDensity.compact : null,
          iconSize: compact ? 20 : 22,
          color: mode == AudioServiceRepeatMode.none ? theme.paper.withValues(alpha: 0.55) : theme.neon,
          icon: Icon(mode == AudioServiceRepeatMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded),
          onPressed: () => audio.setRepeatMode(switch (mode) {
            AudioServiceRepeatMode.none => AudioServiceRepeatMode.all,
            AudioServiceRepeatMode.all => AudioServiceRepeatMode.one,
            _ => AudioServiceRepeatMode.none,
          }),
        );
      },
    );
  }
}

/// Temps écoulé, barre de progression déplaçable, durée totale.
class _Progress extends StatefulWidget {
  const _Progress({required this.audio, required this.theme, required this.enabled});
  final PlatineAudioHandler audio;
  final PlatineTheme theme;
  final bool enabled;

  @override
  State<_Progress> createState() => _ProgressState();
}

class _ProgressState extends State<_Progress> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final player = widget.audio;
    final time = theme.body(12, color: theme.paper.withValues(alpha: 0.65));
    return RepaintBoundary(
      child: StreamBuilder<Duration>(
        stream: player.positionStream,
        builder: (context, snap) {
          final dur = player.duration ?? Duration.zero;
          final maxMs = dur.inMilliseconds.toDouble().clamp(1.0, double.infinity);
          final pos = (_drag ?? (snap.data ?? Duration.zero).inMilliseconds.toDouble()).clamp(0.0, maxMs);
          return Row(
            children: [
              SizedBox(
                width: 42,
                child: Text(formatDuration(Duration(milliseconds: pos.round())),
                    textAlign: TextAlign.right, style: time),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                    activeTrackColor: theme.neon,
                    inactiveTrackColor: theme.paper.withValues(alpha: 0.15),
                    thumbColor: theme.neon,
                  ),
                  child: SizedBox(
                    height: 28,
                    child: Slider(
                      value: pos,
                      max: maxMs,
                      onChanged: widget.enabled && dur > Duration.zero ? (v) => setState(() => _drag = v) : null,
                      onChangeEnd: (v) {
                        widget.audio.seek(Duration(milliseconds: v.round()));
                        setState(() => _drag = null);
                      },
                    ),
                  ),
                ),
              ),
              SizedBox(width: 42, child: Text(formatDuration(dur), style: time)),
            ],
          );
        },
      ),
    );
  }
}

/// Volume (PC) : icône qui coupe / rétablit le son, et un petit curseur.
class _Volume extends StatefulWidget {
  const _Volume({required this.audio, required this.theme});
  final PlatineAudioHandler audio;
  final PlatineTheme theme;

  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  double _beforeMute = 1;

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final player = widget.audio;
    return StreamBuilder<double>(
      stream: player.volumeStream,
      initialData: player.volume,
      builder: (context, snap) {
        final v = (snap.data ?? 1).clamp(0.0, 1.0);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: v == 0 ? 'Rétablir le son' : 'Couper le son',
              color: theme.paper.withValues(alpha: 0.8),
              icon: Icon(v == 0
                  ? Icons.volume_off_rounded
                  : v < 0.5
                      ? Icons.volume_down_rounded
                      : Icons.volume_up_rounded),
              onPressed: () {
                if (v == 0) {
                  player.setVolume(_beforeMute == 0 ? 1 : _beforeMute);
                } else {
                  _beforeMute = v;
                  player.setVolume(0);
                }
              },
            ),
            // Hauteur fixe : sans elle, le curseur prend toute la hauteur disponible
            // et le mini-lecteur recouvre l'écran (bug de la version PC du 14/12).
            SizedBox(
              width: 110,
              height: 28,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                  activeTrackColor: theme.paper.withValues(alpha: 0.8),
                  inactiveTrackColor: theme.paper.withValues(alpha: 0.15),
                  thumbColor: theme.paper,
                ),
                child: Slider(value: v, onChanged: player.setVolume),
              ),
            ),
          ],
        );
      },
    );
  }
}
