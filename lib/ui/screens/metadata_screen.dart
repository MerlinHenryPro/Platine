import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../services/cover_optimizer.dart';
import '../../services/library_service.dart';
import '../../services/metadata_service.dart';
import '../../services/tag_writer.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/cover_art.dart';
import 'metadata_choice_sheet.dart';

/// Édition des infos d'un morceau, ou d'un album entier (plusieurs morceaux) :
/// saisie manuelle, recherche en ligne, choix de la pochette.
class MetadataScreen extends StatefulWidget {
  final List<String> trackIds;
  const MetadataScreen({super.key, required this.trackIds});

  static Route<void> route(List<Track> tracks) =>
      MaterialPageRoute(builder: (_) => MetadataScreen(trackIds: tracks.map((t) => t.id).toList()));

  @override
  State<MetadataScreen> createState() => _MetadataScreenState();
}

class _MetadataScreenState extends State<MetadataScreen> {
  late final List<Track> _tracks;
  bool get _albumMode => _tracks.length > 1;

  final _title = TextEditingController();
  final _artist = TextEditingController();
  final _album = TextEditingController();
  final _albumArtist = TextEditingController();
  final _trackNo = TextEditingController();
  final _year = TextEditingController();
  final _genre = TextEditingController();

  Uint8List? _newCover;
  bool _removeCover = false;

  /// Version allégée de la pochette affichée (null si elle est déjà légère).
  OptimizedCover? _optimized;
  bool _optimize = false;
  int _coverTurn = 0;
  Future<void> _checking = Future.value();
  static const _optimizePref = 'optimizeCovers';

  bool _writeToFile = true;
  bool _saving = false;

  bool _searching = false;
  String? _searchError;
  List<MetadataCandidate>? _results;
  String? _applyingUrl;

  @override
  void initState() {
    super.initState();
    final lib = context.read<LibraryService>();
    _tracks = widget.trackIds.map(lib.byId).whereType<Track>().toList();
    if (_tracks.isEmpty) return;
    final t = _tracks.first;
    _title.text = t.title;
    _artist.text = t.artist == 'Artiste inconnu' ? '' : t.artist;
    _album.text = t.album ?? '';
    _albumArtist.text = t.albumArtist ?? '';
    _trackNo.text = t.trackNumber?.toString() ?? '';
    _year.text = t.year?.toString() ?? '';
    _genre.text = t.genre ?? '';
    if (_albumMode && _albumArtist.text.isEmpty) _albumArtist.text = _artist.text;
    _checkCover();
  }

  @override
  void dispose() {
    for (final c in [_title, _artist, _album, _albumArtist, _trackNo, _year, _genre]) {
      c.dispose();
    }
    super.dispose();
  }

  String? get _currentCoverPath => _removeCover ? null : _tracks.firstOrNull?.coverPath;

  // ---------- Pochette ----------

  void _setCover(Uint8List bytes) {
    setState(() {
      _newCover = bytes;
      _removeCover = false;
      _optimize = context.read<LibraryService>().pref<bool>(_optimizePref) ?? false;
    });
    _checkCover();
  }

  /// Regarde si la pochette affichée est lourde pour un téléphone, pour proposer
  /// une version allégée.
  void _checkCover() => _checking = _findOptimized();

  Future<void> _findOptimized() async {
    final turn = ++_coverTurn;
    setState(() => _optimized = null);
    var bytes = _newCover;
    if (bytes == null) {
      // Pochette déjà en place : seulement si c'est la même pour tous les morceaux.
      final path = _currentCoverPath;
      if (path == null || _tracks.any((t) => t.coverPath != path)) return;
      try {
        bytes = await File(path).readAsBytes();
      } on FileSystemException {
        return;
      }
    }
    final o = await CoverOptimizer.optimize(bytes);
    if (mounted && turn == _coverTurn) setState(() => _optimized = o);
  }

  Future<void> _pickCover() async {
    final res = await FilePicker.pickFiles(type: FileType.image);
    final f = res.firstOrNull;
    if (f == null) return;
    final bytes = await f.readAsBytes();
    if (mounted) _setCover(bytes);
  }

  /// Choisir parmi les pochettes gardées par Platine (y compris celles
  /// retirées ou remplacées ces derniers mois).
  Future<void> _pickStoredCover() async {
    final lib = context.read<LibraryService>();
    final files = await lib.storedCovers();
    if (!mounted) return;
    if (files.isEmpty) {
      _snack('Aucune pochette gardée pour le moment.');
      return;
    }
    final picked = await showModalBottomSheet<File>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(c).height * 0.7,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(14),
                child: Text('Pochettes de Platine (les plus récentes d\'abord)'),
              ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 110,
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                  ),
                  itemCount: files.length,
                  itemBuilder: (_, i) => InkWell(
                    onTap: () => Navigator.pop(c, files[i]),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.file(
                        files[i],
                        fit: BoxFit.cover,
                        cacheWidth: 220,
                        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    if (mounted) _setCover(bytes);
  }

  // ---------- Restaurer ----------

  Future<void> _restore() async {
    final lib = context.read<LibraryService>();
    final when = _tracks.map(lib.lastEditOf).whereType<DateTime>().fold<DateTime?>(
          null,
          (a, b) => a == null || b.isAfter(a) ? b : a,
        );
    final label = when == null
        ? ''
        : ' du ${when.day.toString().padLeft(2, '0')}/${when.month.toString().padLeft(2, '0')} '
            'à ${when.hour.toString().padLeft(2, '0')}h${when.minute.toString().padLeft(2, '0')}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Restaurer les infos d\'avant ?'),
        content: Text(
          'Titre, artiste, album, année, genre et pochette reviennent comme avant la modification$label.'
          '${_writeToFile ? ' Le fichier est aussi remis à jour.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Restaurer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (_writeToFile && !await _ensureFileAccess()) return;
    setState(() => _saving = true);
    final err = await lib.restorePrevious(_tracks, writeToFile: _writeToFile);
    if (!mounted) return;
    setState(() => _saving = false);
    _snack(err ?? 'Infos d\'avant restaurées.');
    Navigator.pop(context);
  }

  // ---------- Recherche en ligne ----------

  Future<void> _search() async {
    final lib = context.read<LibraryService>();
    var title = _albumMode ? _album.text.trim() : _title.text.trim();
    var artist = (_albumMode ? _albumArtist.text : _artist.text).trim();
    if (artist.isEmpty && !_albumMode) {
      final g = MetadataService.guess(title);
      title = g.title;
      artist = g.artist ?? '';
    }
    if (_albumMode) {
      // Pour un album, on cherche par son premier morceau (titre + artiste).
      final t = _tracks.first;
      title = t.title;
      artist = t.artist.trim();
    }
    setState(() {
      _searching = true;
      _searchError = null;
      _results = null;
    });
    try {
      final r = await lib.metadata.search(
        title: title,
        artist: artist.isEmpty ? null : artist,
      );
      setState(() {
        _results = r.take(12).toList();
        if (r.isEmpty) _searchError = 'Rien trouvé. Corrige le titre ou l\'artiste puis réessaie.';
      });
    } catch (e) {
      setState(() => _searchError = 'Recherche impossible (pas de réseau ?)');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  /// Infos de la proposition, champ par champ (celles qu'elle ne donne pas sont absentes).
  Map<TagField, String> _proposed(MetadataCandidate c) {
    // Sans artiste d'album proposé, l'ancien ne vaut plus forcément : on propose celui du morceau.
    final albumArtist = c.albumArtist ?? (_albumMode || _albumArtist.text.trim().isNotEmpty ? c.artist : null);
    final all = {
      if (!_albumMode) TagField.title: c.title,
      if (!_albumMode) TagField.artist: c.artist,
      TagField.album: c.album,
      TagField.albumArtist: albumArtist,
      if (!_albumMode) TagField.trackNumber: c.trackNumber?.toString(),
      TagField.year: c.year?.toString(),
      TagField.genre: c.genre,
    };
    return {
      for (final e in all.entries)
        if (e.value != null && e.value!.trim().isNotEmpty) e.key: e.value!.trim(),
    };
  }

  TextEditingController _controllerOf(TagField f) => switch (f) {
        TagField.title => _title,
        TagField.artist => _artist,
        TagField.album => _album,
        TagField.albumArtist => _albumArtist,
        TagField.trackNumber => _trackNo,
        TagField.year => _year,
        TagField.genre => _genre,
        TagField.cover => throw ArgumentError('la pochette n\'est pas un texte'),
      };

  /// Montre la proposition, laisse choisir les infos à prendre, puis les écrit
  /// dans le fichier ou remplit seulement le formulaire.
  Future<void> _choose(MetadataCandidate c) async {
    final proposed = _proposed(c);
    final hasCover = _newCover != null || _currentCoverPath != null;
    final choice = await showModalBottomSheet<MetadataChoice>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF221A16),
      builder: (_) => MetadataChoiceSheet(
        theme: context.read<PlatineTheme>(),
        current: {for (final f in proposed.keys) f: _controllerOf(f).text.trim()},
        proposed: proposed,
        coverUrl: c.coverUrls.isEmpty ? null : c.coverThumbUrl ?? c.coverUrls.first,
        hasCover: hasCover,
        trackCount: _tracks.length,
        canWrite: _tracks.any((t) => !t.path.startsWith('http')),
      ),
    );
    if (choice == null || !mounted) return;

    Uint8List? cover;
    if (choice.fields.contains(TagField.cover)) {
      setState(() => _applyingUrl = c.coverUrls.first);
      cover = await context.read<LibraryService>().metadata.downloadCover(c.coverUrls);
      if (!mounted) return;
      setState(() => _applyingUrl = null);
      if (cover == null) _snack('Pas de pochette disponible pour cette proposition.');
    }
    final texts = {
      for (final e in proposed.entries)
        if (choice.fields.contains(e.key)) e.key: e.value,
    };
    if (texts.isEmpty && cover == null) return;
    setState(() {
      texts.forEach((f, v) => _controllerOf(f).text = v);
    });
    if (cover != null) _setCover(cover);
    if (!choice.write) return;

    if (!await _ensureFileAccess()) return;
    if (!mounted) return;
    setState(() => _saving = true);
    final err = await context.read<LibraryService>().editTracks(
          _tracks,
          title: texts[TagField.title],
          artist: texts[TagField.artist],
          album: texts[TagField.album],
          albumArtist: texts[TagField.albumArtist],
          trackNumber: texts[TagField.trackNumber],
          year: texts[TagField.year],
          genre: texts[TagField.genre],
          coverBytes: cover,
        );
    if (!mounted) return;
    setState(() => _saving = false);
    final n = texts.length + (cover == null ? 0 : 1);
    _snack(err ??
        (n == 1 ? '1 info écrite' : '$n infos écrites') +
            (_albumMode ? ' dans ${_tracks.length} fichiers.' : ' dans le fichier.'));
  }

  /// Demande si besoin le droit de modifier les fichiers. Sans autorisation, on
  /// continue : les infos sont gardées dans Platine et écrites plus tard.
  /// Renvoie false si l'écran a été fermé entre-temps.
  Future<bool> _ensureFileAccess() async {
    final lib = context.read<LibraryService>();
    if (!_tracks.any(lib.needsFileAccess) || await lib.hasFileWriteAccess()) return mounted;
    if (!mounted) return false;
    await askFileWriteAccess(context);
    return mounted;
  }

  // ---------- Enregistrer ----------

  Future<void> _save() async {
    final lib = context.read<LibraryService>();
    if (_writeToFile && !await _ensureFileAccess()) return;
    setState(() => _saving = true);
    if (_optimize) await _checking; // image à peine choisie : la version allégée se prépare encore
    if (!mounted) return;
    final err = await lib.editTracks(
      _tracks,
      title: _albumMode ? null : _title.text,
      artist: _albumMode ? null : _artist.text,
      album: _album.text,
      albumArtist: _albumArtist.text,
      trackNumber: _albumMode ? null : _trackNo.text,
      year: _year.text,
      genre: _genre.text,
      coverBytes: _optimize && _optimized != null ? _optimized!.bytes : _newCover,
      removeCover: _removeCover,
      writeToFile: _writeToFile,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) _snack(err);
    Navigator.pop(context);
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 5)));

  // ---------- Interface ----------

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    if (_tracks.isEmpty) {
      return Scaffold(
        body: Center(
          child: TextButton.icon(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded),
            label: const Text('Morceau introuvable · Retour'),
          ),
        ),
      );
    }
    final card = BoxDecoration(
      color: const Color(0xFF221A16).withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(16),
    );
    final muted = theme.paper.withValues(alpha: 0.6);

    Widget field(TextEditingController c, String label, {TextInputType? type, int flex = 1}) => Expanded(
          flex: flex,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: TextField(
              controller: c,
              keyboardType: type,
              style: theme.body(16),
              decoration: InputDecoration(
                labelText: label,
                labelStyle: theme.body(14, color: muted),
                isDense: true,
                border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
              ),
            ),
          ),
        );

    final coverWidget = _newCover != null
        ? Image.memory(_newCover!, width: 120, height: 120, fit: BoxFit.cover,
            cacheWidth: (120 * MediaQuery.devicePixelRatioOf(context)).ceil())
        : CoverArt(path: _currentCoverPath, title: _album.text.isEmpty ? _title.text : _album.text, theme: theme, size: 120);

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
            children: [
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back_rounded, color: theme.paper),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Text(
                      _albumMode ? 'Infos de l\'album' : 'Infos du morceau',
                      style: theme.display(26),
                    ),
                  ),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Enregistrer'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                decoration: card,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(borderRadius: BorderRadius.circular(6), child: coverWidget),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Pochette', style: theme.body(15, color: muted)),
                              const SizedBox(height: 6),
                              OutlinedButton.icon(
                                onPressed: _pickCover,
                                icon: const Icon(Icons.image_outlined, size: 18),
                                label: const Text('Choisir une image'),
                              ),
                              TextButton.icon(
                                onPressed: _pickStoredCover,
                                icon: const Icon(Icons.photo_library_outlined, size: 18),
                                label: const Text('Pochettes de Platine'),
                              ),
                              if (_newCover != null || _currentCoverPath != null)
                                TextButton(
                                  onPressed: () {
                                    setState(() {
                                      _newCover = null;
                                      _removeCover = true;
                                      _optimize = false;
                                    });
                                    _checkCover();
                                  },
                                  child: const Text('Retirer la pochette'),
                                ),
                              if (_albumMode)
                                Text('${_tracks.length} morceaux seront modifiés',
                                    style: theme.body(13, color: muted)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (_optimized case final o?)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _optimize,
                        onChanged: (v) {
                          setState(() => _optimize = v);
                          // Pour une image qu'on vient de choisir, le choix est retenu.
                          if (_newCover != null) context.read<LibraryService>().setPref(_optimizePref, v);
                        },
                        title: Text('Optimiser l\'image pour mobile', style: theme.body(15)),
                        subtitle: Text('${o.before}  →  ${o.after}', style: theme.body(13, color: muted)),
                      ),
                    const SizedBox(height: 10),
                    if (!_albumMode) ...[
                      Row(children: [field(_title, 'Titre')]),
                      Row(children: [field(_artist, 'Artiste')]),
                    ],
                    Row(children: [field(_album, 'Album (vide = cassette)')]),
                    Row(children: [field(_albumArtist, 'Artiste de l\'album')]),
                    Row(children: [
                      if (!_albumMode) field(_trackNo, 'N° piste', type: TextInputType.number),
                      field(_year, 'Année', type: TextInputType.number),
                      field(_genre, 'Genre', flex: 2),
                    ]),
                    const SizedBox(height: 4),
                    if (_tracks.any(context.read<LibraryService>().canRestore))
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _saving ? null : _restore,
                          icon: const Icon(Icons.history_rounded, size: 18),
                          label: const Text('Restaurer les infos d\'avant'),
                        ),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _writeToFile,
                      onChanged: (v) => setState(() => _writeToFile = v),
                      title: Text('Écrire aussi dans le fichier', style: theme.body(15)),
                      subtitle: Text('Les autres lecteurs verront les mêmes infos (MP3, MP4/M4A, FLAC).',
                          style: theme.body(13, color: muted)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Container(
                decoration: card,
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text('Remplissage automatique', style: theme.display(20))),
                        FilledButton.tonalIcon(
                          onPressed: _searching ? null : _search,
                          icon: const Icon(Icons.travel_explore_rounded, size: 18),
                          label: const Text('Chercher en ligne'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Cherche dans MusicBrainz et iTunes à partir du titre et de l\'artiste uniquement. '
                      'Touche une proposition pour choisir les infos à garder.',
                      style: theme.body(13, color: muted),
                    ),
                    if (_searching)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    if (_searchError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(_searchError!, style: theme.body(14, color: Colors.orangeAccent)),
                      ),
                    for (final c in _results ?? const <MetadataCandidate>[])
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(vertical: 2),
                        onTap: _applyingUrl != null || _saving ? null : () => _choose(c),
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: SizedBox(
                            width: 52,
                            height: 52,
                            child: c.coverThumbUrl == null
                                ? Container(color: theme.woodDark, child: const Icon(Icons.album))
                                : Image.network(
                                    c.coverThumbUrl!,
                                    fit: BoxFit.cover,
                                    cacheWidth: 156,
                                    errorBuilder: (_, _, _) =>
                                        Container(color: theme.woodDark, child: const Icon(Icons.album)),
                                  ),
                          ),
                        ),
                        title: Text('${c.title} · ${c.artist}',
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(15)),
                        subtitle: Text(
                          [
                            if (c.album != null) c.album!,
                            if (c.year != null) '${c.year}',
                            c.source,
                          ].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.body(13, color: muted),
                        ),
                        trailing: _applyingUrl != null && _applyingUrl == c.coverUrls.firstOrNull
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : null,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Explique puis demande le droit de modifier les fichiers du téléphone (Android),
/// nécessaire pour écrire titre, artiste, pochette… dans les MP3 et MP4.
Future<bool> askFileWriteAccess(BuildContext context) async {
  final lib = context.read<LibraryService>();
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Modifier tes fichiers ?'),
      content: const Text(
        'Pour enregistrer les infos directement dans tes MP3 et MP4 (et que les autres '
        'lecteurs les voient), Platine doit pouvoir modifier tes fichiers.\n\n'
        'Android va ouvrir l\'écran « Accès à tous les fichiers » : active Platine, puis reviens.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Plus tard')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Autoriser')),
      ],
    ),
  );
  if (go != true) return false;
  return lib.requestFileWriteAccess();
}

/// Demande une seule fois, dès qu'un morceau du téléphone est dans la
/// collection, le droit d'écrire les infos dans les fichiers (Android).
/// Ensuite, la demande revient seulement quand on modifie un morceau.
class FileAccessPrompt extends StatefulWidget {
  final Widget child;
  const FileAccessPrompt({super.key, required this.child});

  @override
  State<FileAccessPrompt> createState() => _FileAccessPromptState();
}

class _FileAccessPromptState extends State<FileAccessPrompt> {
  static const _askedPref = 'fileAccessAsked';
  LibraryService? _lib;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!Platform.isAndroid) return;
    final lib = context.read<LibraryService>();
    // Autorisation donnée depuis les réglages d'Android : on rattrape l'attente.
    lib.writePendingTags();
    if (lib.pref<bool>(_askedPref) ?? false) return;
    _lib = lib..addListener(_maybeAsk);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAsk());
  }

  @override
  void dispose() {
    _lib?.removeListener(_maybeAsk);
    super.dispose();
  }

  Future<void> _maybeAsk() async {
    final lib = _lib;
    if (lib == null || _busy || !mounted || lib.loading || !lib.tracks.any(lib.needsFileAccess)) return;
    // Un autre écran ou une autre fenêtre est ouvert : on attend le retour à l'accueil.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _busy = true;
    final granted = await lib.hasFileWriteAccess();
    lib.removeListener(_maybeAsk);
    _lib = null;
    if (!granted && mounted) await askFileWriteAccess(context);
    await lib.setPref(_askedPref, true);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
