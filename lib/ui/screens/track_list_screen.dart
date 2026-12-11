import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../services/audio_handler.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/mini_player.dart';
import '../widgets/sort_bar.dart';
import '../widgets/track_tile.dart';
import 'track_actions.dart';

/// Liste simple de titres (un dossier, un genre…).
class TrackListScreen extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Track> Function(LibraryService lib) select;
  const TrackListScreen({super.key, required this.title, this.subtitle, required this.select});

  static Route<void> route(String title, List<Track> Function(LibraryService) select, {String? subtitle}) =>
      MaterialPageRoute(
        builder: (_) => TrackListScreen(title: title, subtitle: subtitle, select: select),
      );

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final tracks = sortTracks(lib, 'groupTracks', select(lib), def: 'album');
    final audio = context.read<PlatineAudioHandler>();
    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back_rounded, color: theme.paper),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.display(26)),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.body(13, color: theme.paper.withValues(alpha: 0.55)),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Aléatoire',
                    icon: Icon(Icons.shuffle_rounded, color: theme.paper),
                    onPressed: tracks.isEmpty ? null : () => audio.playShuffled(tracks, label: title),
                  ),
                  IconButton(
                    icon: Icon(Icons.more_vert_rounded, color: theme.paper),
                    onPressed: tracks.isEmpty ? null : () => showListActions(context, tracks, label: title),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListPanel(
                  child: ListView.builder(
                    padding: const EdgeInsets.only(bottom: 90),
                    itemCount: tracks.length + 1,
                    itemBuilder: (context, i) => i == 0
                        ? SortBar(
                            tab: 'groupTracks',
                            def: 'album',
                            count: '${tracks.length} titre${tracks.length > 1 ? 's' : ''}',
                            options: trackSortLabels,
                          )
                        : TrackTile(
                            track: tracks[i - 1],
                            onTap: () => audio.playTracks(tracks, startIndex: i - 1, label: title),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: const SafeArea(child: MiniPlayer()),
    );
  }
}
