import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/sleeve.dart';
import '../../models/track.dart';
import '../../services/audio_handler.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/cover_art.dart';
import '../widgets/sticker.dart';
import '../widgets/track_tile.dart';
import 'artist_screen.dart';
import 'sleeve_screen.dart';

/// Recherche dans toute la collection : artistes, albums, playlists, titres.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const SearchScreen());

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

String _fold(String s) {
  const from = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿœæ';
  const to = 'aaaaaaceeeeiiiinooooouuuuyyoa';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString();
}

class _SearchScreenState extends State<SearchScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final audio = context.read<PlatineAudioHandler>();
    final q = _fold(_q.trim());
    bool hit(String? s) => s != null && _fold(s).contains(q);

    final artists = q.isEmpty ? <String>[] : (lib.artists.keys.where(hit).toList()..sort());
    final albums = q.isEmpty ? <Sleeve>[] : lib.albums.where((s) => hit(s.title) || hit(s.subtitle)).toList();
    final playlists = q.isEmpty ? <Playlist>[] : lib.playlists.where((p) => hit(p.name)).toList();
    final tracks = q.isEmpty
        ? <Track>[]
        : (lib.tracks.where((t) => hit(t.title) || hit(t.artist) || hit(t.album)).toList()
            ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase())));

    Widget section(String label) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
      child: Sticker(label, theme: theme, size: 18),
    );

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back_rounded, color: theme.paper),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: TextField(
                      autofocus: true,
                      style: theme.body(18),
                      decoration: const InputDecoration(
                        hintText: 'Titre, artiste, album, playlist…',
                        border: InputBorder.none,
                      ),
                      onChanged: (v) => setState(() => _q = v),
                    ),
                  ),
                ],
              ),
              Expanded(
                child: ListPanel(
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 40),
                    children: [
                      if (q.isNotEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty && tracks.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(
                            'Rien trouvé.',
                            textAlign: TextAlign.center,
                            style: theme.body(16, color: theme.paper.withValues(alpha: 0.6)),
                          ),
                        ),
                      if (artists.isNotEmpty) section('Artistes'),
                      for (final a in artists.take(8))
                        ListTile(
                          leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
                          title: Text(a),
                          subtitle: Text('${lib.artists[a]!.length} titres'),
                          onTap: () => Navigator.of(context).push(ArtistScreen.route(a)),
                        ),
                      if (albums.isNotEmpty) section('Albums'),
                      for (final s in albums.take(10))
                        ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: CoverArt(path: s.coverPath, title: s.title, theme: theme, size: 46),
                          ),
                          title: Text(s.title),
                          subtitle: Text(s.subtitle),
                          onTap: () => Navigator.of(context).push(SleeveScreen.route(s.id)),
                        ),
                      if (playlists.isNotEmpty) section('Playlists'),
                      for (final p in playlists)
                        ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: PlaylistCover(emoji: p.emoji, name: p.name, size: 46),
                          ),
                          title: Text(p.name),
                          subtitle: Text('${p.trackIds.length} titres'),
                          onTap: () => Navigator.of(context).push(SleeveScreen.route('playlist:${p.id}')),
                        ),
                      if (tracks.isNotEmpty) section('Titres'),
                      for (final (i, t) in tracks.take(100).indexed)
                        TrackTile(
                          track: t,
                          onTap: () => audio.playTracks(tracks.take(100).toList(), startIndex: i, label: 'Recherche'),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
