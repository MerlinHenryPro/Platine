import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/library_service.dart';
import '../../services/youtube_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/format_sheet.dart';
import '../widgets/track_tile.dart' show formatDuration;
import 'import_screen.dart';
import 'youtube_login_screen.dart';

/// Le « comptoir d'import » : chercher ou coller un lien YouTube,
/// télécharger l'audio, qui rejoint la collection (en cassette si pas d'album).
class YoutubeScreen extends StatefulWidget {
  const YoutubeScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const YoutubeScreen());

  @override
  State<YoutubeScreen> createState() => _YoutubeScreenState();
}

class _YoutubeScreenState extends State<YoutubeScreen> {
  final _query = TextEditingController();
  List<YtResult> _results = [];
  bool _searching = false;
  String? _error;
  final Map<String, double> _progress = {}; // id -> 0..1
  final Set<String> _failed = {};

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final asked = _query.text;
      final r = await context.read<YoutubeService>().search(asked);
      if (!mounted) return;
      // Lien collé : la barre affiche le titre de la vidéo à la place.
      if (r.length == 1 && _query.text == asked && YoutubeService.isVideoLink(asked)) _query.text = r.single.title;
      setState(() => _results = r);
    } catch (e) {
      if (mounted) setState(() => _error = 'Recherche impossible : $e');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _download(YtResult r) async {
    final yt = context.read<YoutubeService>();
    final lib = context.read<LibraryService>();
    final messenger = ScaffoldMessenger.of(context);
    final format = await pickDownloadFormat(context, r.title);
    if (format == null || !mounted || _progress.containsKey(r.id)) return;
    setState(() {
      _progress[r.id] = 0;
      _failed.remove(r.id);
    });
    try {
      final track = await yt.download(r.id, hint: r, format: format, onProgress: (p) {
        if (mounted) setState(() => _progress[r.id] = p);
      });
      await lib.addTrack(track);
      messenger.showSnackBar(SnackBar(
        content: Text((track.isLoose
                ? '« ${track.title} » rangé dans le carton à cassettes'
                : '« ${track.title} » rangé dans l\'album ${track.album}') +
            (format.matches(track.path) ? '' : ' (conversion en ${format.ext.toUpperCase()} impossible, format d\'origine gardé)')),
      ));
    } catch (e) {
      if (mounted) setState(() => _failed.add(r.id));
      final bot = '$e'.contains('not a bot') || '$e'.contains('Sign in');
      messenger.showSnackBar(SnackBar(
        duration: Duration(seconds: bot ? 10 : 4),
        content: Text(bot
            ? 'YouTube demande une connexion (souvent à cause d\'un VPN). Connecte-toi, puis relance le téléchargement.'
            : 'Échec du téléchargement : $e'),
        action: bot && Platform.isAndroid ? SnackBarAction(label: 'Se connecter', onPressed: _login) : null,
      ));
    } finally {
      if (mounted) setState(() => _progress.remove(r.id));
    }
  }

  Future<void> _login() async {
    await Navigator.of(context).push(YoutubeLoginScreen.route());
  }

  Future<void> _logout() async {
    final messenger = ScaffoldMessenger.of(context);
    await context.read<YoutubeService>().signOut();
    messenger.showSnackBar(const SnackBar(content: Text('Déconnecté de YouTube.')));
  }

  Future<void> _importCookies() async {
    final messenger = ScaffoldMessenger.of(context);
    final yt = context.read<YoutubeService>();
    final files = await FilePicker.pickFiles(dialogTitle: 'Fichier cookies.txt');
    final path = files.isEmpty ? null : files.first.path;
    if (path == null) return;
    try {
      await yt.importCookies(path);
      messenger.showSnackBar(const SnackBar(content: Text('Cookies YouTube importés.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _clearCookies() async {
    final messenger = ScaffoldMessenger.of(context);
    await context.read<YoutubeService>().clearCookies();
    messenger.showSnackBar(const SnackBar(content: Text('Cookies supprimés.')));
  }

  Future<void> _updateYtDlp() async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('Mise à jour de yt-dlp…')));
    try {
      final msg = await context.read<YoutubeService>().updateYtDlp();
      messenger.showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Mise à jour impossible : $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back_rounded, color: theme.paper),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(
                    child: Text('Importer depuis YouTube',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.display(24)),
                  ),
                  if (desktop || Platform.isAndroid)
                    PopupMenuButton<String>(
                      icon: Icon(Icons.more_vert_rounded, color: theme.paper),
                      color: const Color(0xFF2A201B),
                      onSelected: (v) => switch (v) {
                        'login' => _login(),
                        'logout' => _logout(),
                        'update' => _updateYtDlp(),
                        'cookies' => _importCookies(),
                        'import' => Navigator.of(context).push(ImportScreen.route()),
                        _ => _clearCookies(),
                      },
                      itemBuilder: (_) => [
                        if (Platform.isAndroid) ...const [
                          PopupMenuItem(value: 'login', child: Text('Se connecter à YouTube')),
                          PopupMenuItem(value: 'logout', child: Text('Se déconnecter de YouTube')),
                        ],
                        const PopupMenuItem(value: 'import', child: Text('Comptes et playlists…')),
                        const PopupMenuItem(value: 'update', child: Text('Mettre à jour yt-dlp')),
                        const PopupMenuItem(value: 'cookies', child: Text('Importer des cookies YouTube…')),
                        const PopupMenuItem(value: 'clear', child: Text('Supprimer les cookies')),
                      ],
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Container(
                  decoration: BoxDecoration(
                    color: theme.paper,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 12, offset: Offset(0, 4))],
                  ),
                  child: TextField(
                    controller: _query,
                    style: theme.body(18, color: theme.ink),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      hintText: 'Rechercher ou coller un lien YouTube',
                      hintStyle: theme.body(18, color: theme.ink.withValues(alpha: 0.45)),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      suffixIcon: IconButton(
                        icon: Icon(Icons.search_rounded, color: theme.ink),
                        onPressed: _search,
                      ),
                    ),
                  ),
                ),
              ),
              if (_searching) const LinearProgressIndicator(minHeight: 3),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(_error!, style: theme.body(15, color: Colors.redAccent)),
                ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: _results.length,
                  itemBuilder: (context, i) {
                    final r = _results[i];
                    final owned = lib.contains('yt-${r.id}');
                    final progress = _progress[r.id];
                    return Container(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF221A16).withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: Image.network(r.thumbUrl, width: 96, height: 54, fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => const SizedBox(width: 96, height: 54)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.body(16)),
                                Text(
                                  [r.author, if (r.duration != null) formatDuration(r.duration!)].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.body(13, color: theme.paper.withValues(alpha: 0.6)),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            width: 48,
                            height: 48,
                            child: owned
                                ? Icon(Icons.check_circle_rounded, color: theme.neonAlt)
                                : progress != null
                                    ? Padding(
                                        padding: const EdgeInsets.all(10),
                                        child: CircularProgressIndicator(
                                          value: progress > 0 ? progress : null,
                                          strokeWidth: 3,
                                          color: theme.neon,
                                        ),
                                      )
                                    : IconButton(
                                        tooltip: 'Télécharger',
                                        icon: Icon(
                                          _failed.contains(r.id) ? Icons.refresh_rounded : Icons.download_rounded,
                                          color: theme.neon,
                                        ),
                                        onPressed: () => _download(r),
                                      ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Text(
                  'Le téléchargement depuis YouTube va contre leurs conditions d\'utilisation : à réserver à un usage personnel.',
                  textAlign: TextAlign.center,
                  style: theme.body(12, color: theme.paper.withValues(alpha: 0.5), weight: FontWeight.w500),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
