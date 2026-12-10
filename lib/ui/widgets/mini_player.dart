import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/audio_handler.dart';
import '../../theme/platine_theme.dart';
import '../screens/player_screen.dart';
import 'vinyl_disc.dart';

/// Barre « en cours de lecture » en bas des étagères.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final audio = context.read<PlatineAudioHandler>();
    return StreamBuilder<MediaItem?>(
      stream: audio.mediaItem,
      builder: (context, snap) {
        final item = snap.data;
        if (item == null) return const SizedBox.shrink();
        return GestureDetector(
          onTap: () => Navigator.of(context).push(PlayerScreen.route()),
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -200) Navigator.of(context).push(PlayerScreen.route());
          },
          child: Container(
            margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
            decoration: BoxDecoration(
              color: theme.ink,
              border: Border.all(color: theme.neon, width: 2),
              boxShadow: [BoxShadow(color: theme.neon.withValues(alpha: 0.25), blurRadius: 16)],
            ),
            child: Row(
              children: [
                Hero(
                  tag: 'disc',
                  child: VinylDisc(
                    size: 48,
                    theme: theme,
                    title: item.title,
                    coverPath: audio.currentTrack?.coverPath,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.display(20)),
                      Text(item.artist ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: theme.body(14, color: theme.paper.withValues(alpha: 0.7))),
                    ],
                  ),
                ),
                StreamBuilder<PlaybackState>(
                  stream: audio.playbackState,
                  builder: (context, s) {
                    final playing = s.data?.playing ?? false;
                    return IconButton(
                      iconSize: 34,
                      color: theme.neon,
                      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                      onPressed: playing ? audio.pause : audio.play,
                    );
                  },
                ),
                IconButton(
                  color: theme.paper,
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: audio.skipToNext,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
