import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../services/library_service.dart';
import '../../services/lyrics_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/cover_art.dart';

/// Paroles d'un morceau (texte simple, ne défile pas avec la musique).
/// Ordre : paroles enregistrées dans Platine, puis tags du fichier, puis LRCLIB.
class LyricsScreen extends StatefulWidget {
  final Track track;
  const LyricsScreen({super.key, required this.track});

  static Route<void> route(Track t) => MaterialPageRoute(builder: (_) => LyricsScreen(track: t));

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen> {
  final _online = LyricsService();
  String? _text;
  bool _loading = true;
  bool _searched = false;
  bool _editing = false;
  final _edit = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _online.dispose();
    _edit.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final lib = context.read<LibraryService>();
    final local = await lib.lyricsOf(widget.track);
    if (!mounted) return;
    if (local != null) {
      setState(() {
        _text = local;
        _loading = false;
      });
      return;
    }
    await _search();
  }

  Future<void> _search() async {
    final lib = context.read<LibraryService>();
    setState(() => _loading = true);
    final found = await _online.find(widget.track);
    if (found != null) await lib.saveLyrics(widget.track, found);
    if (!mounted) return;
    setState(() {
      _text = found ?? _text;
      _loading = false;
      _searched = true;
    });
  }

  Future<void> _save() async {
    await context.read<LibraryService>().saveLyrics(widget.track, _edit.text.trim());
    setState(() {
      _text = _edit.text.trim().isEmpty ? null : _edit.text.trim();
      _editing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final t = widget.track;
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
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: CoverArt(path: t.coverPath, title: t.title, theme: theme, size: 40),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.display(22)),
                        Text(
                          t.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.body(14, color: theme.neonAlt),
                        ),
                      ],
                    ),
                  ),
                  if (!_editing) ...[
                    IconButton(
                      tooltip: 'Chercher en ligne',
                      icon: Icon(Icons.travel_explore_rounded, color: theme.paper),
                      onPressed: _loading ? null : _search,
                    ),
                    IconButton(
                      tooltip: 'Écrire ou coller les paroles',
                      icon: Icon(Icons.edit_rounded, color: theme.paper),
                      onPressed: () => setState(() {
                        _edit.text = _text ?? '';
                        _editing = true;
                      }),
                    ),
                  ] else
                    TextButton(onPressed: _save, child: const Text('Enregistrer')),
                ],
              ),
              Expanded(
                child: Container(
                  margin: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1714).withValues(alpha: 0.93),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: _editing
                      ? Padding(
                          padding: const EdgeInsets.all(16),
                          child: TextField(
                            controller: _edit,
                            maxLines: null,
                            expands: true,
                            autofocus: true,
                            style: theme.body(17),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              hintText: 'Colle ou écris les paroles ici',
                            ),
                          ),
                        )
                      : _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _text == null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _searched
                                  ? 'Pas de paroles trouvées pour ce titre.\nTu peux les coller avec le crayon.'
                                  : 'Pas de paroles.',
                              textAlign: TextAlign.center,
                              style: theme.body(17, color: theme.paper.withValues(alpha: 0.7)),
                            ),
                          ),
                        )
                      : SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(22, 22, 22, 40),
                          child: SelectableText(_text!, style: theme.body(19).copyWith(height: 1.55)),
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
