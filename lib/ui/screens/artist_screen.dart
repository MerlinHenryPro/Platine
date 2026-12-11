import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/audio_handler.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/mini_player.dart';
import '../widgets/shelf_row.dart';
import '../widgets/sort_bar.dart';
import '../widgets/sticker.dart';
import '../widgets/track_tile.dart';
import 'track_actions.dart';

/// Fiche d'un artiste : ses albums sur l'étagère, puis tous ses titres.
class ArtistScreen extends StatelessWidget {
  final String name;
  const ArtistScreen({super.key, required this.name});

  static Route<void> route(String name) => MaterialPageRoute(builder: (_) => ArtistScreen(name: name));

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final audio = context.read<PlatineAudioHandler>();
    final tracks = sortTracks(lib, 'artistTracks', lib.tracksOfArtist(name), def: 'album');
    final albums = lib.albumsOfArtist(name);
    final singles = tracks.where((t) => t.isLoose).length;

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          bottom: false,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(Icons.arrow_back_rounded, color: theme.paper),
                      onPressed: () => Navigator.pop(context),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: Icon(Icons.more_vert_rounded, color: theme.paper),
                      onPressed: tracks.isEmpty ? null : () => showListActions(context, tracks, label: name),
                    ),
                  ],
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: theme.display(36)),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (albums.isNotEmpty) '${albums.length} album${albums.length > 1 ? 's' : ''}',
                          if (singles > 0) '$singles single${singles > 1 ? 's' : ''}',
                          '${tracks.length} titre${tracks.length > 1 ? 's' : ''}',
                        ].join(' · '),
                        style: theme.body(16, color: theme.neonAlt),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        children: [
                          FilledButton.icon(
                            onPressed: tracks.isEmpty
                                ? null
                                : () => audio.playTracks(tracks, label: name, shuffle: false),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Écouter'),
                          ),
                          OutlinedButton.icon(
                            onPressed: tracks.isEmpty ? null : () => audio.playShuffled(tracks, label: name),
                            icon: const Icon(Icons.shuffle_rounded),
                            label: const Text('Aléatoire'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (albums.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: Sticker('Albums', theme: theme),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ShelfRows(theme: theme, sleeves: albums),
                ),
              ],
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: SortBar(
                    tab: 'artistTracks',
                    def: 'album',
                    count: '${tracks.length} titre${tracks.length > 1 ? 's' : ''}',
                    options: trackSortLabels,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ListPanel(
                  child: Column(
                    children: [
                      for (final (i, t) in tracks.indexed)
                        TrackTile(
                          track: t,
                          actionsContext: TrackContext(artist: name),
                          onTap: () => audio.playTracks(tracks, startIndex: i, label: name),
                        ),
                    ],
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 100)),
            ],
          ),
        ),
      ),
      bottomNavigationBar: const SafeArea(child: MiniPlayer()),
    );
  }
}
