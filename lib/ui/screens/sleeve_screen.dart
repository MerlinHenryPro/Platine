import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/sleeve.dart';
import '../../services/audio_handler.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/cover_art.dart';
import '../widgets/mini_player.dart';
import '../widgets/vinyl_disc.dart';
import '../widgets/track_tile.dart';
import 'artist_screen.dart';
import 'metadata_screen.dart';
import 'player_screen.dart';
import '../widgets/sort_bar.dart';
import 'track_actions.dart';
import 'track_picker_screen.dart';

/// Pochette ouverte : le disque sort de la pochette, puis la liste des morceaux,
/// chacun sous forme de petit vinyle avec son étiquette.
class SleeveScreen extends StatefulWidget {
  final String sleeveId;
  /// Morceau d'origine : permet de retrouver l'album même si ses infos ont changé.
  final String? trackId;
  const SleeveScreen({super.key, required this.sleeveId, this.trackId});

  static Route<void> route(String id, {String? trackId}) => PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 450),
        pageBuilder: (_, _, _) => SleeveScreen(sleeveId: id, trackId: trackId),
        transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
      );

  @override
  State<SleeveScreen> createState() => _SleeveScreenState();
}

class _SleeveScreenState extends State<SleeveScreen> with SingleTickerProviderStateMixin {
  // Le disque ne sort qu'une fois la pochette arrivée au centre (fin de la transition).
  late final AnimationController _slide =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  Animation<double>? _routeAnim;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final anim = ModalRoute.of(context)?.animation;
    if (anim == _routeAnim) return;
    _routeAnim?.removeStatusListener(_onRouteStatus);
    _routeAnim = anim;
    if (anim == null || anim.status == AnimationStatus.completed) {
      _startRoll();
    } else {
      anim.addStatusListener(_onRouteStatus);
    }
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _startRoll();
  }

  void _startRoll() {
    Future.delayed(const Duration(milliseconds: 120), () {
      if (mounted && !_slide.isAnimating && _slide.value == 0) _slide.forward();
    });
  }

  // L'id d'un album dépend de son nom et de son artiste : après une modification
  // des infos (ou un remplissage auto), on le retrouve grâce à ses morceaux.
  late String _sleeveId = widget.sleeveId;
  late List<String> _trackIds = [?widget.trackId];

  Sleeve? _resolve(LibraryService lib) {
    final direct = lib.sleeveById(_sleeveId);
    if (direct != null) return direct;
    if (_trackIds.isEmpty) return null;
    final wanted = _trackIds.toSet();
    Sleeve? best;
    var bestCount = 0;
    for (final s in lib.sleeves) {
      if (s.kind != SleeveKind.album) continue;
      final n = s.tracks.where((t) => wanted.contains(t.id)).length;
      if (n > bestCount) {
        best = s;
        bestCount = n;
      }
    }
    return best;
  }

  @override
  void dispose() {
    _routeAnim?.removeStatusListener(_onRouteStatus);
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final audio = context.read<PlatineAudioHandler>();
    final sleeve = _resolve(lib);
    if (sleeve == null) {
      // Plus d'album (ex. tous ses morceaux sont devenus des cassettes) : retour à l'étagère.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
      });
      return Scaffold(
        body: Center(
          child: TextButton.icon(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded),
            label: const Text('Retour'),
          ),
        ),
      );
    }
    _sleeveId = sleeve.id;
    _trackIds = [for (final t in sleeve.tracks) t.id];
    final playlist = playlistOfSleeve(lib, sleeve);
    // Playlist : ordre perso (réordonnable) ou tri choisi.
    final tracks = playlist == null ? sleeve.tracks : sortTracks(lib, 'playlistTracks', sleeve.tracks, def: 'custom');
    final customOrder =
        playlist != null &&
        (lib.pref<String>('sort.playlistTracks') ?? 'custom') == 'custom' &&
        lib.pref<bool>('desc.playlistTracks') != true;
    final width = MediaQuery.sizeOf(context).width;
    final cover = (width * 0.55).clamp(160.0, 280.0);

    Future<void> playFrom(int i) async {
      if (tracks.isEmpty) return;
      await audio.playTracks(tracks, startIndex: i, label: sleeve.title);
      if (context.mounted) Navigator.of(context).push(PlayerScreen.route());
    }

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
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
                    if (sleeve.kind == SleeveKind.album)
                      IconButton(
                        tooltip: 'Modifier les infos de l\'album',
                        icon: Icon(Icons.edit_note_rounded, color: theme.paper),
                        onPressed: () async {
                          await Navigator.of(context).push(MetadataScreen.route(sleeve.tracks));
                        },
                      ),
                    if (playlist != null) ...[
                      IconButton(
                        tooltip: 'Ajouter des titres',
                        icon: Icon(Icons.playlist_add_rounded, color: theme.paper),
                        onPressed: () => pickTracksFor(context, playlist),
                      ),
                      IconButton(
                        tooltip: 'Renommer / changer l\'emoji',
                        icon: Icon(Icons.edit_rounded, color: theme.paper),
                        onPressed: () => askPlaylist(context, existing: playlist),
                      ),
                      IconButton(
                        tooltip: 'Supprimer la playlist',
                        icon: Icon(Icons.delete_outline, color: theme.paper),
                        onPressed: () async {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (c) => AlertDialog(
                              title: Text('Supprimer « ${playlist.name} » ?'),
                              content: const Text('Les morceaux restent dans ta collection.'),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
                                FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Supprimer')),
                              ],
                            ),
                          );
                          if (ok == true) {
                            await lib.deletePlaylist(playlist.id);
                            if (context.mounted) Navigator.pop(context);
                          }
                        },
                      ),
                    ],
                    IconButton(
                      icon: Icon(Icons.more_vert_rounded, color: theme.paper),
                      onPressed: sleeve.tracks.isEmpty && playlist == null
                          ? null
                          : () => showListActions(
                              context,
                              tracks,
                              label: sleeve.title,
                              onAddTracks: playlist == null ? null : () => pickTracksFor(context, playlist),
                            ),
                    ),
                  ],
                ),
              ),
              // Pochette + disque qui glisse hors de la pochette
              SliverToBoxAdapter(
                child: SizedBox(
                  height: cover + 20,
                  child: AnimatedBuilder(
                    animation: _slide,
                    builder: (context, _) {
                      // Le disque glisse hors de la pochette en roulant :
                      // angle = distance parcourue / rayon.
                      final t = Curves.easeOutCubic.transform(_slide.value);
                      final sleeveShift = -cover * 0.22 * Curves.easeOut.transform((_slide.value * 1.6).clamp(0.0, 1.0));
                      final travel = cover * 0.6 * t;
                      final discX = sleeveShift + travel;
                      final radius = cover * 0.95 / 2;
                      return Stack(
                        alignment: Alignment.center,
                        children: [
                          Transform.translate(
                            offset: Offset(discX, 0),
                            child: Transform.rotate(
                              angle: travel / radius,
                              child: _slide.value == 0
                                  ? SizedBox.square(dimension: cover * 0.95)
                                  : VinylDisc(
                                size: cover * 0.95,
                                theme: theme,
                                title: sleeve.title,
                                coverPath: sleeve.coverPath,
                              ),
                            ),
                          ),
                          Transform.translate(
                            offset: Offset(sleeveShift, 0),
                            child: Hero(
                              tag: 'sleeve-${sleeve.id}',
                              child: Container(
                                decoration: const BoxDecoration(
                                  boxShadow: [BoxShadow(color: Colors.black, blurRadius: 18, offset: Offset(6, 6))],
                                ),
                                child: playlist != null
                                    ? PlaylistCover(
                                        emoji: playlist.emoji,
                                        name: playlist.name,
                                        coverPath: sleeve.coverPath,
                                        size: cover,
                                      )
                                    : CoverArt(path: sleeve.coverPath, title: sleeve.title, theme: theme, size: cover),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(sleeve.title, style: theme.display(34)),
                      const SizedBox(height: 4),
                      if (playlist != null)
                        Text(
                          sleeve.tracks.isEmpty
                              ? 'Vide pour l\'instant'
                              : '${sleeve.tracks.length} titres · ${formatDuration(sleeve.duration)}',
                          style: theme.body(16, color: theme.neonAlt),
                        )
                      else
                        GestureDetector(
                          onTap: () => Navigator.of(context).push(ArtistScreen.route(sleeve.subtitle)),
                          child: Text(
                            [sleeve.subtitle, if (sleeve.year != null) '${sleeve.year}'].join(' · '),
                            style: theme
                                .body(18, color: theme.neonAlt)
                                .copyWith(
                                  decoration: TextDecoration.underline,
                                  decorationColor: theme.neonAlt.withValues(alpha: 0.4),
                                ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: sleeve.tracks.isEmpty
                                ? null
                                : () => audio.playTracks(tracks, label: sleeve.title, shuffle: false),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Écouter'),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            onPressed: sleeve.tracks.isEmpty
                                ? null
                                : () => audio.playShuffled(tracks, label: sleeve.title),
                            icon: const Icon(Icons.shuffle_rounded),
                            label: const Text('Aléatoire'),
                          ),
                          if (playlist != null) ...[
                            const SizedBox(width: 10),
                            OutlinedButton.icon(
                              onPressed: () => pickTracksFor(context, playlist),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Ajouter des titres'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (playlist != null)
                SliverToBoxAdapter(
                  child: SortBar(
                    tab: 'playlistTracks',
                    def: 'custom',
                    count: customOrder ? 'Glisse ≡ pour réordonner' : '',
                    options: const {'custom': 'Ordre de la playlist', ...trackSortLabels},
                  ),
                ),
              if (playlist != null)
                // Playlist : on réordonne en glissant la poignée (en ordre perso).
                SliverReorderableList(
                  itemCount: tracks.length,
                  onReorderItem: (from, to) => lib.movePlaylistTrack(playlist, from, to),
                  itemBuilder: (context, i) {
                    final t = tracks[i];
                    return Material(
                      key: ValueKey(t.id),
                      type: MaterialType.transparency,
                      child: TrackTile(
                        track: t,
                        actionsContext: TrackContext(playlist: playlist),
                        onTap: () => playFrom(i),
                        trailing: !customOrder
                            ? null
                            : ReorderableDragStartListener(
                                index: i,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  child: Icon(Icons.drag_handle_rounded, color: theme.paper.withValues(alpha: 0.6)),
                                ),
                              ),
                      ),
                    );
                  },
                )
              else
                SliverList.builder(
                  itemCount: sleeve.tracks.length,
                  itemBuilder: (context, i) {
                    final t = sleeve.tracks[i];
                    return InkWell(
                      onTap: () => playFrom(i),
                      onLongPress: () => showTrackActions(context, t, from: TrackContext(albumId: sleeve.id)),
                      onSecondaryTap: () => showTrackActions(context, t, from: TrackContext(albumId: sleeve.id)),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 0, 6),
                        child: Row(
                          children: [
                            VinylDisc(size: 52, theme: theme, title: t.title, coverPath: t.coverPath, angle: i * 0.7),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 26,
                              child: Text('${t.trackNumber ?? i + 1}', style: theme.display(20, color: theme.neon)),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(18)),
                                  Text(
                                    t.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.body(14, color: theme.paper.withValues(alpha: 0.6)),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              t.durationMs > 0 ? formatDuration(t.duration) : '',
                              style: theme.body(14, color: theme.paper.withValues(alpha: 0.6)),
                            ),
                            IconButton(
                              icon: Icon(Icons.more_vert_rounded, color: theme.paper.withValues(alpha: 0.7)),
                              onPressed: () => showTrackActions(context, t, from: TrackContext(albumId: sleeve.id)),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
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
