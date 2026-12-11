import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../services/audio_handler.dart';
import '../../theme/platine_theme.dart';
import '../screens/track_actions.dart';
import 'cover_art.dart';

/// Ligne d'un morceau dans les listes (Titres, artiste, dossier…).
/// Le titre en cours de lecture est en ambre.
class TrackTile extends StatelessWidget {
  final Track track;
  final VoidCallback onTap;
  final bool showAlbum;
  final Widget? leading;
  final Widget? trailing;
  final TrackContext? actionsContext;
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.showAlbum = true,
    this.leading,
    this.trailing,
    this.actionsContext,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final audio = context.read<PlatineAudioHandler>();
    return StreamBuilder<MediaItem?>(
      stream: audio.mediaItem,
      initialData: audio.mediaItem.value,
      builder: (context, snap) {
        final playing = audio.currentTrack?.id == track.id;
        final sub = [track.artist, if (showAlbum && !track.isLoose) track.album!].join(' · ');
        return RowBackdrop(
          child: InkWell(
            onTap: onTap,
            onLongPress: () => showTrackActions(context, track, from: actionsContext),
            onSecondaryTap: () => showTrackActions(context, track, from: actionsContext), // clic droit (PC)
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 7, 2, 7),
              child: Row(
                children: [
                  leading ??
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: CoverArt(path: track.coverPath, title: track.title, theme: theme, size: 46),
                      ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.body(
                            17,
                            color: playing ? theme.neon : theme.paper,
                            weight: playing ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.body(14, color: theme.paper.withValues(alpha: 0.6)),
                        ),
                      ],
                    ),
                  ),
                  if (track.durationMs > 0)
                    Text(
                      formatDuration(track.duration),
                      style: theme.body(13, color: theme.paper.withValues(alpha: 0.5)),
                    ),
                  trailing ??
                      IconButton(
                        icon: Icon(Icons.more_vert_rounded, color: theme.paper.withValues(alpha: 0.7)),
                        onPressed: () => showTrackActions(context, track, from: actionsContext),
                      ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  final s = d.inSeconds % 60;
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Pochette d'une playlist : son emoji sur un carton coloré.
class PlaylistCover extends StatelessWidget {
  final String? emoji;
  final String name;
  final String? coverPath;
  final double size;
  const PlaylistCover({super.key, required this.emoji, required this.name, this.coverPath, required this.size});

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    if (emoji == null || emoji!.isEmpty) {
      return CoverArt(path: coverPath, title: name, theme: theme, size: size);
    }
    final palette = [
      const Color(0xFF8C4E3C),
      const Color(0xFF5F6B50),
      const Color(0xFFA8823F),
      const Color(0xFF5A3D4D),
      const Color(0xFF3F5360),
      const Color(0xFF9C8466),
    ];
    final c = palette[name.hashCode.abs() % palette.length];
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(c, Colors.white, 0.12)!, c, Color.lerp(c, Colors.black, 0.3)!],
        ),
      ),
      alignment: Alignment.center,
      child: Text(emoji!, style: TextStyle(fontSize: size * 0.48)),
    );
  }
}

/// Conteneur des listes, posé directement sur le mur (sans fond).
class ListPanel extends StatelessWidget {
  final Widget child;
  const ListPanel({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: child);
}

/// Voile chaud et translucide derrière une ligne de liste : il défile avec la
/// liste, donc chaque titre reste lisible sur les briques, sans fond noir.
class RowBackdrop extends StatelessWidget {
  final Widget child;
  const RowBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [const Color(0xFF1E1714).withValues(alpha: 0.58), const Color(0xFF1E1714).withValues(alpha: 0.32)],
      ),
    ),
    child: Material(type: MaterialType.transparency, child: child),
  );
}
