import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../services/audio_handler.dart';
import '../../services/library_service.dart';
import '../../services/sync_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import 'player_screen.dart';

const _card = Color(0xE6221A16);

/// Synchro PC/mobile : appareils du réseau local, jumelage,
/// transfert des morceaux choisis et streaming d'un appareil à l'autre.
class SyncScreen extends StatelessWidget {
  const SyncScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const SyncScreen());

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final sync = context.watch<SyncService>();
    final muted = theme.paper.withValues(alpha: 0.6);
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
                  Expanded(child: Text('Synchro', style: theme.display(28))),
                  IconButton(
                    tooltip: 'Ajouter par adresse IP',
                    icon: Icon(Icons.add_link_rounded, color: theme.paper),
                    onPressed: () => _addManual(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Cet appareil
              Container(
                decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(16)),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(sync.deviceName, style: theme.display(22))),
                        IconButton(
                          tooltip: 'Renommer',
                          icon: Icon(Icons.edit_outlined, color: muted, size: 20),
                          onPressed: () => _rename(context),
                        ),
                      ],
                    ),
                    Text('Code de jumelage', style: theme.body(13, color: muted)),
                    SelectableText(
                      '${sync.code.substring(0, 3)} ${sync.code.substring(3)}',
                      style: theme.display(34, color: theme.neon),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      sync.localAddresses.isEmpty
                          ? 'Pas de réseau détecté.'
                          : 'Adresse : ${sync.localAddresses.join('  ·  ')}',
                      style: theme.body(13, color: muted),
                    ),
                    if (sync.lastError != null) ...[
                      const SizedBox(height: 6),
                      Text(sync.lastError!, style: theme.body(13, color: theme.brick)),
                    ],
                  ],
                ),
              ),
              if (sync.backgroundSupported) ...[
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(16)),
                  child: Column(
                    children: [
                      SwitchListTile(
                        value: sync.background,
                        onChanged: sync.setBackground,
                        activeThumbColor: theme.neon,
                        title: Text('Synchro en arrière-plan', style: theme.body(16)),
                        subtitle: Text(
                          'Reste joignable quand l\'appli est réduite ou l\'écran éteint (une notification discrète l\'indique).',
                          style: theme.body(13, color: muted),
                        ),
                      ),
                      if (sync.background)
                        ListTile(
                          leading: Icon(Icons.battery_saver_outlined, color: muted),
                          title: Text('Ne pas mettre Platine en veille', style: theme.body(14)),
                          subtitle: Text('Conseillé si la synchro décroche écran éteint.',
                              style: theme.body(12, color: muted)),
                          onTap: sync.openBatterySettings,
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Text('Appareils', style: theme.display(22)),
              const SizedBox(height: 4),
              Text(
                'Ouvre Platine sur l\'autre appareil, connecté au même Wi-Fi. Il apparaît ici tout seul.',
                style: theme.body(13, color: muted),
              ),
              const SizedBox(height: 10),
              if (sync.peers.isEmpty)
                Container(
                  decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(16)),
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      SizedBox(
                          width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: theme.neon)),
                      const SizedBox(width: 14),
                      Expanded(child: Text('Recherche d\'appareils…', style: theme.body(15))),
                    ],
                  ),
                ),
              for (final p in sync.peers)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: _card,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: GestureDetector(
                      // Clic droit (PC) = appui long.
                      onSecondaryTap: p.paired ? () => _forget(context, p) : null,
                      child: ListTile(
                      leading: Icon(
                        p.name.toLowerCase().contains('pc') ? Icons.computer_rounded : Icons.devices_rounded,
                        color: p.online ? theme.neon : muted,
                      ),
                      title: Text(p.name, style: theme.body(16)),
                      subtitle: Text(
                        '${p.online ? 'En ligne' : 'Hors ligne'} · ${p.paired ? 'jumelé' : 'appuie pour jumeler'}',
                        style: theme.body(13, color: muted),
                      ),
                      trailing: Icon(Icons.chevron_right_rounded, color: muted),
                      onTap: () => _open(context, p),
                      onLongPress: p.paired ? () => _forget(context, p) : null,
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

  Future<void> _open(BuildContext context, SyncPeer p) async {
    if (!p.paired) {
      final ok = await _askCode(context, p);
      if (!ok || !context.mounted) return;
    }
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PeerScreen(peer: p)));
  }

  Future<bool> _askCode(BuildContext context, SyncPeer p) async {
    final sync = context.read<SyncService>();
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Jumeler « ${p.name} »'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          decoration: const InputDecoration(
            labelText: 'Code affiché sur l\'autre appareil',
            helperText: 'Dans Platine > Synchro sur l\'autre appareil',
          ),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Jumeler')),
        ],
      ),
    );
    if (code == null || code.isEmpty) return false;
    try {
      await sync.pair(p, code);
      return true;
    } catch (e) {
      if (context.mounted) _snack(context, '$e'.replaceFirst('Exception: ', ''));
      return false;
    }
  }

  Future<void> _addManual(BuildContext context) async {
    final sync = context.read<SyncService>();
    final ip = TextEditingController();
    final code = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ajouter un appareil'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ip,
              decoration: const InputDecoration(labelText: 'Adresse IP (ex. 192.168.1.20)'),
              keyboardType: TextInputType.url,
            ),
            TextField(
              controller: code,
              decoration: const InputDecoration(labelText: 'Code de jumelage'),
              keyboardType: TextInputType.number,
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Ajouter')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await sync.addByAddress(ip.text, code.text);
    } catch (e) {
      if (context.mounted) _snack(context, '$e'.replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _rename(BuildContext context) async {
    final sync = context.read<SyncService>();
    final ctrl = TextEditingController(text: sync.deviceName);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Nom de cet appareil'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('OK')),
        ],
      ),
    );
    if (name != null) await sync.rename(name);
  }

  Future<void> _forget(BuildContext context, SyncPeer p) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Oublier « ${p.name} » ?'),
        content: const Text('Il faudra ressaisir son code pour le rejumeler.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Oublier')),
        ],
      ),
    );
    if (yes == true && context.mounted) await context.read<SyncService>().forget(p);
  }
}

void _snack(BuildContext context, String msg) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

/// Un appareil jumelé : deux onglets, ses morceaux et les miens.
class PeerScreen extends StatefulWidget {
  final SyncPeer peer;
  const PeerScreen({super.key, required this.peer});

  @override
  State<PeerScreen> createState() => _PeerScreenState();
}

class _PeerScreenState extends State<PeerScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this)..addListener(() => setState(() {}));
  List<RemoteTrack>? _remote;
  List<RemotePlaylist> _remotePlaylists = [];
  final Set<String> _selRemotePl = {};
  final Set<String> _selLocalPl = {};
  String? _error;
  final Set<String> _selRemote = {};
  final Set<String> _selLocal = {};

  SyncPeer get peer => widget.peer;

  @override
  void initState() {
    super.initState();
    _loadRemote();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _loadRemote() async {
    setState(() => _error = null);
    try {
      final (list, playlists) = await context.read<SyncService>().remoteLibrary(peer);
      list.sort(_byAlbum);
      if (mounted) {
        setState(() {
          _remote = list;
          _remotePlaylists = playlists;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    }
  }

  static int _byAlbum(dynamic a, dynamic b) {
    final ka = '${a.album ?? '￿'}|${a.trackNumber ?? 999}|${a.title}'.toLowerCase();
    final kb = '${b.album ?? '￿'}|${b.trackNumber ?? 999}|${b.title}'.toLowerCase();
    return ka.compareTo(kb);
  }

  Future<void> _run(Future<String> Function() job) async {
    try {
      final msg = await job();
      if (mounted) _snack(context, msg);
    } catch (e) {
      if (mounted) _snack(context, '$e'.replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final sync = context.watch<SyncService>();
    final lib = context.watch<LibraryService>();
    final local = lib.tracks.where((t) => !t.path.startsWith('http')).toList()..sort(_byAlbum);
    final remoteTab = _tabs.index == 0;
    final selCount = remoteTab ? _selRemote.length : _selLocal.length;
    final progress = sync.progress;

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
                  Expanded(child: Text(peer.name, style: theme.display(24), overflow: TextOverflow.ellipsis)),
                  if (remoteTab)
                    IconButton(
                      tooltip: 'Actualiser',
                      icon: Icon(Icons.refresh_rounded, color: theme.paper),
                      onPressed: _loadRemote,
                    ),
                ],
              ),
              TabBar(
                controller: _tabs,
                indicatorColor: theme.neon,
                labelStyle: theme.body(15, weight: FontWeight.w600),
                labelColor: theme.paper,
                unselectedLabelColor: theme.paper.withValues(alpha: 0.5),
                tabs: [
                  Tab(text: 'Sur ${peer.name}'),
                  const Tab(text: 'Sur cet appareil'),
                ],
              ),
              if (progress != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${progress.label}  (${progress.done + 1}/${progress.total})',
                                style: theme.body(13), maxLines: 1, overflow: TextOverflow.ellipsis),
                            const SizedBox(height: 6),
                            LinearProgressIndicator(value: progress.overall, color: theme.neon),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Annuler',
                        icon: Icon(Icons.close_rounded, color: theme.paper),
                        onPressed: sync.cancelTransfer,
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: [
                    _remoteList(theme),
                    _localList(theme, local),
                  ],
                ),
              ),
              _actionBar(theme, sync, local, selCount, remoteTab),
            ],
          ),
        ),
      ),
    );
  }

  Widget _remoteList(PlatineTheme theme) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center, style: theme.body(15)),
              const SizedBox(height: 12),
              FilledButton(onPressed: _loadRemote, child: const Text('Réessayer')),
            ],
          ),
        ),
      );
    }
    final remote = _remote;
    if (remote == null) return Center(child: CircularProgressIndicator(color: theme.neon));
    if (remote.isEmpty) {
      return Center(child: Text('Aucun morceau sur ${peer.name}.', style: theme.body(15)));
    }
    return _TrackList(
      theme: theme,
      items: [
        for (final t in remote) _Item(t.id, t.title, t.artist, t.album),
      ],
      selected: _selRemote,
      onToggle: (ids, on) => setState(() => on ? _selRemote.addAll(ids) : _selRemote.removeAll(ids)),
      playlists: [for (final pl in _remotePlaylists) _PlaylistItem(pl.id, pl.name, pl.emoji, pl.trackIds)],
      selectedPlaylists: _selRemotePl,
      onTogglePlaylist: (pl, on) => setState(() {
        if (on) {
          _selRemotePl.add(pl.id);
          _selRemote.addAll(pl.trackIds);
        } else {
          _selRemotePl.remove(pl.id);
          _selRemote.removeAll(pl.trackIds);
        }
      }),
      // Appui simple : écouter ici en streaming à partir de ce morceau.
      onPlay: (i) async {
        await context.read<SyncService>().streamHere(peer, remote, startIndex: i);
        if (mounted) Navigator.of(context).push(PlayerScreen.route());
      },
    );
  }

  Widget _localList(PlatineTheme theme, List<Track> local) {
    if (local.isEmpty) return Center(child: Text('Ta collection est vide.', style: theme.body(15)));
    return _TrackList(
      theme: theme,
      items: [for (final t in local) _Item(t.id, t.title, t.artist, t.album)],
      selected: _selLocal,
      onToggle: (ids, on) => setState(() => on ? _selLocal.addAll(ids) : _selLocal.removeAll(ids)),
      playlists: [
        for (final pl in context.read<LibraryService>().playlists)
          _PlaylistItem(pl.id, pl.name, pl.emoji, pl.trackIds)
      ],
      selectedPlaylists: _selLocalPl,
      onTogglePlaylist: (pl, on) => setState(() {
        if (on) {
          _selLocalPl.add(pl.id);
          _selLocal.addAll(pl.trackIds);
        } else {
          _selLocalPl.remove(pl.id);
          _selLocal.removeAll(pl.trackIds);
        }
      }),
      onPlay: null,
    );
  }

  Widget _actionBar(PlatineTheme theme, SyncService sync, List<Track> local, int selCount, bool remoteTab) {
    final busy = sync.progress != null;
    final audio = context.read<PlatineAudioHandler>();
    final buttons = <Widget>[];
    if (remoteTab) {
      final chosen = (_remote ?? []).where((t) => _selRemote.contains(t.id)).toList();
      buttons.addAll([
        FilledButton.icon(
          icon: const Icon(Icons.download_rounded),
          label: Text('Récupérer ($selCount)'),
          onPressed: busy || selCount == 0
              ? null
              : () => _run(() async {
                    final n = await sync.download(peer, chosen,
                        playlists: _remotePlaylists.where((pl) => _selRemotePl.contains(pl.id)).toList());
                    setState(() {
                      _selRemote.clear();
                      _selRemotePl.clear();
                    });
                    return '$n morceau${n > 1 ? 'x' : ''} ajouté${n > 1 ? 's' : ''} à ta collection.';
                  }),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.wifi_tethering_rounded),
          label: const Text('Écouter ici'),
          onPressed: selCount == 0
              ? null
              : () => _run(() async {
                    await sync.streamHere(peer, chosen);
                    if (mounted) Navigator.of(context).push(PlayerScreen.route());
                    return 'Lecture en streaming depuis ${peer.name}.';
                  }),
        ),
      ]);
    } else {
      final chosen = local.where((t) => _selLocal.contains(t.id)).toList();
      buttons.addAll([
        FilledButton.icon(
          icon: const Icon(Icons.upload_rounded),
          label: Text('Envoyer ($selCount)'),
          onPressed: busy || selCount == 0
              ? null
              : () => _run(() async {
                    final n = await sync.upload(peer, chosen,
                        playlists: context
                            .read<LibraryService>()
                            .playlists
                            .where((pl) => _selLocalPl.contains(pl.id))
                            .toList());
                    setState(() {
                      _selLocal.clear();
                      _selLocalPl.clear();
                    });
                    return '$n morceau${n > 1 ? 'x' : ''} envoyé${n > 1 ? 's' : ''} à ${peer.name}.';
                  }),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.cast_rounded),
          label: Text('Lire sur ${peer.name}'),
          onPressed: () => _run(() async {
            if (chosen.isNotEmpty) {
              await sync.playThere(peer, chosen);
            } else {
              // Rien de coché : on transfère la lecture en cours, à la même position.
              final queue = audio.tracks.where((t) => !t.path.startsWith('http')).toList();
              final current = audio.currentTrack;
              if (queue.isEmpty || current == null) throw Exception('Coche des morceaux ou lance une lecture.');
              await sync.playThere(peer, queue,
                  startIndex: queue.indexWhere((t) => t.id == current.id).clamp(0, queue.length - 1),
                  position: audio.livePosition);
              await audio.pause();
            }
            return 'Lecture lancée sur ${peer.name}.';
          }),
        ),
      ]);
    }
    return Container(
      color: const Color(0xF0181210),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Wrap(spacing: 10, runSpacing: 8, alignment: WrapAlignment.center, children: buttons),
    );
  }
}

class _Item {
  final String id;
  final String title;
  final String artist;
  final String? album;
  const _Item(this.id, this.title, this.artist, this.album);
}

/// Liste regroupée par album, avec cases à cocher (par morceau et par album).
class _PlaylistItem {
  final String id;
  final String name;
  final String? emoji;
  final List<String> trackIds;
  const _PlaylistItem(this.id, this.name, this.emoji, this.trackIds);
}

class _TrackList extends StatelessWidget {
  final PlatineTheme theme;
  final List<_Item> items;
  final Set<String> selected;
  final void Function(Iterable<String> ids, bool on) onToggle;
  final Future<void> Function(int index)? onPlay;
  final List<_PlaylistItem> playlists;
  final Set<String> selectedPlaylists;
  final void Function(_PlaylistItem pl, bool on) onTogglePlaylist;

  const _TrackList({
    required this.theme,
    required this.items,
    required this.selected,
    required this.onToggle,
    required this.onPlay,
    required this.playlists,
    required this.selectedPlaylists,
    required this.onTogglePlaylist,
  });

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    final muted = theme.paper.withValues(alpha: 0.6);
    final allOn = items.isNotEmpty && items.every((t) => selected.contains(t.id));
    rows.add(CheckboxListTile(
      value: allOn,
      onChanged: (v) => onToggle(items.map((t) => t.id), v ?? false),
      title: Text('Tout sélectionner', style: theme.body(15, weight: FontWeight.w600)),
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: theme.neon,
    ));
    if (playlists.isNotEmpty) {
      rows.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
        child: Text('Playlists', style: theme.display(18)),
      ));
      final known = items.map((t) => t.id).toSet();
      for (final pl in playlists) {
        final n = pl.trackIds.where(known.contains).length;
        rows.add(CheckboxListTile(
          value: selectedPlaylists.contains(pl.id),
          onChanged: (v) => onTogglePlaylist(pl, v ?? false),
          title: Text('${pl.emoji != null ? '${pl.emoji} ' : ''}${pl.name}', style: theme.body(15)),
          subtitle: Text('$n morceau${n > 1 ? 'x' : ''} · recréée sur l\'autre appareil',
              style: theme.body(12, color: muted)),
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: theme.neon,
          dense: true,
        ));
      }
    }
    String? group;
    for (var i = 0; i < items.length; i++) {
      final t = items[i];
      final g = (t.album == null || t.album!.trim().isEmpty) ? 'Cassettes' : t.album!;
      if (g != group) {
        group = g;
        final ids = items.where((x) => ((x.album == null || x.album!.trim().isEmpty) ? 'Cassettes' : x.album!) == g);
        final on = ids.every((x) => selected.contains(x.id));
        rows.add(Padding(
          padding: const EdgeInsets.only(top: 10),
          child: CheckboxListTile(
            value: on,
            onChanged: (v) => onToggle(ids.map((x) => x.id).toList(), v ?? false),
            title: Text(g, style: theme.display(18)),
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: theme.neon,
            dense: true,
          ),
        ));
      }
      rows.add(ListTile(
        contentPadding: const EdgeInsets.only(left: 28, right: 8),
        leading: Checkbox(
          value: selected.contains(t.id),
          activeColor: theme.neon,
          onChanged: (v) => onToggle([t.id], v ?? false),
        ),
        title: Text(t.title, style: theme.body(15), maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(t.artist, style: theme.body(13, color: muted), maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: onPlay == null
            ? null
            : IconButton(
                tooltip: 'Écouter ici',
                icon: Icon(Icons.play_arrow_rounded, color: theme.neon),
                onPressed: () => onPlay!(i),
              ),
        onTap: () => onToggle([t.id], !selected.contains(t.id)),
      ));
    }
    rows.add(const SizedBox(height: 20));
    return ListView(children: rows);
  }
}

/// Affiche partout dans l'appli ce qui arrive des autres appareils
/// (morceaux reçus, lecture lancée à distance).
class SyncNotices extends StatefulWidget {
  final Widget child;
  const SyncNotices({super.key, required this.child});

  @override
  State<SyncNotices> createState() => _SyncNoticesState();
}

class _SyncNoticesState extends State<SyncNotices> {
  late final SyncService _sync = context.read<SyncService>();

  @override
  void initState() {
    super.initState();
    _sync.incoming.addListener(_show);
    // Android : lance le service qui garde la synchro active appli réduite.
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync.startBackground());
  }

  @override
  void dispose() {
    _sync.incoming.removeListener(_show);
    super.dispose();
  }

  void _show() {
    final msg = _sync.incoming.value;
    if (msg == null || !mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
    _sync.incoming.value = null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
