import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/sleeve.dart';
import '../../models/track.dart';
import '../../services/audio_handler.dart';
import '../../services/file_explorer.dart';
import '../../services/folder_scan.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/cover_art.dart';
import '../widgets/track_tile.dart';
import 'artist_screen.dart';
import 'convert_screen.dart';
import 'lyrics_screen.dart';
import 'metadata_screen.dart';
import 'sleeve_screen.dart';

/// D'où on ouvre les actions d'un morceau (pour proposer « Retirer de la playlist »).
class TrackContext {
  final Playlist? playlist;
  final String? albumId;
  final String? artist;
  const TrackContext({this.playlist, this.albumId, this.artist});
}

void _toast(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
}

/// Ajoute à la liste « à suivre » et le dit.
Future<void> addToUpNext(BuildContext context, List<Track> tracks) async {
  await context.read<PlatineAudioHandler>().addToUpNext(tracks);
  if (context.mounted) {
    _toast(
      context,
      tracks.length == 1 ? '« ${tracks.first.title} » ajouté à la file' : '${tracks.length} titres ajoutés à la file',
    );
  }
}

/// Appui long, clic droit ou « ⋮ » sur un morceau.
Future<void> showTrackActions(BuildContext context, Track t, {TrackContext? from}) async {
  final lib = context.read<LibraryService>();
  final theme = context.read<PlatineTheme>();
  final nav = Navigator.of(context);
  final albumId = t.albumSleeveId;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF241B17),
    builder: (c) {
      void go(VoidCallback f) {
        Navigator.pop(c);
        f();
      }

      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.85),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: CoverArt(path: t.coverPath, title: t.title, theme: theme, size: 44),
                ),
                title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  [t.artist, if (!t.isLoose) t.album!].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: const Text('Ajouter à la file d\'attente'),
                subtitle: const Text('Passe après les derniers titres ajoutés'),
                onTap: () => go(() => addToUpNext(context, [t])),
              ),
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('Ajouter à une playlist'),
                onTap: () => go(() => addToPlaylistFlow(context, [t])),
              ),
              if (from?.playlist != null)
                ListTile(
                  leading: const Icon(Icons.playlist_remove_rounded),
                  title: Text('Retirer de « ${from!.playlist!.name} »'),
                  onTap: () => go(() => lib.removeFromPlaylist(from.playlist!, t)),
                ),
              if (albumId != null && from?.albumId != albumId)
                ListTile(
                  leading: const Icon(Icons.album_rounded),
                  title: const Text('Aller à l\'album'),
                  subtitle: Text(t.album!, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => go(() => nav.push(SleeveScreen.route(albumId, trackId: t.id))),
                ),
              for (final a in {t.artist, if (t.albumArtist != null && t.albumArtist!.isNotEmpty) t.albumArtist!})
                if (a != 'Artiste inconnu' && a != from?.artist)
                  ListTile(
                    leading: const Icon(Icons.person_rounded),
                    title: const Text('Aller à l\'artiste'),
                    subtitle: Text(a, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => go(() => nav.push(ArtistScreen.route(a))),
                  ),
              ListTile(
                leading: const Icon(Icons.lyrics_outlined),
                title: const Text('Paroles'),
                onTap: () => go(() => nav.push(LyricsScreen.route(t))),
              ),
              ListTile(
                leading: const Icon(Icons.edit_note_rounded),
                title: const Text('Modifier les infos'),
                subtitle: const Text('Titre, artiste, album, pochette, recherche en ligne'),
                onTap: () => go(() => nav.push(MetadataScreen.route([t]))),
              ),
              if (!t.path.startsWith('http'))
                ListTile(
                  leading: const Icon(Icons.transform_rounded),
                  title: const Text('Convertir le fichier'),
                  subtitle: const Text('MP3, M4A, FLAC, WAV…'),
                  onTap: () => go(() => nav.push(ConvertScreen.route(paths: [t.path]))),
                ),
              if (FileExplorer.canShow(t.path))
                ListTile(
                  leading: const Icon(Icons.folder_open_rounded),
                  title: Text(FileExplorer.label),
                  subtitle: Text(t.path, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => go(() async {
                    final err = await FileExplorer.showFile(t.path);
                    if (err != null && context.mounted) _toast(context, err);
                  }),
                ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Retirer de la collection'),
                subtitle: const Text('Le fichier n\'est pas supprimé'),
                onTap: () => go(() => lib.removeTrack(t)),
              ),
              if (!t.path.startsWith('http'))
                ListTile(
                  leading: const Icon(Icons.delete_forever_rounded, color: Colors.redAccent),
                  title: const Text('Supprimer le fichier…', style: TextStyle(color: Colors.redAccent)),
                  subtitle: const Text('Efface définitivement ce fichier de l\'appareil'),
                  onTap: () => go(() => confirmDeleteFile(context, t)),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// Choisir une playlist (ou en créer une) et y ajouter des morceaux.
Future<void> addToPlaylistFlow(BuildContext context, List<Track> tracks) async {
  final lib = context.read<LibraryService>();
  final picked = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF241B17),
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.75),
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Ajouter à une playlist')),
            ListTile(
              leading: const SizedBox(width: 44, height: 44, child: Icon(Icons.add_rounded, size: 30)),
              title: const Text('Nouvelle playlist…'),
              onTap: () => Navigator.pop(c, 'new'),
            ),
            for (final p in lib.playlists)
              ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: PlaylistCover(
                    emoji: p.emoji,
                    name: p.name,
                    size: 44,
                    coverPath: lib.playlistTracks(p).firstOrNull?.coverPath,
                  ),
                ),
                title: Text(p.name),
                subtitle: Text('${p.trackIds.length} titres'),
                onTap: () => Navigator.pop(c, p),
              ),
          ],
        ),
      ),
    ),
  );
  if (picked == null || !context.mounted) return;
  Playlist? p = picked is Playlist ? picked : null;
  p ??= await askPlaylist(context);
  if (p == null) return;
  final n = await lib.addAllToPlaylist(p, tracks);
  if (context.mounted) {
    _toast(
      context,
      n == 0 ? 'Déjà dans « ${p.name} »' : '$n titre${n > 1 ? 's' : ''} ajouté${n > 1 ? 's' : ''} à « ${p.name} »',
    );
  }
}

const _emojis = [
  '🎵',
  '🎶',
  '🎧',
  '🎸',
  '🎹',
  '🥁',
  '🎷',
  '🎺',
  '🎻',
  '🎤',
  '💿',
  '📻',
  '❤️',
  '🧡',
  '💛',
  '💚',
  '💙',
  '💜',
  '🖤',
  '🤍',
  '💔',
  '✨',
  '🔥',
  '⚡',
  '🌙',
  '☀️',
  '🌧️',
  '❄️',
  '🌊',
  '🌸',
  '🌿',
  '🍂',
  '🌵',
  '🌈',
  '⭐',
  '🪐',
  '😎',
  '🥰',
  '😢',
  '😴',
  '🤘',
  '💃',
  '🕺',
  '🥳',
  '😌',
  '🤯',
  '👻',
  '😈',
  '🚗',
  '✈️',
  '🏃',
  '🏋️',
  '🧘',
  '📚',
  '☕',
  '🍷',
  '🍕',
  '🎮',
  '🏖️',
  '🏠',
];

/// Création (ou modification si [existing]) d'une playlist, avec son emoji.
Future<Playlist?> askPlaylist(BuildContext context, {Playlist? existing}) async {
  final lib = context.read<LibraryService>();
  final result = await showDialog<(String, String?)>(
    context: context,
    builder: (c) => _PlaylistDialog(existing: existing),
  );
  if (result == null || result.$1.isEmpty) return null;
  if (existing != null) {
    await lib.updatePlaylist(existing, name: result.$1, emoji: result.$2);
    return existing;
  }
  return lib.createPlaylist(result.$1, emoji: result.$2);
}

class _PlaylistDialog extends StatefulWidget {
  final Playlist? existing;
  const _PlaylistDialog({this.existing});

  @override
  State<_PlaylistDialog> createState() => _PlaylistDialogState();
}

class _PlaylistDialogState extends State<_PlaylistDialog> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late String? _emoji = widget.existing?.emoji ?? '🎵';
  final _custom = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _custom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    return AlertDialog(
      backgroundColor: const Color(0xFF2A201B),
      title: Text(widget.existing == null ? 'Nouvelle playlist' : 'Modifier la playlist'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: () => setState(() => _emoji = null),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: PlaylistCover(emoji: _emoji, name: _name.text.isEmpty ? '?' : _name.text, size: 64),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: TextField(
                      controller: _name,
                      autofocus: widget.existing == null,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Nom de la playlist'),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Emoji', style: theme.body(14, color: theme.paper.withValues(alpha: 0.7))),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 2,
                runSpacing: 2,
                children: [
                  for (final e in _emojis)
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => setState(() => _emoji = e),
                      child: Container(
                        width: 38,
                        height: 38,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          color: _emoji == e ? theme.neon.withValues(alpha: 0.3) : null,
                        ),
                        child: Text(e, style: const TextStyle(fontSize: 22)),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _custom,
                decoration: const InputDecoration(hintText: 'Ou tape n\'importe quel emoji', isDense: true),
                onChanged: (v) {
                  final first = v.characters.isEmpty ? null : v.characters.last;
                  if (first != null) setState(() => _emoji = first);
                },
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _emoji = null),
                  child: const Text('Sans emoji (pochette du premier titre)'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: () => Navigator.pop(context, (_name.text.trim(), _emoji)),
          child: Text(widget.existing == null ? 'Créer' : 'Enregistrer'),
        ),
      ],
    );
  }
}

/// Raccourci pour l'ancien menu « + » : nouvelle playlist.
Future<void> askNewPlaylist(BuildContext context) async {
  await askPlaylist(context);
}

/// Actions sur une liste entière (album, artiste, dossier…).
Future<void> showListActions(
  BuildContext context,
  List<Track> tracks, {
  required String label,
  VoidCallback? onAddTracks,
  String? folder,
}) async {
  final audio = context.read<PlatineAudioHandler>();
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF241B17),
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onAddTracks != null)
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text('Ajouter des titres à cette playlist'),
              onTap: () {
                Navigator.pop(c);
                onAddTracks();
              },
            ),
          ListTile(
            leading: const Icon(Icons.shuffle_rounded),
            title: const Text('Lecture aléatoire'),
            onTap: () {
              Navigator.pop(c);
              audio.playShuffled(tracks, label: label);
            },
          ),
          ListTile(
            leading: const Icon(Icons.queue_music_rounded),
            title: const Text('Ajouter à la file d\'attente'),
            onTap: () {
              Navigator.pop(c);
              addToUpNext(context, tracks);
            },
          ),
          ListTile(
            leading: const Icon(Icons.playlist_add_rounded),
            title: Text(onAddTracks != null ? 'Copier dans une autre playlist' : 'Ajouter à une playlist'),
            onTap: () {
              Navigator.pop(c);
              addToPlaylistFlow(context, tracks);
            },
          ),
          if (folder != null && FileExplorer.canShow(folder))
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: const Text('Ouvrir dans l\'explorateur de fichiers'),
              onTap: () async {
                Navigator.pop(c);
                final err = await FileExplorer.showFolder(folder);
                if (err != null && context.mounted) _toast(context, err);
              },
            ),
          if (folder != null && !folder.startsWith('Réseau'))
            ListTile(
              leading: const Icon(Icons.folder_off_rounded),
              title: const Text('Ne plus regarder dans ce dossier'),
              subtitle: const Text('Ses titres quittent la collection, les fichiers restent'),
              onTap: () {
                Navigator.pop(c);
                ignoreFolderFlow(context, folder);
              },
            ),
        ],
      ),
    ),
  );
}

/// Ignore un dossier, avec « Annuler » sous la main.
Future<void> ignoreFolderFlow(BuildContext context, String dir) async {
  final lib = context.read<LibraryService>();
  final messenger = ScaffoldMessenger.of(context);
  final (hidden: n, :undo) = await lib.ignoreFolder(dir);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        persist: false,
        content: Text('Dossier ignoré · $n titre${n > 1 ? 's' : ''} masqué${n > 1 ? 's' : ''}'),
        action: SnackBarAction(label: 'Annuler', onPressed: undo),
      ),
    );
}

/// Relit les dossiers suivis, dit ce qui a changé, et propose de retirer les
/// morceaux dont le fichier a disparu.
Future<void> rescanFlow(BuildContext context) async {
  final r = await context.read<LibraryService>().rescan();
  if (context.mounted) await showScanResult(context, r);
}

Future<void> showScanResult(BuildContext context, ScanResult? r) async {
  if (r == null || !context.mounted) return;
  final lib = context.read<LibraryService>();
  if (r.missing.isEmpty) {
    _toast(context, r.summary);
    return;
  }
  final n = r.missing.length;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: const Color(0xFF2A201B),
      title: Text(n == 1 ? '1 fichier introuvable' : '$n fichiers introuvables'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(r.summary),
            const SizedBox(height: 10),
            for (final t in r.missing.take(8)) Text('• ${t.title} — ${t.artist}'),
            if (n > 8) Text('… et ${n - 8} autres'),
            const SizedBox(height: 10),
            const Text(
              'Les retirer de la collection et des playlists ? Garde-les si le disque ou la carte SD est débranché.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Garder')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Retirer')),
      ],
    ),
  );
  if (ok == true) await lib.removeMissing(r.missing);
}

/// Pratique pour les écrans : sleeve de playlist → objet Playlist.
Playlist? playlistOfSleeve(LibraryService lib, Sleeve s) =>
    s.kind == SleeveKind.playlist ? lib.playlistById(s.id.substring('playlist:'.length)) : null;

/// Suppression définitive d'un fichier : on demande la permission pour ce fichier précis.
Future<void> confirmDeleteFile(BuildContext context, Track t) async {
  final lib = context.read<LibraryService>();
  final name = t.path.split(RegExp(r'[/\\]')).last;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: const Color(0xFF2A201B),
      title: const Text('Supprimer définitivement ?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('« ${t.title} » — ${t.artist}'),
          const SizedBox(height: 10),
          const Text('Ce fichier sera effacé de l\'appareil :'),
          const SizedBox(height: 4),
          SelectableText(name, style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(t.folder, style: const TextStyle(fontSize: 12, color: Colors.white60)),
          const SizedBox(height: 10),
          const Text('Cette action ne peut pas être annulée.'),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Supprimer ce fichier'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final err = await lib.deleteTrackFile(t);
  if (context.mounted) _toast(context, err ?? '« $name » supprimé');
}
