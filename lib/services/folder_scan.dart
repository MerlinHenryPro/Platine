import 'dart:io';

import '../models/track.dart';

/// Extensions reconnues comme de la musique.
const audioExtensions = {'mp3', 'mp4', 'flac', 'm4a', 'aac', 'ogg', 'opus', 'wav'};

bool isAudioPath(String path) => audioExtensions.contains(path.split('.').last.toLowerCase());

/// Forme comparable d'un chemin : « / » partout, pas de « / » final,
/// et sans casse sous Windows (C:\Musique et c:\musique sont le même dossier).
String pathKey(String path, {bool? windows}) {
  var p = path;
  if (windows ?? Platform.isWindows) p = p.replaceAll('\\', '/').toLowerCase();
  while (p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

/// [path] est-il [dir] lui-même, ou quelque chose dedans ?
bool isInside(String path, String dir, {bool? windows}) {
  final p = pathKey(path, windows: windows), d = pathKey(dir, windows: windows);
  return p == d || p.startsWith('$d/');
}

/// Dossiers suivis et dossiers ignorés. En cas d'emboîtement, le plus précis
/// l'emporte : on peut ignorer un sous-dossier d'un dossier suivi, et suivre
/// quand même un dossier rangé dans un dossier ignoré.
class FolderRules {
  final List<String> followed;
  final List<String> ignored;
  const FolderRules({this.followed = const [], this.ignored = const []});

  static int _deepest(String path, List<String> dirs) {
    var best = -1;
    for (final d in dirs) {
      final n = pathKey(d).length;
      if (n > best && isInside(path, d)) best = n;
    }
    return best;
  }

  bool isIgnored(String path) => _deepest(path, ignored) > _deepest(path, followed);
  bool isFollowed(String path) => _deepest(path, followed) > _deepest(path, ignored);
}

/// Dossiers à suivre pour une collection créée avant que Platine ne les
/// retienne : ceux des morceaux déjà là, regroupés sous « Music »/« Musique ».
List<String> guessFolders(Iterable<String> trackFolders) {
  final dirs = <String, String>{};
  for (final f in trackFolders) {
    final m = RegExp(r'^(.*?[/\\](?:music|musique))(?:[/\\]|$)', caseSensitive: false).firstMatch(f);
    final d = m?.group(1) ?? f;
    dirs.putIfAbsent(pathKey(d), () => d);
  }
  return [
    for (final d in dirs.values)
      if (!dirs.values.any((o) => pathKey(o) != pathKey(d) && isInside(d, o))) d,
  ]..sort();
}

/// Fichiers audio trouvés, et dossiers qu'on n'a pas pu lire.
typedef FolderWalk = ({List<String> files, List<String> unreadable});

/// Parcourt les dossiers suivis, sans entrer dans les dossiers ignorés.
Future<FolderWalk> walkFolders(FolderRules rules) async {
  final files = <String>[], unreadable = <String>[], seen = <String>{};
  final todo = rules.followed.reversed.toList();
  while (todo.isNotEmpty) {
    final dir = todo.removeLast();
    if (rules.isIgnored(dir) || !seen.add(pathKey(dir))) continue;
    try {
      await for (final e in Directory(dir).list(followLinks: false)) {
        if (e is Directory) {
          todo.add(e.path);
        } else if (e is File && isAudioPath(e.path)) {
          files.add(e.path);
        }
      }
    } on FileSystemException {
      unreadable.add(dir);
    }
  }
  return (files: files, unreadable: unreadable);
}

/// Bilan d'un rescan.
class ScanResult {
  /// Nouveaux morceaux ajoutés.
  final int added;

  /// Morceaux retrouvés dans un autre dossier (playlists et infos gardées).
  final int moved;

  /// Morceaux dont le fichier n'existe plus : rien n'est retiré sans accord.
  final List<Track> missing;

  /// Dossiers suivis introuvables ou illisibles (disque débranché…).
  final List<String> unreachable;

  /// Message si le scan n'a pas pu avoir lieu.
  final String? error;
  const ScanResult({
    this.added = 0,
    this.moved = 0,
    this.missing = const [],
    this.unreachable = const [],
    this.error,
  });

  String get summary {
    if (error != null) return error!;
    String n(int v, String one, String many) => v == 1 ? '1 $one' : '$v $many';
    return [
      added == 0 ? 'Aucun nouveau morceau' : n(added, 'nouveau morceau', 'nouveaux morceaux'),
      if (moved > 0) n(moved, 'morceau déplacé retrouvé', 'morceaux déplacés retrouvés'),
      if (missing.isNotEmpty) n(missing.length, 'fichier introuvable', 'fichiers introuvables'),
      if (unreachable.isNotEmpty) n(unreachable.length, 'dossier inaccessible', 'dossiers inaccessibles'),
    ].join(' · ');
  }
}
