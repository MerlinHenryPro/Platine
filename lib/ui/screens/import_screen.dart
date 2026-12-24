import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../services/import_service.dart';
import '../../services/youtube_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/format_sheet.dart';
import 'youtube_login_screen.dart';

const _card = Color(0xFF221A16);

/// Connexion à YouTube / Spotify et import de playlists (aussi par lien : Deezer…).
class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const ImportScreen());

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  final _link = TextEditingController();
  bool _ytConnected = false;
  bool _busy = false;

  bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    context.read<ImportService>().load();
    _refreshYt();
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _refreshYt() async {
    final c = await context.read<YoutubeService>().hasCookies();
    if (mounted) setState(() => _ytConnected = c);
  }

  void _snack(Object msg, {int seconds = 4}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: Duration(seconds: seconds),
      content: Text('$msg'.replaceFirst('Exception: ', '')),
    ));
  }

  Future<T?> _guard<T>(Future<T> Function() f) async {
    setState(() => _busy = true);
    try {
      return await f();
    } catch (e) {
      _snack(e, seconds: 8);
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------- YouTube ----------

  Future<void> _ytLogin() async {
    if (Platform.isAndroid) {
      await Navigator.of(context).push(YoutubeLoginScreen.route());
      await _refreshYt();
      return;
    }
    final browser = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Session YouTube de quel navigateur ?'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('Connecte-toi à YouTube dans ce navigateur puis ferme-le. '
                'Firefox marche le mieux : Chrome et Edge chiffrent leurs cookies sous Windows.'),
          ),
          for (final b in const ['firefox', 'edge', 'chrome', 'brave', 'opera', 'vivaldi'])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, b),
              child: Text(b[0].toUpperCase() + b.substring(1)),
            ),
        ],
      ),
    );
    if (browser == null || !mounted) return;
    final yt = context.read<YoutubeService>();
    final ok = await _guard(() async {
      await yt.cookiesFromBrowser(browser);
      return true;
    });
    if (ok == true) _snack('Connecté à YouTube via $browser.');
    await _refreshYt();
  }

  Future<void> _ytLogout() async {
    await context.read<YoutubeService>().signOut();
    await _refreshYt();
    _snack('Déconnecté de YouTube.');
  }

  Future<void> _ytPlaylists() async {
    final yt = context.read<YoutubeService>();
    final list = await _guard(yt.accountPlaylists);
    if (list == null || !mounted) return;
    final pick = await _pickPlaylist(
      'Mes playlists YouTube',
      list.map((p) => RemotePlaylist(source: 'youtube', id: p.id, name: p.title, count: p.count, imageUrl: p.thumbUrl)).toList(),
    );
    if (pick == null) return;
    final r = await _guard(() => yt.playlistItems(pick.id));
    if (r == null) return;
    await _preview(
      pick.name,
      'youtube',
      r.items
          .map((v) => ImportedTrack(
              title: v.title, artist: v.author, durationMs: v.duration?.inMilliseconds, youtubeId: v.id))
          .toList(),
    );
  }

  // ---------- Spotify ----------

  Future<void> _spotifySetup() async {
    final svc = context.read<ImportService>();
    final ctrl = TextEditingController(text: svc.spotifyClientId ?? '');
    final id = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Relier Spotify'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Spotify n\'ouvre son API qu\'aux applis enregistrées. Une seule fois (5 min, compte Premium) :\n\n'
                '1. Ouvre developer.spotify.com/dashboard et connecte-toi.\n'
                '2. « Create app » : un nom (Platine), cocher « Web API ».\n'
                '3. Redirect URI : copie l\'adresse ci-dessous.\n'
                '4. Enregistre, puis copie le « Client ID » ici.\n',
              ),
              Row(
                children: [
                  const Expanded(child: SelectableText(ImportService.spotifyRedirect)),
                  IconButton(
                    tooltip: 'Copier',
                    icon: const Icon(Icons.copy_rounded, size: 20),
                    onPressed: () => Clipboard.setData(const ClipboardData(text: ImportService.spotifyRedirect)),
                  ),
                ],
              ),
              TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'Client ID')),
            ],
          ),
        ),
        actions: [
          if (_desktop)
            TextButton(
              onPressed: () => openInBrowser('https://developer.spotify.com/dashboard'),
              child: const Text('Ouvrir le site'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Enregistrer')),
        ],
      ),
    );
    ctrl.dispose();
    if (id == null || id.trim().isEmpty) return;
    await svc.setSpotifyClientId(id);
    await _spotifyLogin();
  }

  Future<void> _spotifyLogin() async {
    final svc = context.read<ImportService>();
    if (Platform.isAndroid || Platform.isIOS) {
      final ok = await Navigator.of(context).push(MaterialPageRoute<bool>(builder: (_) => _SpotifyLoginScreen(svc)));
      if (ok == true) _snack('Spotify connecté.');
      return;
    }
    _snack('Connexion dans ton navigateur…');
    final ok = await _guard(() async {
      await svc.spotifyLoginDesktop();
      return true;
    });
    if (ok == true) _snack('Spotify connecté.');
  }

  Future<void> _spotifyPlaylists() async {
    final svc = context.read<ImportService>();
    final list = await _guard(svc.spotifyPlaylists);
    if (list == null || !mounted) return;
    final pick = await _pickPlaylist('Mes playlists Spotify', list);
    if (pick == null) return;
    final tracks = await _guard(() => svc.spotifyPlaylistTracks(pick.id));
    if (tracks == null) return;
    await _preview(pick.name, 'spotify', tracks);
  }

  // ---------- Lien ----------

  Future<void> _fromLink() async {
    if (_link.text.trim().isEmpty) return;
    final svc = context.read<ImportService>();
    final r = await _guard(() => svc.fromLink(_link.text));
    if (r == null) return;
    await _preview(r.name, r.source, r.tracks);
  }

  // ---------- Choix et aperçu ----------

  Future<RemotePlaylist?> _pickPlaylist(String title, List<RemotePlaylist> list) {
    final theme = context.read<PlatineTheme>();
    return showModalBottomSheet<RemotePlaylist>(
      context: context,
      backgroundColor: const Color(0xFF2A201B),
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          children: [
            Padding(padding: const EdgeInsets.all(16), child: Text(title, style: theme.display(22))),
            for (final p in list)
              ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: p.imageUrl != null
                      ? Image.network(p.imageUrl!, width: 48, height: 48, fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const Icon(Icons.queue_music_rounded, size: 40))
                      : const Icon(Icons.queue_music_rounded, size: 40),
                ),
                title: Text(p.name, style: theme.body(16)),
                subtitle: p.count != null ? Text('${p.count} titres', style: theme.body(13)) : null,
                onTap: () => Navigator.pop(ctx, p),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _preview(String name, String source, List<ImportedTrack> tracks) async {
    if (!mounted) return;
    if (tracks.isEmpty) {
      _snack('Cette playlist est vide (ou privée).');
      return;
    }
    final theme = context.read<PlatineTheme>();
    final go = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: const Color(0xFF2A201B),
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        builder: (ctx, scroll) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(name, style: theme.display(24)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '${tracks.length} titres. Ils seront téléchargés${source == 'youtube' ? '' : ' depuis YouTube'} '
                'et rangés dans la playlist « $name ». Ceux que tu as déjà ne sont pas retéléchargés.',
                style: theme.body(14, color: theme.paper.withValues(alpha: 0.75)),
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                itemCount: tracks.length,
                itemBuilder: (_, i) => ListTile(
                  dense: true,
                  title: Text(tracks[i].title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(15)),
                  subtitle: Text(
                    [tracks[i].artist, ?tracks[i].album].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.body(13, color: theme.paper.withValues(alpha: 0.6)),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                icon: const Icon(Icons.download_rounded),
                label: Text('Importer ${tracks.length} titres'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;
    final format = await pickDownloadFormat(context, name);
    if (format == null || !mounted) return;
    context.read<ImportService>().enqueue(ImportJob(name: name, source: source, tracks: tracks, format: format));
    _snack('Import lancé : tu peux continuer à écouter pendant ce temps.');
  }

  // ---------- Interface ----------

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final svc = context.watch<ImportService>();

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
                  Expanded(child: Text('Importer des playlists', style: theme.display(24))),
                ],
              ),
              if (_busy) const LinearProgressIndicator(minHeight: 3),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  children: [
                    if (svc.job != null) _JobCard(svc: svc, theme: theme),
                    _section(
                      theme,
                      icon: Icons.smart_display_rounded,
                      title: 'YouTube et YouTube Music',
                      text: _ytConnected
                          ? 'Compte relié. Tes playlists, même privées, et tes titres aimés sont importables. '
                              'Avec Premium, l\'audio est pris en qualité YouTube Music quand elle est proposée.'
                          : 'Relie ton compte pour importer tes playlists et profiter de ton abonnement Premium.',
                      actions: [
                        if (_ytConnected) ...[
                          FilledButton(onPressed: _busy ? null : _ytPlaylists, child: const Text('Mes playlists')),
                          TextButton(onPressed: _ytLogout, child: const Text('Se déconnecter')),
                        ] else
                          FilledButton(onPressed: _busy ? null : _ytLogin, child: const Text('Se connecter')),
                        if (_ytConnected && _desktop)
                          TextButton(onPressed: _busy ? null : _ytLogin, child: const Text('Changer de navigateur')),
                      ],
                    ),
                    _section(
                      theme,
                      icon: Icons.graphic_eq_rounded,
                      title: 'Spotify',
                      text: svc.spotifyConnected
                          ? 'Connecté${svc.spotifyUser != null ? ' en tant que ${svc.spotifyUser}' : ''}. '
                              'Spotify ne donne pas l\'audio : chaque titre est retrouvé et téléchargé depuis YouTube, '
                              'avec le titre, l\'album et la pochette de Spotify.'
                          : 'Importe tes playlists et tes titres likés. Les titres sont retrouvés sur YouTube.',
                      actions: [
                        if (svc.spotifyConnected) ...[
                          FilledButton(onPressed: _busy ? null : _spotifyPlaylists, child: const Text('Mes playlists')),
                          TextButton(onPressed: svc.spotifySignOut, child: const Text('Se déconnecter')),
                        ] else if (svc.spotifyClientId?.isNotEmpty ?? false) ...[
                          FilledButton(onPressed: _busy ? null : _spotifyLogin, child: const Text('Se connecter')),
                          TextButton(onPressed: _spotifySetup, child: const Text('Changer d\'appli')),
                        ] else
                          FilledButton(onPressed: _spotifySetup, child: const Text('Relier Spotify')),
                      ],
                    ),
                    _section(
                      theme,
                      icon: Icons.link_rounded,
                      title: 'Coller un lien',
                      text: 'Playlist ou album public YouTube, Spotify ou Deezer, sans connexion.',
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Container(
                          decoration: BoxDecoration(color: theme.paper, borderRadius: BorderRadius.circular(12)),
                          child: TextField(
                            controller: _link,
                            style: theme.body(16, color: theme.ink),
                            onSubmitted: (_) => _fromLink(),
                            decoration: InputDecoration(
                              hintText: 'https://…',
                              hintStyle: theme.body(16, color: theme.ink.withValues(alpha: 0.45)),
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                              suffixIcon: IconButton(
                                icon: Icon(Icons.arrow_forward_rounded, color: theme.ink),
                                onPressed: _busy ? null : _fromLink,
                              ),
                            ),
                          ),
                        ),
                      ),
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

  Widget _section(PlatineTheme theme,
      {required IconData icon, required String title, required String text, List<Widget> actions = const [], Widget? child}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: _card.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, color: theme.neon),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: theme.display(20))),
          ]),
          const SizedBox(height: 6),
          Text(text, style: theme.body(14, color: theme.paper.withValues(alpha: 0.8))),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 4, children: actions),
          ],
          ?child,
        ],
      ),
    );
  }
}

class _JobCard extends StatelessWidget {
  final ImportService svc;
  final PlatineTheme theme;
  const _JobCard({required this.svc, required this.theme});

  @override
  Widget build(BuildContext context) {
    final job = svc.job!;
    final summary = [
      '${job.added} téléchargés',
      if (job.alreadyHad > 0) '${job.alreadyHad} déjà là',
      if (job.unconverted > 0) '${job.unconverted} gardés au format d\'origine (conversion impossible)',
      if (job.failures.isNotEmpty) '${job.failures.length} introuvables',
    ].join(' · ');
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _card.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.neon.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(job.finished ? 'Import terminé : ${job.name}' : 'Import : ${job.name}', style: theme.display(19)),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: job.finished ? 1 : job.progress, minHeight: 4),
          const SizedBox(height: 6),
          Text(
            job.finished
                ? summary
                : '${job.index + 1}/${job.tracks.length} · ${job.current ?? ''}'
                    '${svc.waiting > 0 ? '\n${svc.waiting} autre(s) import(s) en attente' : ''}',
            style: theme.body(13, color: theme.paper.withValues(alpha: 0.75)),
          ),
          if (job.finished && job.failures.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('Titres non importés', style: theme.body(14)),
              children: [
                for (final f in job.failures)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(f, style: theme.body(12, color: theme.paper.withValues(alpha: 0.7))),
                  ),
              ],
            ),
          Align(
            alignment: Alignment.centerRight,
            child: job.finished
                ? TextButton(onPressed: svc.dismiss, child: const Text('OK'))
                : TextButton(onPressed: svc.cancel, child: const Text('Arrêter')),
          ),
        ],
      ),
    );
  }
}

/// Connexion Spotify dans l'appli (mobile) : on intercepte le retour vers 127.0.0.1.
class _SpotifyLoginScreen extends StatefulWidget {
  final ImportService svc;
  const _SpotifyLoginScreen(this.svc);

  @override
  State<_SpotifyLoginScreen> createState() => _SpotifyLoginScreenState();
}

class _SpotifyLoginScreenState extends State<_SpotifyLoginScreen> {
  late final WebViewController _web;
  int _progress = 0;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    Uri start;
    try {
      start = widget.svc.spotifyAuthUrl();
    } catch (e) {
      WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.pop(context, false));
      start = Uri.parse('about:blank');
    }
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (p) => setState(() => _progress = p),
        onNavigationRequest: (req) {
          if (req.url.startsWith(ImportService.spotifyRedirect)) {
            _complete(Uri.parse(req.url));
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ))
      ..loadRequest(start);
  }

  Future<void> _complete(Uri uri) async {
    if (_done) return;
    _done = true;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.svc.spotifyCompleteAuth(uri);
      nav.pop(true);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
      nav.pop(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _card,
        title: Text('Connexion Spotify', style: theme.display(22)),
        bottom: _progress < 100
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(value: _progress / 100, minHeight: 2),
              )
            : null,
      ),
      body: WebViewWidget(controller: _web),
    );
  }
}
