import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/sleeve.dart';
import '../../models/track.dart';
import '../../services/audio_handler.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/cassette.dart';
import '../widgets/cover_art.dart';
import '../widgets/mini_player.dart';
import '../widgets/shelf_row.dart';
import '../widgets/sort_bar.dart';
import '../widgets/sticker.dart';
import '../widgets/track_tile.dart';
import '../widgets/wood_shelf.dart';
import 'artist_screen.dart';
import 'player_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'sleeve_screen.dart';
import 'sync_screen.dart';
import 'track_actions.dart';
import 'track_list_screen.dart';
import 'track_picker_screen.dart';
import 'import_screen.dart';
import 'youtube_screen.dart';

/// Écran principal, organisé en onglets comme Samsung Music :
/// Titres, Albums (les étagères), Artistes, Playlists, Dossiers, Genres.
/// Chaque onglet a son tri (mémorisé) ; la loupe cherche partout.
class ShelfScreen extends StatefulWidget {
  const ShelfScreen({super.key});

  @override
  State<ShelfScreen> createState() => _ShelfScreenState();
}

const _tabs = ['Titres', 'Albums', 'Artistes', 'Playlists', 'Dossiers', 'Genres'];

class _ShelfScreenState extends State<ShelfScreen> with SingleTickerProviderStateMixin {
  late final TabController _tab =
      TabController(
        length: _tabs.length,
        vsync: this,
        initialIndex: (context.read<LibraryService>().pref<int>('tab') ?? 1).clamp(0, _tabs.length - 1),
      )..addListener(() {
        if (!_tab.indexIsChanging) context.read<LibraryService>().setPref('tab', _tab.index);
      });

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _Header(theme: theme),
              if (lib.tracks.isNotEmpty)
                TabBar(
                  controller: _tab,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  dividerColor: Colors.transparent,
                  indicatorColor: theme.neon,
                  indicatorSize: TabBarIndicatorSize.label,
                  labelColor: theme.paper,
                  unselectedLabelColor: theme.paper.withValues(alpha: 0.55),
                  labelStyle: theme.body(17, weight: FontWeight.w700),
                  unselectedLabelStyle: theme.body(17),
                  tabs: [for (final t in _tabs) Tab(text: t)],
                ),
              if (lib.loading) const LinearProgressIndicator(minHeight: 3),
              Expanded(
                child: lib.tracks.isEmpty
                    ? _EmptyShop(theme: theme)
                    : TabBarView(
                        controller: _tab,
                        children: const [
                          _TracksTab(),
                          _AlbumsTab(),
                          _ArtistsTab(),
                          _PlaylistsTab(),
                          _GroupTab(kind: 'folders'),
                          _GroupTab(kind: 'genres'),
                        ],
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

class _Header extends StatelessWidget {
  final PlatineTheme theme;
  const _Header({required this.theme});

  @override
  Widget build(BuildContext context) {
    final lib = context.read<LibraryService>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 2),
      child: Row(
        children: [
          Expanded(
            child: Text('Ma collection', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.display(30)),
          ),
          IconButton(
            tooltip: 'Rechercher',
            icon: Icon(Icons.search_rounded, color: theme.paper),
            onPressed: () => Navigator.of(context).push(SearchScreen.route()),
          ),
          IconButton(
            tooltip: 'Synchro PC/mobile',
            icon: Icon(Icons.sync_alt_rounded, color: theme.paper),
            onPressed: () => Navigator.of(context).push(SyncScreen.route()),
          ),
          SettingsButton(color: theme.paper),
          PopupMenuButton<String>(
            icon: Icon(Icons.add_rounded, color: theme.paper, size: 28),
            color: const Color(0xFF2A201B),
            onSelected: (v) async {
              switch (v) {
                case 'files':
                  await lib.pickFiles();
                case 'folder':
                  await lib.pickFolder();
                case 'youtube':
                  if (context.mounted) await Navigator.of(context).push(YoutubeScreen.route());
                case 'import':
                  if (context.mounted) await Navigator.of(context).push(ImportScreen.route());
                case 'playlist':
                  if (context.mounted) await askPlaylist(context);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'files', child: Text('Ajouter des morceaux')),
              PopupMenuItem(value: 'folder', child: Text('Ajouter un dossier')),
              PopupMenuItem(value: 'youtube', child: Text('Télécharger depuis YouTube')),
              PopupMenuItem(value: 'import', child: Text('Importer des playlists (YouTube, Spotify…)')),
              PopupMenuItem(value: 'playlist', child: Text('Nouvelle playlist')),
            ],
          ),
        ],
      ),
    );
  }
}

String _plural(int n, String word) => '$n $word${n > 1 ? 's' : ''}';

// ---------- Onglets ----------

class _TracksTab extends StatelessWidget {
  const _TracksTab();

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final audio = context.read<PlatineAudioHandler>();
    final tracks = sortTracks(lib, 'tracks', lib.tracks);
    final width = MediaQuery.sizeOf(context).width;
    final cols = width < 500 ? 2 : (width / 190).floor().clamp(3, 10);
    final cassetteW = (width - 24 - (cols - 1) * 12) / cols;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: SortBar(
            tab: 'tracks',
            def: 'title',
            count: _plural(tracks.length, 'titre'),
            options: trackSortLabels,
            action: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: theme.neon),
              onPressed: () => audio.playShuffled(tracks, label: 'Tous les titres'),
              icon: const Icon(Icons.shuffle_rounded),
              label: const Text('Lecture aléatoire'),
            ),
          ),
        ),
        // Les titres en cassettes, la pochette collée sur l'étiquette.
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 110),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 14,
              crossAxisSpacing: 12,
              childAspectRatio: 1 / 0.63,
            ),
            itemCount: tracks.length,
            itemBuilder: (context, i) {
              final t = tracks[i];
              return GestureDetector(
                onTap: () => audio.playTracks(tracks, startIndex: i, label: 'Tous les titres'),
                onLongPress: () => showTrackActions(context, t),
                onSecondaryTap: () => showTrackActions(context, t), // clic droit (PC)
                child: Stack(
                  children: [
                    CassetteTape(
                      title: t.title,
                      artist: t.artist,
                      coverPath: t.coverPath,
                      theme: theme,
                      width: cassetteW,
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Options',
                        icon: Icon(Icons.more_vert_rounded, size: 20, color: theme.ink.withValues(alpha: 0.7)),
                        onPressed: () => showTrackActions(context, t),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AlbumsTab extends StatelessWidget {
  const _AlbumsTab();

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final albums = SortSpec.of(lib, 'albums', 'artist').apply<Sleeve>(lib.albums, albumSortKeys);
    final cassettes = lib.cassettes;
    final (size, per) = shelfLayout(MediaQuery.sizeOf(context).width);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: SortBar(
            tab: 'albums',
            def: 'artist',
            count: [
              _plural(albums.length, 'album'),
              if (cassettes.isNotEmpty) _plural(cassettes.length, 'single'),
            ].join(' · '),
            options: albumSortLabels,
          ),
        ),
        SliverList.builder(
          itemCount: (albums.length / per).ceil(),
          itemBuilder: (context, row) =>
              ShelfRow(theme: theme, sleeves: albums.skip(row * per).take(per).toList(), sleeveSize: size),
        ),
        if (cassettes.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
              child: Sticker('Singles', theme: theme),
            ),
          ),
          SliverToBoxAdapter(
            child: _CassetteBox(theme: theme, tracks: cassettes),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 120)),
      ],
    );
  }
}

class _ArtistsTab extends StatelessWidget {
  const _ArtistsTab();

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final groups = lib.artists;
    final albumCount = <String, int>{
      for (final e in groups.entries) e.key: e.value.where((t) => !t.isLoose).map((t) => t.album).toSet().length,
    };
    final names = SortSpec.of(lib, 'artists', 'name').apply<String>(groups.keys.toList(), {
      'name': (a) => normSort(a),
      'count': (a) => groups[a]!.length,
      'albums': (a) => albumCount[a]!,
    });
    return ListPanel(
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 90),
        itemCount: names.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return SortBar(
              tab: 'artists',
              def: 'name',
              count: _plural(names.length, 'artiste'),
              options: const {'name': 'Nom', 'count': 'Nombre de titres', 'albums': 'Nombre d\'albums'},
            );
          }
          final a = names[i - 1];
          final tracks = groups[a]!;
          final cover = tracks.map((t) => t.coverPath).whereType<String>().firstOrNull;
          return RowBackdrop(
            child: GestureDetector(
              onSecondaryTap: () => showListActions(context, lib.tracksOfArtist(a), label: a), // clic droit (PC)
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                leading: ClipOval(
                  child: CoverArt(path: cover, title: a, theme: theme, size: 46),
                ),
                title: Text(a, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(17)),
                subtitle: Text(
                  [
                    if (albumCount[a]! > 0) _plural(albumCount[a]!, 'album'),
                    _plural(tracks.length, 'titre'),
                  ].join(' · '),
                  style: theme.body(14, color: theme.paper.withValues(alpha: 0.6)),
                ),
                onTap: () => Navigator.of(context).push(ArtistScreen.route(a)),
                onLongPress: () => showListActions(context, lib.tracksOfArtist(a), label: a),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PlaylistsTab extends StatelessWidget {
  const _PlaylistsTab();

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final lists = SortSpec.of(lib, 'playlists', 'created').apply<Playlist>(lib.playlists.toList(), {
      'name': (p) => normSort(p.name),
      'created': (p) => p.createdAt,
      'count': (p) => p.trackIds.length,
    });
    return ListPanel(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 90),
        children: [
          SortBar(
            tab: 'playlists',
            def: 'created',
            count: _plural(lists.length, 'playlist'),
            options: const {'created': 'Date de création', 'name': 'Nom', 'count': 'Nombre de titres'},
          ),
          RowBackdrop(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              leading: Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: theme.paper.withValues(alpha: 0.3)),
                ),
                child: Icon(Icons.add_rounded, color: theme.neon, size: 30),
              ),
              title: Text('Nouvelle playlist', style: theme.body(17)),
              onTap: () => askPlaylist(context),
            ),
          ),
          for (final p in lists)
            RowBackdrop(
              child: ListTile(
                contentPadding: const EdgeInsets.fromLTRB(14, 0, 0, 0),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: PlaylistCover(
                    emoji: p.emoji,
                    name: p.name,
                    size: 52,
                    coverPath: lib.playlistTracks(p).firstOrNull?.coverPath,
                  ),
                ),
                title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(17)),
                subtitle: Text(
                  _plural(p.trackIds.length, 'titre'),
                  style: theme.body(14, color: theme.paper.withValues(alpha: 0.6)),
                ),
                onTap: () => Navigator.of(context).push(SleeveScreen.route('playlist:${p.id}')),
                trailing: PopupMenuButton<String>(
                  color: const Color(0xFF2A201B),
                  icon: Icon(Icons.more_vert_rounded, color: theme.paper.withValues(alpha: 0.7)),
                  onSelected: (v) async {
                    final tracks = lib.playlistTracks(p);
                    final audio = context.read<PlatineAudioHandler>();
                    switch (v) {
                      case 'add':
                        await pickTracksFor(context, p);
                      case 'shuffle':
                        await audio.playShuffled(tracks, label: p.name);
                      case 'queue':
                        await addToUpNext(context, tracks);
                      case 'edit':
                        await askPlaylist(context, existing: p);
                      case 'delete':
                        await lib.deletePlaylist(p.id);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'add', child: Text('Ajouter des titres')),
                    PopupMenuItem(value: 'shuffle', child: Text('Lecture aléatoire')),
                    PopupMenuItem(value: 'queue', child: Text('Ajouter à la file d\'attente')),
                    PopupMenuItem(value: 'edit', child: Text('Renommer / changer l\'emoji')),
                    PopupMenuItem(value: 'delete', child: Text('Supprimer')),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Dossiers ou genres : des groupes de titres.
class _GroupTab extends StatelessWidget {
  final String kind; // 'folders' | 'genres'
  const _GroupTab({required this.kind});

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final folders = kind == 'folders';
    final groups = folders ? lib.folders : lib.genres;
    String label(String k) => folders ? k.split(RegExp(r'[/\\]')).last : k;
    final keys = SortSpec.of(
      lib,
      kind,
      'name',
    ).apply<String>(groups.keys.toList(), {'name': (k) => normSort(label(k)), 'count': (k) => groups[k]!.length});
    return ListPanel(
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 90),
        itemCount: keys.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return SortBar(
              tab: kind,
              def: 'name',
              count: _plural(keys.length, folders ? 'dossier' : 'genre'),
              options: const {'name': 'Nom', 'count': 'Nombre de titres'},
            );
          }
          final k = keys[i - 1];
          return RowBackdrop(
            child: GestureDetector(
              onSecondaryTap: () => showListActions(context, groups[k]!, label: label(k)), // clic droit (PC)
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                leading: Icon(folders ? Icons.folder_rounded : Icons.local_offer_rounded, color: theme.neon, size: 34),
                title: Text(label(k), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(17)),
                subtitle: Text(
                  folders ? '${_plural(groups[k]!.length, 'titre')} · $k' : _plural(groups[k]!.length, 'titre'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.body(13, color: theme.paper.withValues(alpha: 0.6)),
                ),
                onTap: () => Navigator.of(context).push(
                  TrackListScreen.route(
                    label(k),
                    (l) => (folders ? l.folders : l.genres)[k] ?? const [],
                    subtitle: folders ? k : null,
                  ),
                ),
                onLongPress: () => showListActions(context, groups[k]!, label: label(k)),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Le carton à cassettes.
class _CassetteBox extends StatelessWidget {
  final PlatineTheme theme;
  final List<Track> tracks;
  const _CassetteBox({required this.theme, required this.tracks});

  @override
  Widget build(BuildContext context) {
    final audio = context.read<PlatineAudioHandler>();
    final w = MediaQuery.sizeOf(context).width < 500 ? 108.0 : 140.0;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(theme.cardboard, Colors.white, 0.08)!,
            theme.cardboard,
            Color.lerp(theme.cardboard, Colors.black, 0.2)!,
          ],
        ),
        borderRadius: BorderRadius.circular(4),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 18, offset: Offset(0, 8))],
      ),
      child: Column(
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              for (final (i, t) in tracks.indexed)
                GestureDetector(
                  onTap: () async {
                    await audio.playTracks(tracks, startIndex: i, label: 'Singles');
                    if (context.mounted) Navigator.of(context).push(PlayerScreen.route());
                  },
                  onLongPress: () => showTrackActions(context, t),
                  onSecondaryTap: () => showTrackActions(context, t), // clic droit (PC)
                  child: Transform.rotate(
                    angle: ((t.id.hashCode % 7) - 3) * 0.02,
                    child: CassetteTape(
                      title: t.title,
                      artist: t.artist,
                      coverPath: t.coverPath,
                      theme: theme,
                      width: w,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EmptyShop extends StatelessWidget {
  final PlatineTheme theme;
  const _EmptyShop({required this.theme});

  @override
  Widget build(BuildContext context) {
    final lib = context.read<LibraryService>();
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Les étagères sont vides', textAlign: TextAlign.center, style: theme.display(30)),
            const SizedBox(height: 18),
            Text('Ajoute ta musique pour remplir la collection.', textAlign: TextAlign.center, style: theme.body(18)),
            const SizedBox(height: 18),
            WoodPlank(theme: theme),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: lib.pickFolder,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Un dossier'),
                ),
                OutlinedButton.icon(
                  onPressed: lib.pickFiles,
                  icon: const Icon(Icons.library_music),
                  label: const Text('Des fichiers'),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(YoutubeScreen.route()),
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Depuis YouTube'),
                ),
              ],
            ),
            if (lib.lastError != null) ...[
              const SizedBox(height: 12),
              Text(lib.lastError!, style: theme.body(14, color: Colors.redAccent)),
            ],
          ],
        ),
      ),
    );
  }
}
