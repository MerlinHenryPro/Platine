import 'dart:convert';
import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/sleeve.dart';
import '../models/track.dart';

const _audioExtensions = {
  'mp3', 'flac', 'm4a', 'aac', 'ogg', 'opus', 'wav',
};

/// La collection : import de fichiers locaux, lecture des tags,
/// regroupement en pochettes (albums/playlists) et cassettes (morceaux seuls).
class LibraryService extends ChangeNotifier {
  final Map<String, Track> _tracks = {};
  final List<Playlist> _playlists = [];
  late Directory _dataDir;
  bool loading = false;
  String? lastError;

  List<Track> get tracks => _tracks.values.toList();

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
      } catch (e) {
        lastError = 'Bibliothèque illisible : $e';
      }
    }
    notifyListeners();
  }

  Future<void> _save() async {
    final f = File('${_dataDir.path}/library.json');
    await f.writeAsString(jsonEncode({
      'tracks': _tracks.values.map((t) => t.toJson()).toList(),
      'playlists': _playlists.map((p) => p.toJson()).toList(),
    }));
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
    for (final p in paths) {
      final id = sha1.convert(utf8.encode(p)).toString().substring(0, 16);
      if (_tracks.containsKey(id)) continue;
      _tracks[id] = await _readTrack(id, p);
    }
    loading = false;
    await _save();
    notifyListeners();
  }

  Future<Track> _readTrack(String id, String path) async {
    final fileName = path.split(Platform.pathSeparator).last;
    final fallbackTitle = fileName.contains('.')
        ? fileName.substring(0, fileName.lastIndexOf('.'))
        : fileName;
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
  }

  bool contains(String id) => _tracks.containsKey(id);

  Track? trackById(String id) => _tracks[id];

  bool containsPath(String path) => _tracks.values.any((t) => t.path == path);

  /// Morceau reçu d'un autre appareil : on lit ses tags puis on garde
  /// les infos de l'appareil d'origine (titre, artiste, album… éventuellement corrigés).
  Future<void> importReceived(String path, Map<String, dynamic> meta, {String? coverPath}) async {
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
  }

  Future<void> removeTrack(Track t) async {
    _tracks.remove(t.id);
    for (final p in _playlists) {
      p.trackIds.remove(t.id);
    }
    await _save();
    notifyListeners();
  }

  // ---------- Pochettes et cassettes ----------

  /// Albums (regroupés par album + artiste d'album) puis playlists.
  List<Sleeve> get sleeves {
    final byAlbum = <String, List<Track>>{};
    for (final t in _tracks.values.where((t) => !t.isLoose)) {
      final artist = t.albumArtist ?? t.artist;
      byAlbum.putIfAbsent('${t.album}\u0000$artist', () => []).add(t);
    }
    final albums = byAlbum.entries.map((e) {
      final parts = e.key.split('\u0000');
      final list = e.value
        ..sort((a, b) => (a.trackNumber ?? 999).compareTo(b.trackNumber ?? 999));
      return Sleeve(
        id: 'album:${e.key}',
        kind: SleeveKind.album,
        title: parts[0],
        subtitle: parts[1],
        tracks: list,
      );
    }).toList()
      ..sort((a, b) => a.subtitle.toLowerCase().compareTo(b.subtitle.toLowerCase()));

    final playlists = _playlists
        .map((p) => Sleeve(
              id: 'playlist:${p.id}',
              kind: SleeveKind.playlist,
              title: p.name,
              subtitle: '${p.trackIds.length} morceaux',
              tracks: p.trackIds.map((id) => _tracks[id]).whereType<Track>().toList(),
            ))
        .toList();
    return [...playlists, ...albums];
  }

  /// Morceaux hors album : les cassettes du carton.
  List<Track> get cassettes =>
      _tracks.values.where((t) => t.isLoose).toList()
        ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  List<Playlist> get playlists => List.unmodifiable(_playlists);

  Future<Playlist> createPlaylist(String name) async {
    final p = Playlist(id: DateTime.now().microsecondsSinceEpoch.toString(), name: name);
    _playlists.add(p);
    await _save();
    notifyListeners();
    return p;
  }

  Future<void> addToPlaylist(Playlist p, Track t) async {
    if (!p.trackIds.contains(t.id)) p.trackIds.add(t.id);
    await _save();
    notifyListeners();
  }

  Future<void> deletePlaylist(String playlistId) async {
    _playlists.removeWhere((p) => p.id == playlistId);
    await _save();
    notifyListeners();
  }
}
