import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/sleeve.dart';
import '../models/track.dart';
import 'folder_scan.dart';
import 'cover_optimizer.dart';
import 'metadata_service.dart';
import 'storage_service.dart';
import 'tag_writer.dart';

/// La collection : import de fichiers locaux, lecture des tags,
/// regroupement en pochettes (albums/playlists) et cassettes (morceaux seuls).
class LibraryService extends ChangeNotifier {
  final Map<String, Track> _tracks = {};
  final List<Playlist> _playlists = [];
  late Directory _dataDir;
  bool loading = false;
  String? lastError;

  /// Recherche des infos manquantes en ligne à l'import (réglable).
  bool autoFillOnImport = true;
  final MetadataService metadata = MetadataService();
  bool _autoFilling = false;
  final List<Track> _fillQueue = [];

  List<Track> get tracks => _tracks.values.toList();

  /// Préférences d'affichage (onglet ouvert, tris…), gardées avec la bibliothèque.
  final Map<String, dynamic> _prefs = {};

  /// Infos de chaque morceau avant ses dernières modifications (les plus
  /// récentes en dernier), pour pouvoir revenir en arrière.
  final Map<String, List<Map<String, dynamic>>> _history = {};
  static const _historyDepth = 5;
  T? pref<T>(String key) => _prefs[key] is T ? _prefs[key] as T : null;
  Future<void> setPref(String key, Object? value) async {
    _prefs[key] = value;
    await _save();
    notifyListeners();
  }

  Future<void> init() async {
    _dataDir = await getApplicationSupportDirectory();
    await Directory('${_dataDir.path}/covers').create(recursive: true);
    var f = File('${_dataDir.path}/library.json');
    final tmp = File('${f.path}.tmp');
    if (!await f.exists() && await tmp.exists()) f = tmp;
    if (await f.exists()) {
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        for (final t in (j['tracks'] as List)) {
          final track = Track.fromJson(t as Map<String, dynamic>);
          _tracks[track.id] = track;
        }
        for (final t in (j['hiddenTracks'] as List? ?? [])) {
          final track = Track.fromJson(t as Map<String, dynamic>);
          _hidden[track.id] = track;
        }
        for (final p in (j['playlists'] as List? ?? [])) {
          _playlists.add(Playlist.fromJson(p as Map<String, dynamic>));
        }
        final settings = j['settings'] as Map<String, dynamic>? ?? {};
        autoFillOnImport = settings['autoFillOnImport'] as bool? ?? true;
        _prefs.addAll((settings['prefs'] as Map?)?.cast<String, dynamic>() ?? {});
        _guessFollowedFolders();
        final h = j['metaHistory'] as Map<String, dynamic>? ?? {};
        h.forEach((id, list) {
          if (list is List) _history[id] = [for (final e in list) (e as Map).cast<String, dynamic>()];
        });
      } catch (e) {
        lastError = 'Bibliothèque illisible : $e';
      }
    }
    notifyListeners();
  }

  /// Enregistrement de library.json, une écriture à la fois.
  /// Avant, chaque modification lançait sa propre écriture du fichier : en
  /// modifiant plusieurs morceaux d'affilée, elles se chevauchaient (fichier
  /// abîmé, mémoire qui grimpe). Maintenant, les demandes faites pendant une
  /// écriture sont regroupées en une seule écriture suivante.
  Future<void>? _saving;
  bool _dirty = false;

  Future<void> _save() {
    _dirty = true;
    return _saving ??= _flush();
  }

  Future<void> _flush() async {
    try {
      while (_dirty) {
        _dirty = false;
        final json = jsonEncode({
          'tracks': _tracks.values.map((t) => t.toJson()).toList(),
          'hiddenTracks': _hidden.values.map((t) => t.toJson()).toList(),
          'playlists': _playlists.map((p) => p.toJson()).toList(),
          'settings': {'autoFillOnImport': autoFillOnImport, 'prefs': _prefs},
          'metaHistory': _history,
        });
        // Fichier temporaire puis renommage : un plantage pendant l'écriture
        // ne peut plus laisser une bibliothèque à moitié écrite.
        final f = File('${_dataDir.path}/library.json');
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(json, flush: true);
        await tmp.rename(f.path);
      }
    } catch (e) {
      debugPrint('Bibliothèque non enregistrée : $e');
    } finally {
      _saving = null;
    }
  }

  // ---------- Import ----------

  Future<bool> _ensurePermission() async {
    if (!Platform.isAndroid) return true;
    // Android 13+ : READ_MEDIA_AUDIO ; avant : stockage.
    final audio = await Permission.audio.request();
    if (audio.isGranted) return true;
    final storage = await Permission.storage.request();
    return storage.isGranted;
  }

  /// Choisir des fichiers audio (toutes plateformes).
  Future<void> pickFiles() async => importPaths(await chooseFiles());

  /// Ouvre le sélecteur et renvoie les fichiers audio choisis, sans les importer.
  Future<List<String>> chooseFiles() async {
    if (Platform.isAndroid) await _ensurePermission();
    final files = await FilePicker.pickFiles(type: FileType.audio);
    var paths = files.map((f) => f.path).whereType<String>().toList();
    if (Platform.isAndroid) paths = await _adoptPickerCopies(paths);
    return paths;
  }

  // ---------- Copies du sélecteur (Android) ----------

  /// Le sélecteur Android recopie chaque morceau choisi dans le cache de l'appli,
  /// dans un nouveau dossier à chaque fois : ces copies s'accumulaient sans jamais
  /// être effacées, et Android peut aussi vider ce cache à tout moment (morceaux
  /// perdus). On garde le vrai fichier quand on le retrouve, sinon on range la
  /// copie dans le stockage de Platine ; le cache est ensuite vidé.
  Future<List<String>> _adoptPickerCopies(List<String> paths) async {
    final out = <String>[];
    _OriginalIndex? index;
    for (final p in paths) {
      if (!p.contains('/cache/file_picker/')) {
        out.add(p);
        continue;
      }
      index ??= await _OriginalIndex.build();
      out.add(await _adoptOne(p, index));
    }
    return out;
  }

  Future<String> _adoptOne(String copyPath, _OriginalIndex index) async {
    final copy = File(copyPath);
    try {
      if (!await copy.exists()) return copyPath;
      final original = await index.find(copy);
      if (original != null) {
        // Déjà dans la bibliothèque par son vrai chemin, ou nouveau : la copie ne sert plus.
        await copy.delete();
        return original;
      }
      final dir = Directory('${_dataDir.path}/platine_imported');
      await dir.create(recursive: true);
      final name = copyPath.split('/').last;
      var dest = File('${dir.path}/$name');
      var n = 1;
      while (await dest.exists()) {
        if (await dest.length() == await copy.length()) {
          await copy.delete();
          return dest.path;
        }
        final dot = name.lastIndexOf('.');
        dest = File(dot > 0
            ? '${dir.path}/${name.substring(0, dot)} ($n)${name.substring(dot)}'
            : '${dir.path}/$name ($n)');
        n++;
      }
      try {
        return (await copy.rename(dest.path)).path;
      } on FileSystemException {
        await copy.copy(dest.path);
        await copy.delete();
        return dest.path;
      }
    } catch (_) {
      return copyPath;
    }
  }

  /// Au lancement : fait passer les anciens morceaux importés par le sélecteur hors
  /// du cache, vide le cache du sélecteur et supprime les pochettes qui ne servent
  /// plus (chaque modification de pochette en créait une nouvelle).
  Future<void> tidyStorage() async {
    try {
      if (Platform.isAndroid) {
        final copies = _tracks.values.where((t) => t.path.contains('/cache/file_picker/')).toList();
        if (copies.isNotEmpty) {
          final index = await _OriginalIndex.build();
          var changed = false;
          for (final t in copies) {
            final dest = await _adoptOne(t.path, index);
            if (dest != t.path) {
              // Un même morceau importé deux fois : on garde une seule entrée.
              final dup = _tracks.values.where((o) => o.id != t.id && o.path == dest).firstOrNull;
              if (dup != null) {
                _tracks.remove(t.id);
                for (final pl in _playlists) {
                  final i = pl.trackIds.indexOf(t.id);
                  if (i >= 0) pl.trackIds[i] = dup.id;
                }
              } else {
                t.path = dest;
              }
              changed = true;
            }
          }
          if (changed) {
            await _save();
            notifyListeners();
          }
        }
        // Morceaux YouTube téléchargés par les anciennes versions dans le dossier privé
        // de l'appli : déplacés vers Musique/Platine (ils ne comptent plus dans sa taille).
        final private = (await StorageService.privateMusicDir()).path;
        var moved = false;
        for (final t in _tracks.values.where((t) => t.path.startsWith('$private/')).toList()) {
          final dest = await StorageService.moveToPublicMusic(t.path, artist: t.artist, title: t.title);
          if (dest == t.path) break; // dossier partagé inaccessible : on réessaiera au prochain lancement
          t.path = dest;
          moved = true;
        }
        if (moved) {
          await _save();
          notifyListeners();
        }
        // Plus aucun morceau ne dépend du cache du sélecteur : on le vide.
        if (!_tracks.values.any((t) => t.path.contains('/cache/file_picker/'))) {
          final cache = Directory('${(await getTemporaryDirectory()).path}/file_picker');
          if (await cache.exists()) await cache.delete(recursive: true);
        }
      }

      // Pochettes orphelines (âgées d'au moins une heure : une pochette toute neuve
      // peut appartenir à un téléchargement en cours).
      // Elles ne sont plus effacées tout de suite : elles passent dans
      // covers/retirees et restent au choix (« Pochettes de Platine ») 90 jours.
      _history.removeWhere((id, _) => !_tracks.containsKey(id) && !_hidden.containsKey(id));
      final used = {
        for (final t in [..._tracks.values, ..._hidden.values]) ?t.coverPath,
        for (final list in _history.values) ...list.map((e) => e['coverPath']).whereType<String>(),
      };
      final covers = Directory('${_dataDir.path}/covers');
      final retired = Directory('${covers.path}/retirees');
      if (await covers.exists()) {
        final limit = DateTime.now().subtract(const Duration(hours: 1));
        await for (final e in covers.list()) {
          if (e is! File || used.contains(e.path)) continue;
          if ((await e.lastModified()).isBefore(limit)) {
            await retired.create(recursive: true);
            final dest = File('${retired.path}/${e.uri.pathSegments.last}');
            if (await dest.exists()) {
              await e.delete();
            } else {
              await e.rename(dest.path);
              await dest.setLastModified(DateTime.now());
            }
          }
        }
      }
      if (await retired.exists()) {
        final purge = DateTime.now().subtract(const Duration(days: 90));
        await for (final e in retired.list()) {
          if (e is File && (await e.lastModified()).isBefore(purge)) await e.delete();
        }
      }
    } catch (e) {
      debugPrint('Nettoyage du stockage : $e');
    }
  }

  /// Choisir un dossier : il est analysé (sous-dossiers compris) puis suivi,
  /// c'est-à-dire relu à chaque rescan. null si rien n'a été choisi.
  Future<ScanResult?> pickFolder() async {
    if (!await _ensurePermission()) {
      lastError = 'Permission refusée pour lire la musique.';
      notifyListeners();
      return ScanResult(error: lastError);
    }
    final dir = await chooseFolder('Dossier de musique');
    return dir == null ? null : followFolder(dir);
  }

  /// Droit de lire la musique du téléphone (toujours accordé sur PC).
  Future<bool> ensureReadAccess() => _ensurePermission();

  /// Le fichier de [t] a été remplacé par une version convertie : le morceau garde
  /// son identité (playlists, paroles, historique) et pointe vers le nouveau fichier.
  Future<void> replaceFile(Track t, String path) async {
    t.path = path;
    await _save();
    notifyListeners();
  }

  /// Sélecteur de dossier du système.
  Future<String?> chooseFolder(String title) =>
      // ignore: deprecated_member_use
      FilePicker.getDirectoryPath(dialogTitle: title);

  /// Ajoute des fichiers précis à la collection.
  Future<void> importPaths(List<String> paths) => _importPaths(paths);

  Future<List<Track>> _importPaths(List<String> paths) async {
    if (paths.isEmpty) return const [];
    loading = true;
    notifyListeners();
    final added = <Track>[];
    try {
      final known = {for (final t in _tracks.values) pathKey(t.path)};
      final removed = _strings(_removedPref).toSet();
      final before = removed.length;
      for (final (i, p) in paths.indexed) {
        scanProgress.value = (i, paths.length);
        removed.remove(p); // ajouté exprès : il n'est plus « retiré »
        if (!known.add(pathKey(p))) continue;
        final t = await _readTrack(_freeId(p), p);
        _hidden.remove(t.id);
        _tracks[t.id] = t;
        added.add(t);
      }
      if (removed.length != before) _prefs[_removedPref] = removed.toList();
    } finally {
      loading = false;
      scanProgress.value = null;
    }
    await _save();
    notifyListeners();
    if (autoFillOnImport) _queueAutoFill(added);
    return added;
  }

  /// Identifiant d'un nouveau morceau : le hash de son chemin, sauf s'il est déjà
  /// pris par un morceau qui se trouvait là avant d'être déplacé.
  String _freeId(String path) {
    var seed = path;
    while (true) {
      final id = sha1.convert(utf8.encode(seed)).toString().substring(0, 16);
      final owner = _tracks[id] ?? _hidden[id];
      if (owner == null || pathKey(owner.path) == pathKey(path)) return id;
      seed = '$seed#';
    }
  }

  // ---------- Dossiers suivis et ignorés ----------

  static const _followedPref = 'musicFolders';
  static const _ignoredPref = 'ignoredFolders';

  /// Chemins des morceaux retirés à la main : un rescan ne les remet pas.
  static const _removedPref = 'removedPaths';

  /// Morceaux des dossiers ignorés : cachés, mais gardés avec leurs infos et leur
  /// place dans les playlists pour le jour où le dossier est repris.
  final Map<String, Track> _hidden = {};

  /// Avancement de la lecture des nouveaux morceaux (fait, total).
  final ValueNotifier<(int, int)?> scanProgress = ValueNotifier(null);

  List<String> _strings(String key) => (_prefs[key] as List?)?.whereType<String>().toList() ?? [];

  List<String> get followedFolders => _strings(_followedPref);
  List<String> get ignoredFolders => _strings(_ignoredPref);
  int get removedCount => _strings(_removedPref).length;
  FolderRules get _rules => FolderRules(followed: followedFolders, ignored: ignoredFolders);

  int hiddenIn(String dir) => _hidden.values.where((t) => isInside(t.path, dir)).length;
  int tracksIn(String dir) => _tracks.values.where((t) => isInside(t.path, dir)).length;

  /// Première ouverture depuis que Platine retient les dossiers : on les déduit
  /// des morceaux déjà présents.
  void _guessFollowedFolders() {
    if (_prefs.containsKey(_followedPref) || _tracks.isEmpty || Platform.isIOS) return;
    _prefs[_followedPref] = guessFolders([
      for (final t in _tracks.values)
        if (!t.path.startsWith('http') &&
            !isInside(t.path, _dataDir.path) &&
            (!Platform.isAndroid || _isSharedStorage(t.path)))
          t.folder,
    ]);
  }

  /// Suit un dossier (ou reprend un dossier ignoré) et l'analyse.
  Future<ScanResult> followFolder(String dir) async {
    // Le sélecteur Android renvoie « / » pour un dossier auquel il n'a pas accès.
    if (pathKey(dir).isEmpty) return const ScanResult(error: 'Ce dossier n\'est pas accessible, choisis-en un autre.');
    if (loading) return const ScanResult(error: 'Une analyse est déjà en cours.');
    final ignored = ignoredFolders..removeWhere((d) => pathKey(d) == pathKey(dir));
    var followed = followedFolders;
    if (!FolderRules(followed: followed, ignored: ignored).isFollowed(dir)) followed.add(dir);
    // Un dossier déjà couvert par un autre n'a pas besoin de sa propre ligne.
    followed = [
      for (final d in followed)
        if (!FolderRules(
          followed: [for (final o in followed) if (pathKey(o) != pathKey(d)) o],
          ignored: ignored,
        ).isFollowed(d))
          d,
    ];
    _prefs[_followedPref] = followed;
    _prefs[_ignoredPref] = ignored;
    // Choisi exprès : les morceaux retirés à la main y reviennent aussi.
    _prefs[_removedPref] = _strings(_removedPref)..removeWhere((p) => isInside(p, dir));

    final rules = _rules;
    final paths = {for (final t in _tracks.values) pathKey(t.path)};
    for (final t in _hidden.values.where((t) => !rules.isIgnored(t.path)).toList()) {
      _hidden.remove(t.id);
      if (!_tracks.containsKey(t.id) && paths.add(pathKey(t.path))) _tracks[t.id] = t;
    }
    await _save();
    notifyListeners();
    return _scan([dir]);
  }

  /// Ne plus regarder dans ce dossier (ni ses sous-dossiers). Ses morceaux quittent
  /// la collection ; les fichiers ne sont pas touchés. Renvoie le nombre de morceaux
  /// cachés, et de quoi tout remettre exactement comme avant (« Annuler »).
  Future<({int hidden, Future<void> Function() undo})> ignoreFolder(String dir) async {
    if (pathKey(dir).isEmpty) return (hidden: 0, undo: () async {});
    final before = _rules;
    _prefs[_followedPref] = followedFolders..removeWhere((d) => isInside(d, dir));
    _prefs[_ignoredPref] = [
      for (final d in ignoredFolders)
        if (!isInside(d, dir)) d,
      dir,
    ];
    final gone = _tracks.values.where((t) => !t.path.startsWith('http') && isInside(t.path, dir)).toList();
    for (final t in gone) {
      _tracks.remove(t.id);
      _hidden[t.id] = t;
    }
    await _save();
    notifyListeners();
    return (
      hidden: gone.length,
      undo: () async {
        _prefs[_followedPref] = before.followed;
        _prefs[_ignoredPref] = before.ignored;
        for (final t in gone) {
          if (_hidden.remove(t.id) != null) _tracks[t.id] = t;
        }
        await _save();
        notifyListeners();
      },
    );
  }

  /// Oublie les retraits faits à la main : le prochain rescan remet ces morceaux.
  Future<void> forgetRemoved() => setPref(_removedPref, <String>[]);

  /// Relit tous les dossiers suivis : ajoute les nouveaux morceaux, retrouve ceux
  /// qui ont changé de dossier, et signale les fichiers disparus.
  Future<ScanResult> rescan() async {
    if (loading) return const ScanResult(error: 'Une analyse est déjà en cours.');
    if (!await _ensurePermission()) return const ScanResult(error: 'Permission refusée pour lire la musique.');
    if (followedFolders.isEmpty) return const ScanResult(error: 'Aucun dossier suivi : ajoute d\'abord un dossier.');
    return _scan(followedFolders);
  }

  Future<ScanResult> _scan(List<String> dirs) async {
    loading = true;
    notifyListeners();
    try {
      final rules = _rules;
      final walk = await walkFolders(FolderRules(followed: dirs, ignored: rules.ignored));
      final found = {for (final p in walk.files) pathKey(p)};
      final known = {for (final t in _tracks.values) pathKey(t.path)};
      final removed = _strings(_removedPref).toSet();
      final fresh = [
        for (final p in walk.files)
          if (!known.contains(pathKey(p)) && !removed.contains(p) && !rules.isIgnored(p)) p,
      ];

      final missing = <Track>[];
      for (final t in _tracks.values.toList()) {
        if (t.path.startsWith('http') || found.contains(pathKey(t.path))) continue;
        if (!dirs.any((d) => isInside(t.path, d)) || walk.unreadable.any((d) => isInside(t.path, d))) continue;
        if (!await File(t.path).exists()) missing.add(t);
      }

      final moved = await _relinkMoved(fresh, missing);
      if (moved > 0) await _save();
      final added = await _importPaths(fresh);
      return ScanResult(added: added.length, moved: moved, missing: missing, unreachable: walk.unreadable);
    } catch (e) {
      return ScanResult(error: 'Analyse interrompue : $e');
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Rattache les nouveaux fichiers aux morceaux qu'on connaît déjà : fichier changé
  /// de dossier (même nom, même durée), ou original d'une copie du sélecteur Android
  /// (même nom, même taille). Retire de [fresh] et [missing] ceux qui sont rattachés.
  Future<int> _relinkMoved(List<String> fresh, List<Track> missing) async {
    String name(String p) => pathKey(p).split('/').last;
    final byName = <String, List<Track>>{};
    for (final t in [...missing, ..._tracks.values.where((t) => _isPickerCopy(t.path))]) {
      byName.putIfAbsent(name(t.path), () => []).add(t);
    }
    if (byName.isEmpty) return 0;
    var moved = 0;
    for (final p in fresh.toList()) {
      final candidates = byName[name(p)];
      if (candidates == null || candidates.isEmpty) continue;
      Track? match;
      int? duration;
      for (final t in candidates) {
        if (_isPickerCopy(t.path)) {
          final copy = File(t.path);
          if (await copy.exists() && await copy.length() == await File(p).length()) match = t;
        } else {
          duration ??= (await _readTrack(t.id, p)).durationMs;
          if (duration > 0 && (duration - t.durationMs).abs() <= 2000) match = t;
        }
        if (match != null) break;
      }
      if (match == null) continue;
      candidates.remove(match);
      match.path = p;
      missing.remove(match);
      fresh.remove(p);
      moved++;
    }
    return moved;
  }

  /// Retire d'un coup des morceaux dont le fichier a disparu.
  Future<void> removeMissing(List<Track> tracks) async {
    for (final t in tracks) {
      _forget(t);
    }
    await _save();
    notifyListeners();
  }

  void _forget(Track t) {
    _tracks.remove(t.id);
    _history.remove(t.id);
    for (final p in _playlists) {
      p.trackIds.remove(t.id);
    }
  }

  Future<Track> _readTrack(String id, String path) async {
    final fileName = path.split(Platform.pathSeparator).last;
    final fallbackTitle = fileName.contains('.') ? fileName.substring(0, fileName.lastIndexOf('.')) : fileName;
    try {
      // Lecture des tags hors du fil de l'interface : sur un gros import, elle
      // bloquait l'écran (écran figé ou noir, puis « l'appli ne répond pas »).
      final m = await Isolate.run(() => readMetadata(File(path), getImage: true));
      String? coverPath;
      if (m.pictures.isNotEmpty) {
        final pic = m.pictures.first;
        final ext = pic.mimetype.contains('png') ? 'png' : 'jpg';
        // Pochette nommée d'après son contenu : deux images identiques partagent
        // le même fichier, mais une jaquette ne s'impose jamais à un autre morceau.
        final key = sha1.convert(pic.bytes).toString().substring(0, 16);
        final f = File('${_dataDir.path}/covers/$key.$ext');
        if (!await f.exists()) await f.writeAsBytes(pic.bytes);
        coverPath = f.path;
      }
      return Track(
        id: id,
        path: path,
        title: (m.title?.trim().isNotEmpty ?? false) ? m.title!.trim() : fallbackTitle,
        artist: (m.artist?.trim().isNotEmpty ?? false) ? m.artist!.trim() : 'Artiste inconnu',
        album: m.album?.trim(),
        albumArtist: m.albumArtist?.trim(),
        trackNumber: m.trackNumber,
        year: m.year?.year,
        genre: m.genres.isEmpty ? null : m.genres.first,
        durationMs: m.duration?.inMilliseconds ?? 0,
        coverPath: coverPath,
      );
    } catch (_) {
      // Tags illisibles : le morceau devient une cassette « sans étiquette ».
      return Track(id: id, path: path, title: fallbackTitle, artist: 'Artiste inconnu');
    }
  }

  /// Ajoute un morceau déjà prêt (ex. téléchargé depuis YouTube).
  Future<void> addTrack(Track t) async {
    _hidden.remove(t.id);
    // Un rescan a pu trouver le fichier pendant son téléchargement : une seule entrée.
    for (final o in _tracks.values.where((o) => o.id != t.id && o.path == t.path).toList()) {
      _tracks.remove(o.id);
      for (final p in _playlists) {
        final i = p.trackIds.indexOf(o.id);
        if (i >= 0) p.trackIds[i] = t.id;
      }
    }
    _tracks[t.id] = t;
    await _save();
    notifyListeners();
    if (autoFillOnImport) _queueAutoFill([t]);
  }

  Track? byId(String id) => _tracks[id];

  // ---------- Métadonnées ----------

  Future<void> setAutoFillOnImport(bool v) async {
    autoFillOnImport = v;
    await _save();
    notifyListeners();
  }

  /// Range une pochette dans le cache (nommée d'après son contenu).
  Future<String> _storeCover(Uint8List bytes) async {
    final isPng = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
    final key = sha1.convert(bytes).toString().substring(0, 16);
    final f = File('${_dataDir.path}/covers/$key.${isPng ? 'png' : 'jpg'}');
    if (!await f.exists()) await f.writeAsBytes(bytes);
    return f.path;
  }

  /// Toutes les pochettes gardées par Platine (celles des morceaux et celles
  /// retirées ces derniers mois), les plus récentes d'abord.
  Future<List<File>> storedCovers() async {
    final out = <(File, DateTime)>[];
    for (final d in [Directory('${_dataDir.path}/covers'), Directory('${_dataDir.path}/covers/retirees')]) {
      if (!await d.exists()) continue;
      await for (final e in d.list()) {
        if (e is File) out.add((e, await e.lastModified()));
      }
    }
    out.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final e in out) e.$1];
  }

  static Map<String, dynamic> _snapshot(Track t) => {
    'title': t.title,
    'artist': t.artist,
    'album': t.album,
    'albumArtist': t.albumArtist,
    'trackNumber': t.trackNumber,
    'year': t.year,
    'genre': t.genre,
    'coverPath': t.coverPath,
  };

  static bool _sameInfo(Map<String, dynamic> a, Map<String, dynamic> b) =>
      a.keys.every((k) => k == 'at' || a[k] == b[k]);

  /// Le morceau a-t-il des infos d'avant une modification à restaurer ?
  bool canRestore(Track t) => _history[t.id]?.isNotEmpty ?? false;

  /// Date de la dernière modification qu'on peut annuler.
  DateTime? lastEditOf(Track t) {
    final at = _history[t.id]?.lastOrNull?['at'];
    return at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null;
  }

  /// Remet les infos (et la pochette) d'avant la dernière modification.
  /// Plusieurs appels successifs remontent plus loin (jusqu'à 5 modifications).
  Future<String?> restorePrevious(List<Track> tracks, {bool writeToFile = true}) async {
    final restored = <Track>[];
    for (final t in tracks) {
      final list = _history[t.id];
      if (list == null || list.isEmpty) continue;
      final s = list.removeLast();
      if (list.isEmpty) _history.remove(t.id);
      t.title = s['title'] as String? ?? t.title;
      t.artist = s['artist'] as String? ?? 'Artiste inconnu';
      t.album = s['album'] as String?;
      t.albumArtist = s['albumArtist'] as String?;
      t.trackNumber = s['trackNumber'] as int?;
      t.year = s['year'] as int?;
      t.genre = s['genre'] as String?;
      final cover = s['coverPath'] as String?;
      // Pochette passée entre-temps dans les pochettes retirées : on la reprend.
      t.coverPath = cover == null ? null : await _bringBackCover(cover);
      restored.add(t);
    }
    if (restored.isEmpty) return null;
    await _save();
    notifyListeners();
    if (!writeToFile) return null;
    final errors = <String>[];
    for (final t in restored) {
      final err = await _writeAll(t, await _editOf(t, TagField.values.toSet()));
      if (err != null) errors.add(err);
    }
    return errors.isEmpty ? null : errors.first;
  }

  Future<String?> _bringBackCover(String path) async {
    if (await File(path).exists()) return path;
    final name = path.split(Platform.pathSeparator).last.split('/').last;
    final retired = File('${_dataDir.path}/covers/retirees/$name');
    if (!await retired.exists()) return null;
    final dest = '${_dataDir.path}/covers/$name';
    await retired.rename(dest);
    return dest;
  }

  Future<Uint8List?> _readCover(String path) async {
    try {
      return await File(path).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// Édition manuelle (ou validation d'une proposition en ligne).
  /// Les champs à null ne changent pas ; une chaîne vide efface le champ.
  /// Si [writeToFile], les champs donnés sont aussi écrits dans le fichier (MP3,
  /// MP4/M4A, FLAC…) ; les autres infos du fichier ne sont pas touchées.
  /// Renvoie un message d'erreur si l'écriture dans le fichier a échoué.
  Future<String?> editTracks(
    List<Track> tracks, {
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? trackNumber,
    String? year,
    String? genre,
    Uint8List? coverBytes,
    bool removeCover = false,
    bool writeToFile = true,
  }) async {
    String? coverPath;
    if (coverBytes != null) coverPath = await _storeCover(coverBytes);
    String? clean(String v) => v.trim().isEmpty ? null : v.trim();
    // Pochette de chaque album avant la modification : un morceau sans pochette
    // à lui affichait celle de son album (prise sur un autre morceau). S'il
    // change d'album, il l'emporte avec lui au lieu de se retrouver sans rien.
    final albumCovers = <String, String>{};
    for (final t in _tracks.values) {
      final k = t.albumGroupKey;
      if (k != null && t.coverPath != null) albumCovers.putIfAbsent(k, () => t.coverPath!);
    }
    final inherited = <String, String>{};
    for (final t in tracks) {
      final before = _snapshot(t);
      final oldKey = t.albumGroupKey;
      if (title != null && title.trim().isNotEmpty) t.title = title.trim();
      if (artist != null) t.artist = clean(artist) ?? 'Artiste inconnu';
      if (album != null) t.album = clean(album);
      if (albumArtist != null) t.albumArtist = clean(albumArtist);
      if (trackNumber != null) t.trackNumber = int.tryParse(trackNumber.trim());
      if (year != null) t.year = int.tryParse(year.trim());
      if (genre != null) t.genre = clean(genre);
      if (coverPath != null) t.coverPath = coverPath;
      if (removeCover) t.coverPath = null;
      if (!removeCover && t.coverPath == null && oldKey != null && t.albumGroupKey != oldKey) {
        final c = albumCovers[oldKey];
        if (c != null) t.coverPath = inherited[t.id] = c;
      }
      // On garde les infos d'avant, pour « Restaurer les infos d'avant ».
      if (!_sameInfo(before, _snapshot(t))) {
        final list = _history.putIfAbsent(t.id, () => []);
        list.add({...before, 'at': DateTime.now().millisecondsSinceEpoch});
        if (list.length > _historyDepth) list.removeAt(0);
      }
    }
    await _save();
    notifyListeners();
    if (!writeToFile) return null;

    final fields = {
      if (title != null) TagField.title,
      if (artist != null) TagField.artist,
      if (album != null) TagField.album,
      if (albumArtist != null) TagField.albumArtist,
      if (trackNumber != null) TagField.trackNumber,
      if (year != null) TagField.year,
      if (genre != null) TagField.genre,
      if (coverBytes != null || removeCover) TagField.cover,
    };
    final errors = <String>[];
    for (final t in tracks) {
      final edit = await _editOf(t, {...fields, if (inherited.containsKey(t.id)) TagField.cover});
      final err = await _writeAll(t, edit);
      if (err != null) errors.add(err);
    }
    return errors.isEmpty ? null : errors.first;
  }

  /// Les infos actuelles de [t], limitées aux champs [fields].
  Future<TagEdit> _editOf(Track t, Set<TagField> fields) async {
    final cover = fields.contains(TagField.cover) && t.coverPath != null ? await _readCover(t.coverPath!) : null;
    return TagEdit(
      // Pochette introuvable sur le disque : on ne touche pas à celle du fichier.
      {...fields}..removeWhere((f) => f == TagField.cover && t.coverPath != null && cover == null),
      title: t.title,
      artist: t.artist == 'Artiste inconnu' ? null : t.artist,
      album: t.album,
      albumArtist: t.albumArtist,
      trackNumber: t.trackNumber,
      year: t.year,
      genre: t.genre,
      cover: cover,
    );
  }

  /// Écrit les tags du morceau dans son fichier (et dans l'original, pour une
  /// copie du sélecteur Android).
  Future<String?> _writeAll(Track t, TagEdit edit) async {
    if (t.path.startsWith('http') || edit.fields.isEmpty) return null;
    final canWriteShared = await hasFileWriteAccess();
    // Copie faite par le sélecteur Android : on écrit aussi dans le fichier d'origine.
    final original = _isPickerCopy(t.path) ? await _findOriginal(t.path) : null;
    String? error;
    for (final path in [t.path, ?original]) {
      if (Platform.isAndroid && _isSharedStorage(path) && !canWriteShared) {
        await _rememberPending(t, edit.fields);
        error ??= 'Infos enregistrées dans Platine. Elles seront écrites dans le fichier dès que '
            'tu autorises Platine à modifier tes fichiers (Réglages > Infos des morceaux).';
        continue;
      }
      final err = await _writeTags(path, edit);
      error ??= err;
    }
    return error;
  }

  // ---------- Pochettes allégées en masse ----------

  /// Optimisation en cours ou terminée (gardée ici : elle continue si on quitte l'écran).
  CoverBatch? coverBatch;

  /// Allège pour mobile les pochettes de toute la collection. Les originales
  /// restent disponibles (« Restaurer les infos d'avant », « Pochettes de Platine »).
  /// Si [writeToFiles], l'image contenue dans chaque fichier est aussi remplacée.
  Future<void> optimizeAllCovers({bool writeToFiles = true}) async {
    if (coverBatch?.running ?? false) return;
    // Une image partagée par tout un album n'est traitée qu'une fois.
    final byCover = <String, List<Track>>{};
    for (final t in _tracks.values) {
      if (t.coverPath != null) byCover.putIfAbsent(t.coverPath!, () => []).add(t);
    }
    final batch = coverBatch = CoverBatch(byCover.length);
    notifyListeners();
    try {
      for (final MapEntry(key: path, value: group) in byCover.entries) {
        if (batch.cancelled) break;
        final source = await _readCover(path);
        final o = source == null ? null : await CoverOptimizer.optimize(source);
        // Morceau retiré ou pochette changée entre-temps : on n'y touche pas.
        final tracks = group.where((t) => identical(_tracks[t.id], t) && t.coverPath == path).toList();
        if (o != null && tracks.isNotEmpty) {
          await editTracks(tracks, coverBytes: o.bytes, writeToFile: false);
          batch.covers++;
          batch.tracks += tracks.length;
          batch.savedBytes += o.before.bytes - o.after.bytes;
          if (writeToFiles) {
            for (final t in tracks) {
              final err = await _writeAll(t, await _editOf(t, {TagField.cover}));
              if (err != null) {
                batch.notWritten++;
                debugPrint(err);
              }
            }
          }
        }
        batch.done++;
        notifyListeners();
      }
    } finally {
      batch.running = false;
      notifyListeners();
    }
  }

  void cancelCoverBatch() {
    coverBatch?.cancelled = true;
    notifyListeners();
  }

  // ---------- Écritures en attente de l'autorisation ----------

  static const _pendingPref = 'pendingTags';

  Future<void> _rememberPending(Track t, Set<TagField> fields) async {
    final all = Map<String, dynamic>.of(pref<Map>(_pendingPref)?.cast<String, dynamic>() ?? {});
    all[t.id] = {...?(all[t.id] as List?)?.cast<String>(), for (final f in fields) f.name}.toList();
    _prefs[_pendingPref] = all;
    await _save();
  }

  /// Écrit dans les fichiers les infos gardées de côté faute d'autorisation.
  Future<void> writePendingTags() async {
    if (_prefs[_pendingPref] == null || !await hasFileWriteAccess()) return;
    final all = pref<Map>(_pendingPref)?.cast<String, dynamic>();
    _prefs.remove(_pendingPref);
    await _save();
    for (final e in (all ?? const <String, dynamic>{}).entries) {
      final t = _tracks[e.key];
      if (t == null) continue;
      final names = (e.value as List).cast<String>();
      final err = await _writeAll(t, await _editOf(t, {for (final f in TagField.values) if (names.contains(f.name)) f}));
      if (err != null) debugPrint(err);
    }
  }

  // ---------- Droit de modifier les fichiers (Android) ----------

  /// Fichier dans le stockage partagé (Musique, Téléchargements…), pas dans l'espace de Platine.
  static bool _isSharedStorage(String path) =>
      path.startsWith('/storage/') && !path.contains('/Android/data/');

  /// Le sélecteur de fichiers Android travaille sur une copie dans le cache de l'appli.
  /// (ou une copie rangée dans Platine/importés quand l'original est introuvable).
  static bool _isPickerCopy(String path) =>
      Platform.isAndroid && (path.contains('/cache/file_picker/') || path.contains('/platine_imported/'));

  /// Retrouve le vrai fichier d'une copie du sélecteur (même nom, même taille)
  /// dans les dossiers de musique habituels. Demande l'accès aux fichiers.
  Future<String?> _findOriginal(String copyPath) async {
    if (!await hasFileWriteAccess()) return null;
    final copy = File(copyPath);
    if (!await copy.exists()) return null;
    final name = copyPath.split('/').last;
    final size = await copy.length();
    const roots = ['Music', 'Download', 'Downloads', 'Documents', 'Audiobooks', 'Podcasts', 'Recordings', 'DCIM', 'Movies'];
    for (final r in roots) {
      final dir = Directory('/storage/emulated/0/$r');
      if (!await dir.exists()) continue;
      try {
        await for (final e in dir.list(recursive: true, followLinks: false)) {
          if (e is File && e.path.endsWith('/$name') && await e.length() == size) return e.path;
        }
      } catch (_) {
        // Dossier illisible : on passe au suivant.
      }
    }
    return null;
  }

  /// Écrire les infos de ce morceau demande-t-il l'accès aux fichiers du téléphone ?
  bool needsFileAccess(Track t) =>
      Platform.isAndroid && (_isSharedStorage(t.path) || _isPickerCopy(t.path));

  /// Platine peut-il modifier les MP3/MP4 du téléphone ?
  Future<bool> hasFileWriteAccess() async {
    if (!Platform.isAndroid) return true;
    if (await Permission.manageExternalStorage.isGranted) return true;
    // Android 10 et avant : la permission « stockage » suffit.
    return await _androidSdk() < 30 && await Permission.storage.isGranted;
  }

  /// Demande le droit de modifier les fichiers. Sur Android 11+, ouvre l'écran
  /// système « Accès à tous les fichiers » où il faut activer Platine.
  Future<bool> requestFileWriteAccess() async {
    if (!Platform.isAndroid) return true;
    if (await hasFileWriteAccess()) return true;
    if (await _androidSdk() >= 30) {
      await Permission.manageExternalStorage.request();
    } else {
      await Permission.storage.request();
    }
    final ok = await hasFileWriteAccess();
    if (ok) unawaited(writePendingTags());
    notifyListeners();
    return ok;
  }

  int? _sdk;
  Future<int> _androidSdk() async {
    if (_sdk != null) return _sdk!;
    // « Linux localhost 4.14… » ne donne pas le SDK : on le lit dans les propriétés système.
    try {
      final r = await Process.run('getprop', ['ro.build.version.sdk']);
      _sdk = int.tryParse('${r.stdout}'.trim());
    } catch (_) {}
    return _sdk ??= 33;
  }

  /// Réécrit les tags du fichier, hors du fil de l'interface.
  /// Les réécritures passent une par une : plusieurs modifications rapprochées
  /// en lançaient autant à la fois.
  Future<String?> _writeTags(String path, TagEdit edit) {
    final done = _tagWrites.then((_) async {
      final name = path.split(Platform.pathSeparator).last;
      try {
        await _runTagWrite(path, edit);
        return null;
      } on UnsupportedTagFormat catch (e) {
        return 'Infos enregistrées dans Platine, mais pas dans « $name » : $e.';
      } on FileSystemException catch (e) {
        final why = e.osError?.message ?? e.message;
        return 'Infos enregistrées dans Platine, mais « $name » ne peut pas être modifié ($why). '
            'S\'il est en cours de lecture ou en lecture seule, change ça puis réessaie.';
      } catch (e) {
        return 'Infos enregistrées dans Platine, mais pas dans le fichier « $name » ($e).';
      }
    });
    _tagWrites = done.then((_) {});
    return done;
  }

  // Statique : l'isolat ne doit pas emporter toute la bibliothèque avec lui.
  static Future<void> _runTagWrite(String path, TagEdit edit) =>
      Isolate.run(() => writeTagsToFile(File(path), edit));

  Future<void> _tagWrites = Future.value();

  /// Champs que le remplissage automatique a le droit de compléter (tous par défaut).
  Set<TagField> get autoFillFields {
    final names = pref<List>('autoFillFields');
    return {for (final f in TagField.values) if (names == null || names.contains(f.name)) f};
  }

  Future<void> setAutoFillFields(Set<TagField> fields) =>
      setPref('autoFillFields', [for (final f in fields) f.name]);

  /// Un morceau a-t-il besoin d'être complété ?
  bool needsInfo(Track t) {
    final f = autoFillFields;
    return (f.contains(TagField.artist) && t.artist == 'Artiste inconnu') ||
        (f.contains(TagField.album) && t.isLoose) ||
        (f.contains(TagField.cover) && t.coverPath == null) ||
        (f.contains(TagField.year) && t.year == null) ||
        (f.contains(TagField.genre) && t.genre == null);
  }

  /// Remplissage automatique : cherche en ligne et complète uniquement
  /// les champs vides, quand la correspondance est sûre.
  /// Renvoie le nombre de morceaux complétés.
  Future<int> autoFillMissing(
    List<Track> tracks, {
    void Function(int done, int total)? onProgress,
    bool writeToFile = true,
  }) async {
    var filled = 0;
    final todo = tracks.where(needsInfo).toList();
    final coverCache = <String, Uint8List?>{};
    for (var i = 0; i < todo.length; i++) {
      onProgress?.call(i, todo.length);
      if (!_tracks.containsKey(todo[i].id)) continue;
      if (await _autoFillOne(todo[i], coverCache, writeToFile)) filled++;
    }
    onProgress?.call(todo.length, todo.length);
    return filled;
  }

  /// File d'attente du remplissage en arrière-plan après un import.
  void _queueAutoFill(List<Track> tracks) {
    _fillQueue.addAll(tracks.where(needsInfo));
    if (_autoFilling) return;
    _autoFilling = true;
    () async {
      final coverCache = <String, Uint8List?>{};
      try {
        while (_fillQueue.isNotEmpty) {
          final t = _fillQueue.removeAt(0);
          if (_tracks.containsKey(t.id)) await _autoFillOne(t, coverCache, true);
        }
      } finally {
        _autoFilling = false;
      }
    }();
  }

  Future<bool> _autoFillOne(Track t, Map<String, Uint8List?> coverCache, bool writeToFile) async {
    var title = t.title;
    String? artist = t.artist == 'Artiste inconnu' ? null : t.artist;
    if (artist == null) {
      final g = MetadataService.guess(title);
      title = g.title;
      artist = g.artist;
    }
    final List<MetadataCandidate> found;
    try {
      found = await metadata.search(title: title, artist: artist);
    } catch (_) {
      return false;
    }
    final best = found.firstOrNull;
    if (best == null || best.score < (artist == null ? 0.62 : 0.72)) return false;

    final allowed = autoFillFields;
    String? only(TagField f, String? value) => allowed.contains(f) ? value : null;
    Uint8List? cover;
    if (allowed.contains(TagField.cover) && t.coverPath == null && best.coverUrls.isNotEmpty) {
      final key = best.coverUrls.first;
      cover = coverCache.containsKey(key)
          ? coverCache[key]
          : coverCache[key] = await metadata.downloadCover(best.coverUrls);
    }
    final newTitle = only(TagField.title, artist == null ? best.title : null);
    final newArtist = only(TagField.artist, t.artist == 'Artiste inconnu' ? best.artist : null);
    // Un single reste une cassette : seul un vrai album le range sur l'étagère.
    final album = only(TagField.album, t.isLoose && !best.isSingle ? best.album : null);
    final albumArtist = only(TagField.albumArtist, t.albumArtist == null ? best.albumArtist : null);
    final trackNumber =
        only(TagField.trackNumber, t.trackNumber == null && t.isLoose ? best.trackNumber?.toString() : null);
    final year = only(TagField.year, t.year == null ? best.year?.toString() : null);
    final genre = only(TagField.genre, t.genre == null ? best.genre : null);
    if ([newTitle, newArtist, album, albumArtist, trackNumber, year, genre, cover].every((v) => v == null)) {
      return false;
    }
    final err = await editTracks(
      [t],
      title: newTitle,
      artist: newArtist,
      album: album,
      albumArtist: albumArtist,
      trackNumber: trackNumber,
      year: year,
      genre: genre,
      coverBytes: cover,
      writeToFile: writeToFile,
    );
    if (err != null) debugPrint(err);
    return true;
  }

  bool contains(String id) => _tracks.containsKey(id);

  Track? trackById(String id) => _tracks[id];

  bool containsPath(String path) => _tracks.values.any((t) => t.path == path);

  /// Morceau reçu d'un autre appareil : on lit ses tags puis on garde
  /// les infos de l'appareil d'origine (titre, artiste, album… éventuellement corrigés).
  Future<Track> importReceived(String path, Map<String, dynamic> meta, {String? coverPath}) async {
    final id = sha1.convert(utf8.encode(path)).toString().substring(0, 16);
    final t = await _readTrack(id, path);
    String? str(String k) {
      final v = meta[k];
      return v is String && v.trim().isNotEmpty ? v.trim() : null;
    }

    t.title = str('title') ?? t.title;
    t.artist = str('artist') ?? t.artist;
    t.album = str('album') ?? t.album;
    t.albumArtist = str('albumArtist') ?? t.albumArtist;
    t.trackNumber = meta['trackNumber'] as int? ?? t.trackNumber;
    if (t.durationMs == 0) t.durationMs = meta['durationMs'] as int? ?? 0;
    t.coverPath ??= coverPath;
    await addTrack(t);
    return t;
  }

  /// Supprime définitivement le fichier du morceau, puis le retire de la collection.
  /// Renvoie un message d'erreur si le fichier n'a pas pu être supprimé.
  Future<String?> deleteTrackFile(Track t) async {
    if (t.path.startsWith('http')) return 'Ce morceau est sur un autre appareil : il ne peut pas être supprimé d\'ici.';
    try {
      final f = File(t.path);
      if (await f.exists()) await f.delete();
    } catch (e) {
      return 'Impossible de supprimer le fichier ($e). Il est peut-être protégé par le système.';
    }
    final lyrics = _lyricsFile(t);
    if (await lyrics.exists()) await lyrics.delete();
    await removeTrack(t);
    return null;
  }

  Track? trackByPath(String path) => _tracks.values.where((t) => t.path == path).firstOrNull;

  Future<void> removeTrack(Track t) async {
    _forget(t);
    // Fichier toujours là : on retient ce choix, sinon le prochain rescan le remettrait.
    if (_rules.isFollowed(t.path) && await File(t.path).exists()) {
      _prefs[_removedPref] = {..._strings(_removedPref), t.path}.toList();
    }
    await _save();
    notifyListeners();
  }

  // ---------- Pochettes et cassettes ----------

  /// Albums (regroupés par nom d'album + artiste de l'album, sans tenir compte
  /// de la casse ni de la pochette) puis playlists.
  List<Sleeve> get sleeves {
    final byAlbum = <String, List<Track>>{};
    for (final t in _tracks.values.where((t) => !t.isLoose)) {
      byAlbum.putIfAbsent(t.albumGroupKey!, () => []).add(t);
    }
    final albums = byAlbum.entries.map((e) {
      final list = e.value
        ..sort((a, b) {
          final r = (a.trackNumber ?? 999).compareTo(b.trackNumber ?? 999);
          return r != 0 ? r : a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      return Sleeve(
        id: 'album:${e.key}',
        kind: SleeveKind.album,
        title: list.first.album!.trim(),
        subtitle: list.first.albumArtistOrArtist,
        tracks: list,
      );
    }).toList()..sort((a, b) => a.subtitle.toLowerCase().compareTo(b.subtitle.toLowerCase()));

    final playlists = _playlists
        .map(
          (p) => Sleeve(
            id: 'playlist:${p.id}',
            kind: SleeveKind.playlist,
            title: p.name,
            subtitle: '${p.trackIds.length} morceaux',
            emoji: p.emoji,
            tracks: playlistTracks(p),
          ),
        )
        .toList();
    return [...playlists, ...albums];
  }

  /// Morceaux hors album : les cassettes du carton.
  List<Track> get cassettes =>
      _tracks.values.where((t) => t.isLoose).toList()
        ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  List<Playlist> get playlists => List.unmodifiable(_playlists);

  Playlist? playlistById(String id) => _playlists.where((p) => p.id == id).firstOrNull;

  List<Track> playlistTracks(Playlist p) => p.trackIds.map((id) => _tracks[id]).whereType<Track>().toList();

  Future<Playlist> createPlaylist(String name, {String? emoji}) async {
    final p = Playlist(id: DateTime.now().microsecondsSinceEpoch.toString(), name: name, emoji: emoji);
    _playlists.add(p);
    await _save();
    notifyListeners();
    return p;
  }

  Future<void> updatePlaylist(Playlist p, {required String name, String? emoji}) async {
    p.name = name;
    p.emoji = emoji;
    await _save();
    notifyListeners();
  }

  Future<void> addToPlaylist(Playlist p, Track t) => addAllToPlaylist(p, [t]);

  /// Ajoute des morceaux à la fin d'une playlist (sans doublons). Renvoie le nombre ajouté.
  Future<int> addAllToPlaylist(Playlist p, List<Track> tracks) async {
    var n = 0;
    for (final t in tracks) {
      if (!p.trackIds.contains(t.id)) {
        p.trackIds.add(t.id);
        n++;
      }
    }
    await _save();
    notifyListeners();
    return n;
  }

  Future<void> removeFromPlaylist(Playlist p, Track t) async {
    p.trackIds.remove(t.id);
    await _save();
    notifyListeners();
  }

  /// Réordonne une playlist (indices dans la liste des morceaux présents).
  Future<void> movePlaylistTrack(Playlist p, int from, int to) async {
    final visible = playlistTracks(p).map((t) => t.id).toList();
    if (from < 0 || from >= visible.length) return;
    final id = visible.removeAt(from);
    visible.insert(to.clamp(0, visible.length), id);
    // Les morceaux des dossiers ignorés gardent leur place dans la playlist (à la fin).
    final hidden = p.trackIds.where((id) => !visible.contains(id)).toList();
    p.trackIds
      ..clear()
      ..addAll(visible)
      ..addAll(hidden);
    await _save();
    notifyListeners();
  }

  Future<void> deletePlaylist(String playlistId) async {
    _playlists.removeWhere((p) => p.id == playlistId);
    await _save();
    notifyListeners();
  }

  // ---------- Vues façon Samsung Music ----------

  List<Sleeve> get albums => sleeves.where((s) => s.kind == SleeveKind.album).toList();

  Sleeve? sleeveById(String id) => sleeves.where((s) => s.id == id).firstOrNull;

  /// Morceaux regroupés par artiste (tag « artiste » du morceau).
  Map<String, List<Track>> get artists => _groupBy((t) => t.artist);

  /// Morceaux regroupés par dossier.
  Map<String, List<Track>> get folders => _groupBy((t) => t.folder);

  /// Morceaux regroupés par genre.
  Map<String, List<Track>> get genres =>
      _groupBy((t) => t.genre?.trim().isNotEmpty == true ? t.genre!.trim() : 'Sans genre');

  Map<String, List<Track>> _groupBy(String Function(Track) key) {
    final m = <String, List<Track>>{};
    for (final t in _tracks.values) {
      m.putIfAbsent(key(t), () => []).add(t);
    }
    for (final l in m.values) {
      l.sort(compareAlbumOrder);
    }
    return m;
  }

  /// Morceaux d'un artiste : ceux qu'il chante, plus ceux de ses albums.
  List<Track> tracksOfArtist(String name) {
    final n = name.toLowerCase();
    return _tracks.values.where((t) => t.artist.toLowerCase() == n || (t.albumArtist?.toLowerCase() == n)).toList()
      ..sort(compareAlbumOrder);
  }

  /// Albums d'un artiste (en artiste d'album ou en artiste principal).
  List<Sleeve> albumsOfArtist(String name) {
    final n = name.toLowerCase();
    return albums
        .where((s) => s.subtitle.toLowerCase() == n || s.tracks.any((t) => t.artist.toLowerCase() == n))
        .toList()
      ..sort((a, b) => (a.year ?? 9999).compareTo(b.year ?? 9999));
  }

  // ---------- Paroles ----------

  File _lyricsFile(Track t) => File('${_dataDir.path}/lyrics/${t.id}.txt');

  /// Paroles enregistrées dans Platine, sinon celles du fichier (tag USLT, LYRICS…).
  Future<String?> lyricsOf(Track t) async {
    final f = _lyricsFile(t);
    if (await f.exists()) {
      final s = await f.readAsString();
      return s.trim().isEmpty ? null : s;
    }
    if (t.path.startsWith('http')) return null;
    try {
      final path = t.path;
      final s = await Isolate.run(() => readMetadata(File(path)).lyrics);
      return s?.trim().isEmpty ?? true ? null : s;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLyrics(Track t, String text) async {
    final f = _lyricsFile(t);
    await f.parent.create(recursive: true);
    await f.writeAsString(text);
  }
}

/// Ordre naturel : artiste d'album, album, numéro de piste, titre.
int compareAlbumOrder(Track a, Track b) {
  int c(String? x, String? y) => (x ?? '').toLowerCase().compareTo((y ?? '').toLowerCase());
  var r = c(a.albumArtist ?? a.artist, b.albumArtist ?? b.artist);
  if (r != 0) return r;
  r = c(a.album, b.album);
  if (r != 0) return r;
  r = (a.trackNumber ?? 999).compareTo(b.trackNumber ?? 999);
  return r != 0 ? r : c(a.title, b.title);
}

/// Index des fichiers audio des dossiers habituels du téléphone, pour retrouver
/// le vrai fichier d'une copie du sélecteur (même nom, même taille).
/// Lecture seule : il suffit de l'autorisation « musique et audio ».
class _OriginalIndex {
  final Map<String, List<String>> _byName;
  _OriginalIndex(this._byName);

  static Future<_OriginalIndex> build() async {
    final byName = <String, List<String>>{};
    try {
      final granted = await Permission.audio.isGranted || await Permission.storage.isGranted;
      if (!granted) return _OriginalIndex(byName);
      const roots = ['Music', 'Download', 'Downloads', 'Documents', 'Audiobooks', 'Podcasts', 'Recordings'];
      for (final r in roots) {
        final dir = Directory('/storage/emulated/0/$r');
        if (!await dir.exists()) continue;
        try {
          await for (final e in dir.list(recursive: true, followLinks: false)) {
            if (e is File && isAudioPath(e.path)) {
              byName.putIfAbsent(e.path.split('/').last, () => []).add(e.path);
            }
          }
        } catch (_) {
          // Dossier illisible : on passe au suivant.
        }
      }
    } catch (_) {}
    return _OriginalIndex(byName);
  }

  Future<String?> find(File copy) async {
    final candidates = _byName[copy.path.split('/').last];
    if (candidates == null) return null;
    final size = await copy.length();
    for (final c in candidates) {
      try {
        final f = File(c);
        if (await f.length() == size && await f.exists()) return c;
      } catch (_) {}
    }
    return null;
  }
}

/// Avancement de l'optimisation des pochettes de toute la collection.
class CoverBatch {
  final int total; // images différentes à regarder
  int done = 0;
  int covers = 0; // images allégées
  int tracks = 0; // morceaux qui les utilisent
  int savedBytes = 0;
  int notWritten = 0; // morceaux dont le fichier n'a pas pu être modifié
  bool running = true;
  bool cancelled = false;
  CoverBatch(this.total);
}
