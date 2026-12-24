import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/convert_service.dart';
import '../../services/library_service.dart';
import '../../services/mp3_service.dart' show OutputFormat;
import '../../services/storage_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';

const _formatPref = 'convertFormat';

/// Convertir des fichiers, ou tout un dossier, d'un format audio à un autre.
class ConvertScreen extends StatefulWidget {
  /// Fichiers déjà choisis (« Convertir le fichier » sur un morceau).
  final List<String> paths;
  const ConvertScreen({super.key, this.paths = const []});

  static Route<void> route({List<String> paths = const []}) =>
      MaterialPageRoute(builder: (_) => ConvertScreen(paths: paths));

  @override
  State<ConvertScreen> createState() => _ConvertScreenState();
}

class _ConvertScreenState extends State<ConvertScreen> {
  late List<String> _files = widget.paths;
  String? _folder;
  int? _folderCount;
  String? _outputDir;
  bool _delete = false;
  bool _add = false;
  late OutputFormat _format;

  static const _about = {
    'mp3': 'Lu partout.',
    'm4a': 'AAC : un peu mieux que le MP3 à débit égal, lu presque partout.',
    'ogg': 'Vorbis : format libre, bonne qualité, moins compatible.',
    'opus': 'Petits fichiers, très bonne qualité, moins compatible.',
    'flac': 'Sans perte. Convertir un MP3 en FLAC n\'améliore pas le son.',
    'wav': 'Sans compression : très gros fichiers, et la pochette n\'est pas gardée.',
  };

  @override
  void initState() {
    super.initState();
    final p = (context.read<LibraryService>().pref<String>(_formatPref) ?? '').split(':');
    final ext = ConvertService.formats.contains(p.first) ? p.first : 'mp3';
    final kbps = p.length > 1 ? int.tryParse(p[1]) : null;
    _format = OutputFormat(
      ext,
      (ConvertService.bitrates[ext] ?? const []).contains(kbps) ? kbps : ConvertService.defaultBitrate[ext],
    );
  }

  void _setFormat(OutputFormat f) {
    setState(() => _format = f);
    context.read<LibraryService>().setPref(_formatPref, '$f');
  }

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _pickFiles() async {
    final files = await context.read<LibraryService>().chooseFiles();
    if (files.isEmpty || !mounted) return;
    setState(() {
      _files = files;
      _folder = null;
    });
  }

  // ignore: deprecated_member_use
  Future<String?> _askFolder(String title) => FilePicker.getDirectoryPath(dialogTitle: title);

  Future<void> _pickFolder() async {
    if (!await context.read<LibraryService>().ensureReadAccess()) {
      if (mounted) _snack('Permission refusée pour lire la musique.');
      return;
    }
    final dir = await _askFolder('Dossier à convertir');
    if (dir == null || !mounted) return;
    setState(() {
      _folder = dir;
      _folderCount = null;
      _files = const [];
    });
    try {
      final n = (await ConvertService.listFolder(dir)).length;
      if (mounted && _folder == dir) setState(() => _folderCount = n);
    } catch (e) {
      if (mounted) _snack('Impossible de lire le dossier : $e');
    }
  }

  Future<void> _pickOutput() async {
    final dir = await _askFolder('Où mettre les fichiers convertis');
    if (dir != null && mounted) setState(() => _outputDir = dir);
  }

  Future<bool> _confirm(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  Future<void> _start() async {
    final lib = context.read<LibraryService>();
    final service = context.read<ConvertService>();
    var output = _outputDir;
    if (Platform.isAndroid) {
      final music = (await StorageService.publicMusicDir())?.path;
      // Copie privée du sélecteur (vrai fichier introuvable) : le résultat irait se
      // perdre dans l'espace de l'appli, on le met dans Musique/Platine.
      if (_files.any((f) => !f.startsWith('/storage/'))) output ??= music;
      final free = output != null && music != null && output.startsWith(music) && !_delete;
      if (!free && !await lib.hasFileWriteAccess()) {
        if (!mounted) return;
        final go = await _confirm(
          'Écrire dans tes dossiers ?',
          'Pour enregistrer les fichiers convertis ici, Platine a besoin de l\'accès à tous les fichiers.\n\n'
              'Android va ouvrir l\'écran « Accès à tous les fichiers » : active Platine, puis reviens. '
              'Sinon, choisis Musique/Platine comme destination et garde les originaux.',
          'Autoriser',
        );
        if (!go || !await lib.requestFileWriteAccess()) return;
      }
    }
    if (!mounted) return;
    if (_delete) {
      final ok = await _confirm(
        'Supprimer les originaux ?',
        'Chaque original sera effacé définitivement dès que sa version ${_format.ext.toUpperCase()} sera prête. '
            'Si une conversion échoue, l\'original est gardé.',
        'Convertir et supprimer',
      );
      if (!ok) return;
    }
    await service.run(ConvertRequest(
      files: _files,
      folder: _folder,
      format: _format,
      outputDir: output,
      deleteOriginals: _delete,
      addToLibrary: _add,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final service = context.watch<ConvertService>();
    final dim = theme.body(13, color: theme.paper.withValues(alpha: 0.65));
    final bitrates = ConvertService.bitrates[_format.ext];
    final busy = service.running;

    Widget card(String title, List<Widget> children) => Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF221A16).withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(16),
          ),
          // Les cases à cocher dessinent leur fond sur ce Material.
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [Text(title, style: theme.display(20)), const SizedBox(height: 10), ...children],
            ),
          ),
        );

    Widget chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
          label: Text(label),
          labelStyle: theme.body(14, color: selected ? theme.ink : theme.paper),
          checkmarkColor: theme.ink,
          backgroundColor: Colors.transparent,
          selectedColor: theme.neon,
          side: BorderSide(color: selected ? theme.neon : theme.paper.withValues(alpha: 0.3)),
          selected: selected,
          onSelected: busy ? null : (_) => onTap(),
        );

    final source = _folder != null
        ? '$_folder\n${_folderCount == null ? 'Analyse…' : _count(_folderCount!)}, sous-dossiers compris'
        : _files.isEmpty
            ? 'Rien de choisi.'
            : _files.length == 1
                ? _files.first.split(RegExp(r'[/\\]')).last
                : _count(_files.length);

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back_rounded, color: theme.paper),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(child: Text('Convertir', style: theme.display(28))),
                ],
              ),
              const SizedBox(height: 12),
              card('À convertir', [
                Text(source, style: theme.body(15)),
                const SizedBox(height: 12),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  FilledButton.tonalIcon(
                    onPressed: busy ? null : _pickFiles,
                    icon: const Icon(Icons.audio_file_outlined),
                    label: const Text('Choisir des fichiers'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: busy ? null : _pickFolder,
                    icon: const Icon(Icons.folder_outlined),
                    label: const Text('Choisir un dossier'),
                  ),
                ]),
              ]),
              card('Format', [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final f in ConvertService.formats)
                    chip(f.toUpperCase(), _format.ext == f,
                        () => _setFormat(OutputFormat(f, ConvertService.defaultBitrate[f]))),
                ]),
                const SizedBox(height: 8),
                Text(_about[_format.ext] ?? '', style: dim),
                if (bitrates != null) ...[
                  const SizedBox(height: 14),
                  Text('Débit (kbps)', style: theme.body(15)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final k in bitrates)
                      chip('$k', _format.kbps == k, () => _setFormat(OutputFormat(_format.ext, k))),
                  ]),
                ],
              ]),
              card('Destination', [
                Text(_outputDir ?? 'À côté des originaux', style: theme.body(15)),
                const SizedBox(height: 10),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  FilledButton.tonal(
                    onPressed: busy ? null : _pickOutput,
                    child: const Text('Autre dossier'),
                  ),
                  if (_outputDir != null)
                    TextButton(
                      onPressed: busy ? null : () => setState(() => _outputDir = null),
                      child: const Text('À côté des originaux'),
                    ),
                ]),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _delete,
                  onChanged: busy ? null : (v) => setState(() => _delete = v),
                  title: Text('Remplacer les originaux', style: theme.body(15)),
                  subtitle: Text('Les supprime une fois convertis. Playlists et paroles suivent.', style: dim),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _add,
                  onChanged: busy ? null : (v) => setState(() => _add = v),
                  title: Text('Ajouter à ma collection', style: theme.body(15)),
                  subtitle: Text('Les fichiers convertis apparaissent dans Platine.', style: dim),
                ),
              ]),
              if (!busy)
                FilledButton.icon(
                  onPressed: _files.isEmpty && _folder == null ? null : _start,
                  icon: const Icon(Icons.transform_rounded),
                  label: Text('Convertir en ${_format.ext.toUpperCase()}'),
                ),
              if (busy || service.message != null) ...[
                const SizedBox(height: 12),
                card(busy ? 'Conversion en cours' : 'Terminé', [
                  if (busy) ...[
                    LinearProgressIndicator(value: service.progress > 0 ? service.progress : null),
                    const SizedBox(height: 10),
                    Text('${service.finished} sur ${service.total}', style: theme.body(15)),
                    if (service.current != null)
                      Text(service.current!, maxLines: 1, overflow: TextOverflow.ellipsis, style: dim),
                    if (Platform.isAndroid) Text('Garde Platine ouverte jusqu\'à la fin.', style: dim),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(onPressed: service.cancel, child: const Text('Arrêter')),
                    ),
                  ] else
                    Text(service.message!, style: theme.body(15)),
                  for (final e in service.errors.take(20))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(e, style: theme.body(13, color: Colors.redAccent.shade100)),
                    ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _count(int n) => '$n fichier${n > 1 ? 's' : ''} audio';
