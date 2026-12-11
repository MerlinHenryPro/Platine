import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/audio_handler.dart';
import '../../theme/platine_theme.dart';
import '../screens/player_screen.dart';
import 'vinyl_disc.dart';

/// Lecteur toujours visible en bas de l'écran.
/// Sans morceau en cours, il affiche « Rien sur la platine ».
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
        return GestureDetector(
          onTap: open,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -200) open();
          },
          child: Container(
            margin: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
            decoration: BoxDecoration(
              color: const Color(0xFF261D18),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: theme.paper.withValues(alpha: 0.08)),
              boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 16, offset: Offset(0, 6))],
            ),
            child: Row(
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
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(17, weight: FontWeight.w600)),
                      Text(item?.artist ?? 'Choisis un disque ou une cassette',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.body(14, color: theme.paper.withValues(alpha: 0.6))),
                    ],
                  ),
                ),
                StreamBuilder<PlaybackState>(
                  stream: audio.playbackState,
                  initialData: audio.playbackState.value,
                  builder: (context, s) {
                    final playing = s.data?.playing ?? false;
                    return IconButton(
                      iconSize: 34,
                      color: theme.neon,
                      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                      onPressed: item == null ? null : (playing ? audio.pause : audio.play),
                    );
                  },
                ),
                IconButton(
                  color: theme.paper,
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: item == null ? null : audio.skipToNext,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
