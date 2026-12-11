import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/sleeve.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/cover_art.dart';
import '../widgets/sort_bar.dart';

/// Choisir des titres de la collection à ajouter dans une playlist.
class TrackPickerScreen extends StatefulWidget {
  final Playlist playlist;
  const TrackPickerScreen({super.key, required this.playlist});

  static Route<void> route(Playlist p) => MaterialPageRoute(builder: (_) => TrackPickerScreen(playlist: p));

  @override
  State<TrackPickerScreen> createState() => _TrackPickerScreenState();
}

class _TrackPickerScreenState extends State<TrackPickerScreen> {
  final Set<String> _picked = {};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final already = widget.playlist.trackIds.toSet();
    final q = normSort(_q);
    final tracks = sortTracks(
      lib,
      'pickerTracks',
      lib.tracks,
    ).where((t) => q.isEmpty || normSort('${t.title} ${t.artist} ${t.album ?? ''}').contains(q)).toList();

    Future<void> done() async {
      final list = lib.tracks.where((t) => _picked.contains(t.id)).toList()
        ..sort((a, b) => trackSortKeys['album']!(a).compareTo(trackSortKeys['album']!(b)));
      final n = await lib.addAllToPlaylist(widget.playlist, list);
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('$n titre${n > 1 ? 's' : ''} ajouté${n > 1 ? 's' : ''} à « ${widget.playlist.name} »')),
      );
      Navigator.pop(context);
    }

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: theme.paper),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Text(
                      'Ajouter à ${widget.playlist.emoji ?? ''} ${widget.playlist.name}'.replaceAll('  ', ' '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.display(22),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  style: theme.body(17),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'Chercher un titre, un artiste, un album',
                  ),
                  onChanged: (v) => setState(() => _q = v),
                ),
              ),
              SortBar(tab: 'pickerTracks', def: 'title', count: '${tracks.length} titres', options: trackSortLabels),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 20),
                  itemCount: tracks.length,
                  itemBuilder: (context, i) {
                    final t = tracks[i];
                    final inList = already.contains(t.id);
                    return CheckboxListTile(
                      value: inList || _picked.contains(t.id),
                      onChanged: inList
                          ? null
                          : (v) => setState(() => v == true ? _picked.add(t.id) : _picked.remove(t.id)),
                      secondary: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: CoverArt(path: t.coverPath, title: t.title, theme: theme, size: 44),
                      ),
                      title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(16)),
                      subtitle: Text(
                        inList ? 'Déjà dans la playlist' : [t.artist, if (!t.isLoose) t.album!].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.body(13, color: theme.paper.withValues(alpha: 0.6)),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _picked.isEmpty ? null : done,
                    icon: const Icon(Icons.playlist_add_rounded),
                    label: Text(
                      _picked.isEmpty
                          ? 'Coche des titres'
                          : 'Ajouter ${_picked.length} titre${_picked.length > 1 ? 's' : ''}',
                    ),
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

/// Utilisé ailleurs pour ouvrir le sélecteur.
Future<void> pickTracksFor(BuildContext context, Playlist p) => Navigator.of(context).push(TrackPickerScreen.route(p));
