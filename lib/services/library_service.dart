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
import 'metadata_service.dart';

const _audioExtensions = {'mp3', 'mp4', 'flac', 'm4a', 'aac', 'ogg', 'opus', 'wav'};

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
  T? pref<T>(String key) => _prefs[key] is T ? _prefs[key] as T : null;
  Future<void> setPref(String key, Object? value) async {
    _prefs[key] = value;
    await _save();
    notifyListeners();
  }

  Future<void> init() async {
    _dataDir = await getApplicationSupportDirectory();
    await Directory('${_dataDir.path}/covers').create(recursive: true);
    final f = File('${_dataDir.path}/library.json');
    if (await f.exists()) {
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        for (final t in (j['tracks'] as List)) {
          final track = Track.fromJson(t as Map<String, dynamic>);
          _tracks[track.id] = track;
        }
        for (final p in (j['playlists'] as List? ?? [])) {
          _playlists.add(Playlist.fromJson(p as Map<String, dynamic>));
        }
        final settings = j['settings'] as Map<String, dynamic>? ?? {};
        autoFillOnImport = settings['autoFillOnImport'] as bool? ?? true;
        _prefs.addAll((settings['prefs'] as Map?)?.cast<String, dynamic>() ?? {});
      } catch (e) {
        lastError = 'Bibliothèque illisible : $e';
      }
    }
    notifyListeners();
  }

  Future<void> _save() async {
    final f = File('${_dataDir.path}/library.json');
    await f.writeAsString(
      jsonEncode({
        'tracks': _tracks.values.map((t) => t.toJson()).toList(),
        'playlists': _playlists.map((p) => p.toJson()).toList(),
        'settings': {'autoFillOnImport': autoFillOnImport, 'prefs': _prefs},
      }),
    );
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
  Future<void> pickFiles() async {
    final files = await FilePicker.pickFiles(type: FileType.audio);
    final paths = files.map((f) => f.path).whereType<String>().toList();
    await importPaths(paths);
  }

  /// Choisir un dossier et l'analyser récursivement (surtout PC).
  Future<void> pickFolder() async {
    if (!await _ensurePermission()) {
      lastError = 'Permission refusée pour lire la musique.';
      notifyListeners();
      return;
    }
    // ignore: deprecated_member_use
    final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Dossier de musique');
    if (dir == null) return;
    final paths = <String>[];
    try {
      await for (final e in Directory(dir).list(recursive: true, followLinks: false)) {
        if (e is File && _audioExtensions.contains(e.path.split('.').last.toLowerCase())) {
          paths.add(e.path);
        }
      }
    } catch (e) {
      lastError = 'Impossible de lire le dossier : $e';
    }
    await importPaths(paths);
  }

  Future<void> importPaths(List<String> paths) async {
    if (paths.isEmpty) return;
    loading = true;
    notifyListeners();
    final added = <Track>[];
    for (final p in paths) {
      final id = sha1.convert(utf8.encode(p)).toString().substring(0, 16);
      if (_tracks.containsKey(id)) continue;
      final t = await _readTrack(id, p);
      _tracks[id] = t;
      added.add(t);
    }
    loading = false;
    await _save();
    notifyListeners();
    if (autoFillOnImport) _queueAutoFill(added);
  }

  Future<Track> _readTrack(String id, String path) async {
    final fileName = path.split(Platform.pathSeparator).last;
    final fallbackTitle = fileName.contains('.') ? fileName.substring(0, fileName.lastIndexOf('.')) : fileName;
    try {
      final m = readMetadata(File(path), getImage: true);
      String? coverPath;
      if (m.pictures.isNotEmpty) {
        final pic = m.pictures.first;
        final ext = pic.mimetype.contains('png') ? 'png' : 'jpg';
        // Une pochette par album : on la partage entre les morceaux.
        final key = sha1
            .convert(utf8.encode('${m.album ?? id}|${m.albumArtist ?? m.artist ?? ''}'))
            .toString()
            .substring(0, 16);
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

  /// Édition manuelle (ou validation d'une proposition en ligne).
  /// Les champs à null ne changent pas ; une chaîne vide efface le champ.
  /// Si [writeToFile], les tags du fichier (MP3, MP4/M4A, FLAC…) sont aussi réécrits.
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
    for (final t in tracks) {
      if (title != null && title.trim().isNotEmpty) t.title = title.trim();
      if (artist != null) t.artist = clean(artist) ?? 'Artiste inconnu';
      if (album != null) t.album = clean(album);
      if (albumArtist != null) t.albumArtist = clean(albumArtist);
      if (trackNumber != null) t.trackNumber = int.tryParse(trackNumber.trim());
      if (year != null) t.year = int.tryParse(year.trim());
      if (genre != null) t.genre = clean(genre);
      if (coverPath != null) t.coverPath = coverPath;
      if (removeCover) t.coverPath = null;
    }
    await _save();
    notifyListeners();
    if (!writeToFile) return null;

    final errors = <String>[];
    final canWriteShared = await hasFileWriteAccess();
    for (final t in tracks) {
      if (t.path.startsWith('http')) continue;
      // Copie faite par le sélecteur Android : on écrit aussi dans le fichier d'origine.
      final original = _isPickerCopy(t.path) ? await _findOriginal(t.path) : null;
      for (final path in [t.path, ?original]) {
        if (Platform.isAndroid && _isSharedStorage(path) && !canWriteShared) {
          errors.add('Infos enregistrées dans Platine. Pour les écrire dans le fichier, '
              'autorise Platine à modifier tes fichiers (Réglages > Infos des morceaux).');
          continue;
        }
        final err = await writeTags(t, path: path, coverBytes: coverBytes, removeCover: removeCover);
        if (err != null) errors.add(err);
      }
    }
    return errors.isEmpty ? null : errors.first;
  }

  // ---------- Droit de modifier les fichiers (Android) ----------

  /// Fichier dans le stockage partagé (Musique, Téléchargements…), pas dans l'espace de Platine.
  static bool _isSharedStorage(String path) =>
      path.startsWith('/storage/') && !path.contains('/Android/data/');

  /// Le sélecteur de fichiers Android travaille sur une copie dans le cache de l'appli.
  static bool _isPickerCopy(String path) => Platform.isAndroid && path.contains('/cache/file_picker/');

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
  Future<String?> writeTags(Track t, {String? path, Uint8List? coverBytes, bool removeCover = false}) async {
    final target = path ?? t.path;
    return _writeTagsAt(target, t, coverBytes: coverBytes, removeCover: removeCover);
  }

  Future<String?> _writeTagsAt(String path, Track t, {Uint8List? coverBytes, bool removeCover = false}) async {
    final title = t.title,
        artist = t.artist,
        album = t.album,
        albumArtist = t.albumArtist,
        trackNumber = t.trackNumber,
        year = t.year,
        genre = t.genre;
    try {
      await Isolate.run(() {
        final file = File(path);
        if (!file.existsSync()) throw const FileSystemException('fichier introuvable');
        updateMetadata(file, (m) {
          m.setTitle(title);
          m.setArtist(artist == 'Artiste inconnu' ? null : artist);
          m.setAlbum(album);
          m.setTrackNumber(trackNumber);
          m.setYear(year == null ? null : DateTime(year));
          m.setGenres(genre == null ? [] : [genre]);
          if (m is Mp3Metadata) m.bandOrOrchestra = albumArtist;
          if (coverBytes != null) {
            final png = coverBytes.length > 4 && coverBytes[0] == 0x89 && coverBytes[1] == 0x50;
            m.setPictures([Picture(coverBytes, png ? 'image/png' : 'image/jpeg', PictureType.coverFront)]);
          } else if (removeCover) {
            m.setPictures([]);
          }
        });
      });
      return null;
    } catch (e) {
      return 'Infos enregistrées dans Platine, mais pas dans le fichier '
          '« ${path.split(Platform.pathSeparator).last} » ($e).';
    }
  }

  /// Un morceau a-t-il besoin d'être complété ?
  bool needsInfo(Track t) =>
      t.artist == 'Artiste inconnu' || t.isLoose || t.coverPath == null || t.year == null || t.genre == null;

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

    Uint8List? cover;
    if (t.coverPath == null && best.coverUrls.isNotEmpty) {
      final key = best.coverUrls.first;
      cover = coverCache.containsKey(key)
          ? coverCache[key]
          : coverCache[key] = await metadata.downloadCover(best.coverUrls);
    }
    final err = await editTracks(
      [t],
      title: artist == null ? best.title : null,
      artist: t.artist == 'Artiste inconnu' ? best.artist : null,
      // Un single reste une cassette : seul un vrai album le range sur l'étagère.
      album: t.isLoose && !best.isSingle ? best.album : null,
      albumArtist: t.albumArtist == null ? best.albumArtist : null,
      trackNumber: t.trackNumber == null && t.isLoose && best.trackNumber != null ? '${best.trackNumber}' : null,
      year: t.year == null && best.year != null ? '${best.year}' : null,
      genre: t.genre == null ? best.genre : null,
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
    _tracks.remove(t.id);
    for (final p in _playlists) {
      p.trackIds.remove(t.id);
    }
    await _save();
    notifyListeners();
  }

  // ---------- Pochettes et cassettes ----------

  /// Albums (regroupés par nom d'album seulement, sans tenir compte de l'artiste
  /// ni de la casse) puis playlists.
  List<Sleeve> get sleeves {
    final byAlbum = <String, List<Track>>{};
    for (final t in _tracks.values.where((t) => !t.isLoose)) {
      byAlbum.putIfAbsent(Track.albumKey(t.album!), () => []).add(t);
    }
    final albums = byAlbum.entries.map((e) {
      final list = e.value
        ..sort((a, b) {
          final r = (a.trackNumber ?? 999).compareTo(b.trackNumber ?? 999);
          return r != 0 ? r : a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      // Artiste affiché : l'artiste d'album le plus fréquent, sinon « Artistes divers ».
      final counts = <String, int>{};
      for (final t in list) {
        final a = (t.albumArtist?.trim().isNotEmpty ?? false) ? t.albumArtist!.trim() : t.artist;
        counts[a] = (counts[a] ?? 0) + 1;
      }
      final top = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
      final various = counts.length > 1 && top.value * 2 <= list.length;
      return Sleeve(
        id: 'album:${e.key}',
        kind: SleeveKind.album,
        title: list.first.album!.trim(),
        subtitle: various ? 'Artistes divers' : top.key,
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
    p.trackIds
      ..clear()
      ..addAll(visible);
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
