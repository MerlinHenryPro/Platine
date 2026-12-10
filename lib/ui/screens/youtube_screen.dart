import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/library_service.dart';
import '../../services/youtube_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/sticker.dart';
import 'sleeve_screen.dart' show formatDuration;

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
      final r = await context.read<YoutubeService>().search(_query.text);
      if (mounted) setState(() => _results = r);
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
    setState(() {
      _progress[r.id] = 0;
      _failed.remove(r.id);
    });
    try {
      final track = await yt.download(r.id, onProgress: (p) {
        if (mounted) setState(() => _progress[r.id] = p);
      });
      await lib.addTrack(track);
      messenger.showSnackBar(SnackBar(
        content: Text(track.isLoose
            ? '« ${track.title} » rangé dans le carton à cassettes'
            : '« ${track.title} » rangé dans l\'album ${track.album}'),
      ));
    } catch (e) {
      if (mounted) setState(() => _failed.add(r.id));
      messenger.showSnackBar(SnackBar(content: Text('Échec du téléchargement : $e')));
    } finally {
      if (mounted) setState(() => _progress.remove(r.id));
    }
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
                  Sticker('IMPORT YOUTUBE', theme: theme, color: const Color(0xFFFF3B3B), size: 20),
                  const Spacer(),
                  if (desktop)
                    IconButton(
                      tooltip: 'Mettre à jour yt-dlp',
                      icon: Icon(Icons.system_update_alt_rounded, color: theme.paper),
                      onPressed: _updateYtDlp,
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Container(
                  decoration: BoxDecoration(
                    color: theme.paper,
                    border: Border.all(color: theme.ink, width: 3),
                    boxShadow: [BoxShadow(color: theme.ink, offset: const Offset(4, 4))],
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
                        color: theme.ink.withValues(alpha: 0.85),
                        border: Border.all(color: Colors.black, width: 1.5),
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
