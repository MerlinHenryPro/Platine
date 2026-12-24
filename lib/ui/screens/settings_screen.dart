import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/crash_log.dart';
import '../../services/library_service.dart';
import '../../services/storage_service.dart';
import '../../services/taskbar_service.dart';
import '../../services/update_service.dart';
import '../../services/tag_writer.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import 'folders_screen.dart';
import 'metadata_screen.dart';
import 'player_screen.dart' show kCoverOnlyPref;
import 'taskbar_settings.dart';

/// Réglages : version, mise à jour et infos des morceaux.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const SettingsScreen());

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String? _status;
  String? _crash;
  UpdateInfo? _update;
  double? _progress;
  bool _busy = false;
  String? _fillStatus;
  double? _fillProgress;

  @override
  void initState() {
    super.initState();
    _update = context.read<UpdateService>().available.value;
    if (_update != null) _status = 'Version ${_update!.version} disponible.';
    // Windows : si la dernière mise à jour a échoué, on le dit ici.
    context.read<UpdateService>().lastWindowsUpdateError().then((err) {
      if (mounted && err != null) setState(() => _status = err);
    });
    if (Platform.isWindows) {
      final tb = context.read<TaskbarService>();
      tb.refresh();
      tb.detectFluentFlyout();
    }
    CrashLog.read().then((c) {
      if (mounted) setState(() => _crash = c);
    });
  }

  Future<void> _check() async {
    final updates = context.read<UpdateService>();
    setState(() {
      _busy = true;
      _status = 'Recherche…';
      _update = null;
    });
    try {
      final u = await updates.check();
      setState(() {
        _update = u;
        _status = u == null ? 'Platine est à jour.' : 'Version ${u.version} disponible.';
      });
    } catch (e) {
      setState(() => _status = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install() async {
    final u = _update;
    if (u == null) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _status = 'Téléchargement…';
    });
    try {
      await context.read<UpdateService>().downloadAndInstall(u, onProgress: (p) {
        if (!mounted) return;
        setState(() {
          _progress = p;
          // Windows : une fois téléchargée, Platine se ferme et se relance tout seul.
          if (p >= 1 && Platform.isWindows) _status = 'Installation… Platine va redémarrer.';
        });
      });
      setState(() => _status = 'Installation lancée.');
    } catch (e) {
      setState(() => _status = 'Échec : ${'$e'.replaceFirst('Exception: ', '')}');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _optimizeCovers() async {
    final lib = context.read<LibraryService>();
    var inFiles = true;
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialog) => AlertDialog(
          title: const Text('Optimiser toutes les pochettes ?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Les pochettes trop lourdes sont réduites à 800 px au plus. Les autres ne changent pas.\n\n'
                  'Platine garde les originales : « Restaurer les infos d\'avant », dans les infos d\'un morceau, '
                  'les remet en place.',
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: inFiles,
                  onChanged: (v) => setDialog(() => inFiles = v ?? true),
                  title: const Text('Remplacer aussi l\'image dans les fichiers audio'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Optimiser')),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;
    if (inFiles && lib.tracks.any(lib.needsFileAccess) && !await lib.hasFileWriteAccess()) {
      if (!mounted) return;
      await askFileWriteAccess(context);
    }
    await lib.optimizeAllCovers(writeToFiles: inFiles);
  }

  static String _coverBatchText(CoverBatch b) {
    if (b.running) {
      return b.cancelled ? 'Arrêt…' : 'Pochettes : ${b.done} sur ${b.total}';
    }
    final stopped = b.cancelled ? 'Arrêté. ' : '';
    if (b.covers == 0) return '${stopped}Aucune pochette à alléger.';
    final s = b.covers > 1 ? 's' : '';
    final mb = (b.savedBytes / (1 << 20)).toStringAsFixed(1).replaceAll('.', ',');
    return '$stopped${b.covers} pochette$s allégée$s ($mb Mo de moins), '
        'pour ${b.tracks} morceau${b.tracks > 1 ? 'x' : ''}.'
        '${b.notWritten > 0 ? ' ${b.notWritten} fichier${b.notWritten > 1 ? 's' : ''} non modifié${b.notWritten > 1 ? 's' : ''} '
            '(WAV, OGG, Opus, fichier protégé ou accès non autorisé).' : ''}';
  }

  Future<void> _autoFillAll() async {
    final lib = context.read<LibraryService>();
    final todo = lib.tracks.where(lib.needsInfo).toList();
    if (todo.isEmpty) {
      setState(() => _fillStatus = 'Tous les morceaux ont déjà leurs infos.');
      return;
    }
    if (todo.any(lib.needsFileAccess) && !await lib.hasFileWriteAccess()) {
      if (!mounted) return;
      await askFileWriteAccess(context);
      if (!mounted) return;
    }
    setState(() {
      _fillProgress = 0;
      _fillStatus = 'Recherche des infos de ${todo.length} morceaux…';
    });
    final n = await lib.autoFillMissing(todo, onProgress: (done, total) {
      if (mounted) setState(() => _fillProgress = total == 0 ? 1 : done / total);
    });
    if (!mounted) return;
    setState(() {
      _fillProgress = null;
      _fillStatus = '$n morceau${n > 1 ? 'x' : ''} complété${n > 1 ? 's' : ''} sur ${todo.length}. '
          'Les autres se modifient à la main (appui long ou clic droit sur un morceau).';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final card = BoxDecoration(
      color: const Color(0xFF221A16).withValues(alpha: 0.9),
      borderRadius: BorderRadius.circular(16),
    );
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
                  Text('Réglages', style: theme.display(28)),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                decoration: card,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Lecteur', style: theme.display(22)),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: lib.pref<bool>(kCoverOnlyPref) ?? false,
                      onChanged: (v) => lib.setPref(kCoverOnlyPref, v),
                      title: Text('Jaquette seule', style: theme.body(15)),
                      subtitle: Text(
                        'Affiche la pochette en grand au lieu de la platine ou du radiocassette.',
                        style: theme.body(13, color: theme.paper.withValues(alpha: 0.6)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Container(
                decoration: card,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Mises à jour', style: theme.display(22)),
                    const SizedBox(height: 4),
                    Text(
                      'Version installée : $installedVersionLabel  ·  dépôt $kGithubRepo',
                      style: theme.body(14, color: theme.paper.withValues(alpha: 0.6)),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        FilledButton(
                          onPressed: _busy ? null : _check,
                          child: const Text('Rechercher une mise à jour'),
                        ),
                        if (_update != null)
                          FilledButton.tonal(
                            onPressed: _busy ? null : _install,
                            child: const Text('Installer'),
                          ),
                      ],
                    ),
                    if (_progress != null) ...[
                      const SizedBox(height: 12),
                      LinearProgressIndicator(value: _progress! > 0 ? _progress : null),
                    ],
                    if (_status != null) ...[
                      const SizedBox(height: 12),
                      Text(_status!, style: theme.body(15)),
                    ],
                  ],
                ),
              ),
              if (Platform.isWindows) ...[
                const SizedBox(height: 14),
                TaskbarSettingsCard(decoration: card),
              ],
              const SizedBox(height: 14),
              Material(
                color: card.color,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
                  title: Text('Dossiers de musique', style: theme.display(22)),
                  subtitle: Text(
                    'Rescanner, ajouter ou ignorer des dossiers',
                    style: theme.body(14, color: theme.paper.withValues(alpha: 0.6)),
                  ),
                  trailing: Icon(Icons.chevron_right_rounded, color: theme.paper),
                  onTap: () => Navigator.of(context).push(FoldersScreen.route()),
                ),
              ),
              if (Platform.isAndroid) ...[
                const SizedBox(height: 14),
                StorageCard(decoration: card),
              ],
              if (_crash != null) ...[
                const SizedBox(height: 14),
                Container(
                  decoration: card,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Dernier plantage', style: theme.display(22)),
                      const SizedBox(height: 4),
                      Text('Copie ce rapport et envoie-le dans la conversation pour que je corrige.',
                          style: theme.body(14, color: theme.paper.withValues(alpha: 0.6))),
                      const SizedBox(height: 10),
                      Container(
                        constraints: const BoxConstraints(maxHeight: 180),
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(8)),
                        child: SingleChildScrollView(
                          child: SelectableText(_crash!, style: theme.body(12, color: theme.paper.withValues(alpha: 0.8))),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        children: [
                          FilledButton.tonal(
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: _crash!));
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(const SnackBar(content: Text('Rapport copié.')));
                            },
                            child: const Text('Copier'),
                          ),
                          TextButton(
                            onPressed: () async {
                              await CrashLog.clear();
                              if (mounted) setState(() => _crash = null);
                            },
                            child: const Text('Effacer'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Container(
                decoration: card,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Infos des morceaux', style: theme.display(22)),
                    const SizedBox(height: 4),
                    Text(
                      'Artiste, album, année, genre et pochette, trouvés sur MusicBrainz et iTunes. '
                      'Seuls les champs vides sont complétés, quand la correspondance est sûre.',
                      style: theme.body(14, color: theme.paper.withValues(alpha: 0.6)),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: lib.autoFillOnImport,
                      onChanged: lib.setAutoFillOnImport,
                      title: Text('Compléter automatiquement à l\'import', style: theme.body(15)),
                    ),
                    Text('Infos à compléter', style: theme.body(15)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final f in TagField.values)
                          FilterChip(
                            label: Text(f.label),
                            selected: lib.autoFillFields.contains(f),
                            onSelected: (on) {
                              final fields = lib.autoFillFields;
                              on ? fields.add(f) : fields.remove(f);
                              lib.setAutoFillFields(fields);
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (Platform.isAndroid)
                      FutureBuilder<bool>(
                        future: lib.hasFileWriteAccess(),
                        builder: (context, snap) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            snap.data == true ? Icons.check_circle_outline : Icons.lock_outline,
                            color: theme.paper,
                          ),
                          title: Text(
                            snap.data == true
                                ? 'Platine peut écrire les infos dans tes fichiers'
                                : 'Écrire les infos dans tes MP3/MP4',
                            style: theme.body(15),
                          ),
                          subtitle: snap.data == true
                              ? null
                              : Text('Demande l\'accès à tous les fichiers',
                                  style: theme.body(13, color: theme.paper.withValues(alpha: 0.6))),
                          trailing: snap.data == true
                              ? null
                              : TextButton(
                                  onPressed: () async {
                                    await askFileWriteAccess(context);
                                    if (mounted) setState(() {});
                                  },
                                  child: const Text('Autoriser'),
                                ),
                        ),
                      ),
                    FilledButton.tonal(
                      onPressed: _fillProgress != null ? null : _autoFillAll,
                      child: const Text('Compléter toute la collection'),
                    ),
                    if (_fillProgress != null) ...[
                      const SizedBox(height: 12),
                      LinearProgressIndicator(value: _fillProgress! > 0 ? _fillProgress : null),
                    ],
                    if (_fillStatus != null) ...[
                      const SizedBox(height: 12),
                      Text(_fillStatus!, style: theme.body(15)),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonal(
                          onPressed: lib.coverBatch?.running ?? false ? null : _optimizeCovers,
                          child: const Text('Optimiser toutes les pochettes pour mobile'),
                        ),
                        if (lib.coverBatch case final b? when b.running && !b.cancelled)
                          TextButton(onPressed: lib.cancelCoverBatch, child: const Text('Arrêter')),
                      ],
                    ),
                    if (lib.coverBatch case final b?) ...[
                      const SizedBox(height: 12),
                      if (b.running) LinearProgressIndicator(value: b.total == 0 ? null : b.done / b.total),
                      const SizedBox(height: 8),
                      Text(_coverBatchText(b), style: theme.body(15)),
                    ],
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

/// Android : ce qui prend de la place dans Platine, et bouton pour vider le cache.
class StorageCard extends StatefulWidget {
  final BoxDecoration decoration;
  const StorageCard({super.key, required this.decoration});

  @override
  State<StorageCard> createState() => _StorageCardState();
}

class _StorageCardState extends State<StorageCard> {
  late Future<List<StorageItem>> _usage = StorageService.usage();
  bool _clearing = false;

  Future<void> _clear() async {
    setState(() => _clearing = true);
    await StorageService.clearCache();
    if (!mounted) return;
    setState(() {
      _clearing = false;
      _usage = StorageService.usage();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final dim = theme.paper.withValues(alpha: 0.6);
    return Container(
      decoration: widget.decoration,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Stockage', style: theme.display(22)),
          const SizedBox(height: 4),
          Text(
            'Ce que Platine garde sur ce téléphone, en plus de l\'appli elle-même (environ 65 Mo).',
            style: theme.body(14, color: dim),
          ),
          const SizedBox(height: 10),
          FutureBuilder<List<StorageItem>>(
            future: _usage,
            builder: (context, snap) {
              if (!snap.hasData) return const LinearProgressIndicator();
              return Column(
                children: [
                  for (final i in snap.data!)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(i.label,
                                style: theme.body(15, color: i.outside ? dim : theme.paper)),
                          ),
                          Text(i.pretty, style: theme.body(15, color: i.outside ? dim : theme.paper)),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          FilledButton.tonal(
            onPressed: _clearing ? null : _clear,
            child: const Text('Vider le cache'),
          ),
        ],
      ),
    );
  }
}

/// Vérifie les mises à jour au démarrage, au retour dans l'appli et toutes les 3 h,
/// et affiche une notification (bandeau en haut de l'écran) quand une nouvelle version sort.
class UpdateChecker extends StatefulWidget {
  final Widget child;
  const UpdateChecker({super.key, required this.child});

  @override
  State<UpdateChecker> createState() => _UpdateCheckerState();
}

class _UpdateCheckerState extends State<UpdateChecker> with WidgetsBindingObserver {
  Timer? _timer;
  int _notifiedBuild = 0;
  DateTime _lastCheck = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    _timer = Timer.periodic(const Duration(hours: 3), (_) => _check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        DateTime.now().difference(_lastCheck) > const Duration(minutes: 30)) {
      _check();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (kBuildNumber == 0 || !mounted) return; // version de développement
    _lastCheck = DateTime.now();
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    try {
      final u = await context.read<UpdateService>().check();
      if (u == null || u.build == _notifiedBuild) return;
      _notifiedBuild = u.build;
      HapticFeedback.lightImpact();
      messenger.clearMaterialBanners();
      messenger.showMaterialBanner(MaterialBanner(
        backgroundColor: const Color(0xFF2A201B),
        leading: const Icon(Icons.system_update_rounded),
        content: Text('Nouvelle version de Platine disponible (${u.version}).'),
        actions: [
          TextButton(onPressed: messenger.hideCurrentMaterialBanner, child: const Text('Plus tard')),
          FilledButton(
            onPressed: () {
              messenger.hideCurrentMaterialBanner();
              nav.push(SettingsScreen.route());
            },
            child: const Text('Mettre à jour'),
          ),
        ],
      ));
    } catch (_) {
      // Pas de réseau : pas de notification.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Icône Réglages avec une pastille quand une mise à jour attend.
class SettingsButton extends StatelessWidget {
  final Color color;
  const SettingsButton({super.key, required this.color});

  @override
  Widget build(BuildContext context) {
    final updates = context.read<UpdateService>();
    return ValueListenableBuilder<UpdateInfo?>(
      valueListenable: updates.available,
      builder: (context, u, _) => IconButton(
        tooltip: u == null ? 'Réglages' : 'Réglages · mise à jour disponible',
        icon: Badge(isLabelVisible: u != null, child: Icon(Icons.tune_rounded, color: color)),
        onPressed: () => Navigator.of(context).push(SettingsScreen.route()),
      ),
    );
  }
}
