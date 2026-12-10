import 'dart:math';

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
import '../widgets/sticker.dart';
import '../widgets/wood_shelf.dart';
import 'player_screen.dart';
import 'youtube_screen.dart';
import 'sleeve_screen.dart';

/// Écran principal : le mur de briques, les étagères de pochettes,
/// et le carton de cassettes pour les morceaux hors album.
class ShelfScreen extends StatelessWidget {
  const ShelfScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final width = MediaQuery.sizeOf(context).width;
    final sleeveSize = width < 500 ? (width - 24 - 3 * 14) / 3 : 150.0;
    final perShelf = width < 500 ? 3 : max(1, ((width - 24) / (sleeveSize + 14)).floor());
    final sleeves = lib.sleeves;
    final cassettes = lib.cassettes;

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _Header(theme: theme),
              Expanded(
                child: lib.tracks.isEmpty
                    ? _EmptyShop(theme: theme)
                    : CustomScrollView(
                        slivers: [
                          if (lib.loading)
                            const SliverToBoxAdapter(child: LinearProgressIndicator(minHeight: 3)),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
                              child: Row(
                                children: [
                                  Sticker('VINYLES', theme: theme),
                                  const SizedBox(width: 10),
                                  Text('${sleeves.length} pochettes', style: theme.body(16)),
                                ],
                              ),
                            ),
                          ),
                          SliverList.builder(
                            itemCount: (sleeves.length / perShelf).ceil(),
                            itemBuilder: (context, row) {
                              final slice = sleeves.skip(row * perShelf).take(perShelf).toList();
                              return _Shelf(theme: theme, sleeves: slice, sleeveSize: sleeveSize);
                            },
                          ),
                          if (cassettes.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
                                child: Sticker('CASSETTES EN VRAC', theme: theme, color: theme.neonAlt, angle: 0.03),
                              ),
                            ),
                            SliverToBoxAdapter(child: _CassetteBox(theme: theme, tracks: cassettes)),
                          ],
                          const SliverToBoxAdapter(child: SizedBox(height: 120)),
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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          child: Row(
            children: [
              // Enseigne néon
              Text('PLATINE',
                  style: theme.display(38, color: theme.neon).copyWith(shadows: [
                    Shadow(color: theme.neon, blurRadius: 18),
                    Shadow(color: theme.neon.withValues(alpha: 0.6), blurRadius: 40),
                  ])),
              const SizedBox(width: 8),
              Transform.translate(
                offset: const Offset(0, 4),
                child: Text('records & tapes',
                    style: theme.body(16, color: theme.neonAlt).copyWith(shadows: [Shadow(color: theme.neonAlt, blurRadius: 12)])),
              ),
              const Spacer(),
              PopupMenuButton<String>(
                icon: Icon(Icons.add_box_rounded, color: theme.neon, size: 30),
                color: theme.ink,
                onSelected: (v) async {
                  switch (v) {
                    case 'files':
                      await lib.pickFiles();
                    case 'folder':
                      await lib.pickFolder();
                    case 'youtube':
                      if (context.mounted) await Navigator.of(context).push(YoutubeScreen.route());
                    case 'playlist':
                      if (context.mounted) await askNewPlaylist(context);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'files', child: Text('Ajouter des morceaux')),
                  PopupMenuItem(value: 'folder', child: Text('Ajouter un dossier')),
                  PopupMenuItem(value: 'youtube', child: Text('Télécharger depuis YouTube')),
                  PopupMenuItem(value: 'playlist', child: Text('Nouvelle playlist')),
                ],
              ),
            ],
          ),
        ),
        HazardStripe(theme: theme),
      ],
    );
  }
}

Future<void> askNewPlaylist(BuildContext context) async {
  final ctrl = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Nouvelle playlist'),
      content: TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(hintText: 'Nom')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(c, ctrl.text.trim()), child: const Text('Créer')),
      ],
    ),
  );
  if (name != null && name.isNotEmpty && context.mounted) {
    await context.read<LibraryService>().createPlaylist(name);
  }
}

/// Une étagère : pochettes debout, légèrement penchées, posées sur la planche.
class _Shelf extends StatelessWidget {
  final PlatineTheme theme;
  final List<Sleeve> sleeves;
  final double sleeveSize;
  const _Shelf({required this.theme, required this.sleeves, required this.sleeveSize});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, s) in sleeves.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: _SleeveOnShelf(
                      theme: theme,
                      sleeve: s,
                      size: sleeveSize,
                      tilt: ((s.id.hashCode % 5) - 2) * 0.012 + (i.isEven ? 0.0 : 0.006),
                    ),
                  ),
              ],
            ),
          ),
          WoodPlank(theme: theme),
        ],
      ),
    );
  }
}

class _SleeveOnShelf extends StatelessWidget {
  final PlatineTheme theme;
  final Sleeve sleeve;
  final double size;
  final double tilt;
  const _SleeveOnShelf({required this.theme, required this.sleeve, required this.size, required this.tilt});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).push(SleeveScreen.route(sleeve.id)),
      child: Transform.rotate(
        angle: tilt,
        alignment: Alignment.bottomCenter,
        child: Hero(
          tag: 'sleeve-${sleeve.id}',
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.black, width: 1.5),
              boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 8, offset: Offset(3, 2))],
            ),
            child: Stack(
              children: [
                CoverArt(path: sleeve.coverPath, title: sleeve.title, theme: theme, size: size),
                // Usure du carton sur les bords
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [
                        Colors.white.withValues(alpha: 0.12),
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.25),
                      ], stops: const [0, 0.25, 1]),
                    ),
                  ),
                ),
                if (sleeve.kind == SleeveKind.playlist)
                  Positioned(
                    left: 4,
                    top: 4,
                    child: Sticker('MIX', theme: theme, color: theme.neonAlt, size: 13, angle: -0.12),
                  ),
              ],
            ),
          ),
        ),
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
        color: theme.cardboard,
        border: Border.all(color: Colors.black, width: 2),
        boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 16, offset: Offset(0, 8))],
      ),
      child: Column(
        children: [
          Text('FRAGILE ▲ K7', style: theme.display(18, color: theme.ink.withValues(alpha: 0.5))),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              for (final (i, t) in tracks.indexed)
                GestureDetector(
                  onTap: () async {
                    await audio.playTracks(tracks, startIndex: i);
                    if (context.mounted) Navigator.of(context).push(PlayerScreen.route());
                  },
                  onLongPress: () => showTrackActions(context, t),
                  child: Transform.rotate(
                    angle: ((t.id.hashCode % 7) - 3) * 0.02,
                    child: CassetteTape(title: t.title, artist: t.artist, theme: theme, width: w),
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
            Sticker('FERMÉ POUR INVENTAIRE', theme: theme, size: 26),
            const SizedBox(height: 18),
            Text('Tes étagères sont vides. Ajoute ta musique pour remplir la boutique.',
                textAlign: TextAlign.center, style: theme.body(18)),
            const SizedBox(height: 18),
            WoodPlank(theme: theme),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(onPressed: lib.pickFolder, icon: const Icon(Icons.folder_open), label: const Text('Un dossier')),
                OutlinedButton.icon(onPressed: lib.pickFiles, icon: const Icon(Icons.library_music), label: const Text('Des fichiers')),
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

/// Appui long sur un morceau : l'ajouter à une playlist ou le retirer.
Future<void> showTrackActions(BuildContext context, Track t) async {
  final lib = context.read<LibraryService>();
  await showModalBottomSheet<void>(
    context: context,
    builder: (c) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(title: Text(t.title), subtitle: Text(t.artist)),
          const Divider(),
          for (final p in lib.playlists)
            ListTile(
              leading: const Icon(Icons.playlist_add),
              title: Text('Ajouter à « ${p.name} »'),
              onTap: () {
                lib.addToPlaylist(p, t);
                Navigator.pop(c);
              },
            ),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('Nouvelle playlist…'),
            onTap: () async {
              Navigator.pop(c);
              await askNewPlaylist(context);
              if (lib.playlists.isNotEmpty) await lib.addToPlaylist(lib.playlists.last, t);
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Retirer de la collection'),
            subtitle: const Text('Le fichier n\'est pas supprimé'),
            onTap: () {
              lib.removeTrack(t);
              Navigator.pop(c);
            },
          ),
        ],
      ),
    ),
  );
}
