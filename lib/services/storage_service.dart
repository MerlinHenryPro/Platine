import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Place prise par Platine sur le téléphone, et rangement de la musique téléchargée
/// hors du dossier privé de l'appli (sinon chaque morceau grossit la « taille de l'appli »).
class StorageService {
  /// Android : dossier public Musique/Platine (visible des autres lecteurs, conservé
  /// si Platine est désinstallée). null ailleurs ou si le stockage est introuvable.
  static Future<Directory?> publicMusicDir() async {
    if (!Platform.isAndroid) return null;
    try {
      final ext = await getExternalStorageDirectory(); // …/Android/data/<appli>/files
      if (ext == null) return null;
      final i = ext.path.indexOf('/Android/');
      if (i <= 0) return null;
      return Directory('${ext.path.substring(0, i)}/Music/Platine');
    } catch (_) {
      return null;
    }
  }

  /// Ancien dossier des téléchargements YouTube (privé, compté dans la taille de l'appli).
  static Future<Directory> privateMusicDir() async =>
      Directory('${(await getApplicationDocumentsDirectory()).path}/Platine');

  /// Déplace un morceau téléchargé vers Musique/Platine, nommé « Artiste - Titre ».
  /// Renvoie le nouveau chemin, ou l'ancien si le déplacement est impossible
  /// (Android 9 sans permission, stockage plein…) : le morceau reste alors utilisable.
  static Future<String> moveToPublicMusic(String path, {String? artist, String? title}) async {
    final dest = await publicMusicDir();
    if (dest == null) return path;
    final src = File(path);
    if (!src.path.startsWith((await privateMusicDir()).path) || !await src.exists()) return path;
    File? target;
    try {
      await dest.create(recursive: true);
      target = await _freeName(dest, src, artist, title);
      // Pas de rename : le dossier privé et le stockage partagé sont deux systèmes de fichiers.
      await src.copy(target.path);
      if (await target.length() != await src.length()) throw const FileSystemException('copie incomplète');
      await src.delete();
      return target.path;
    } catch (e) {
      debugPrint('Musique/Platine inaccessible : $e');
      try {
        if (target != null && await target.exists() && await src.exists()) await target.delete();
      } catch (_) {}
      return path;
    }
  }

  /// PC : renomme sur place un morceau téléchargé (« <identifiant YouTube>.mp3 »)
  /// en « Artiste - Titre ». Renvoie l'ancien chemin si c'est impossible.
  static Future<String> renameToTitle(String path, {String? artist, String? title}) async {
    final src = File(path);
    try {
      return (await src.rename((await _freeName(src.parent, src, artist, title)).path)).path;
    } catch (e) {
      debugPrint('Renommage impossible : $e');
      return path;
    }
  }

  /// Fichier libre « Artiste - Titre.ext » dans [dir] (« … (2).ext » si le nom est pris).
  static Future<File> _freeName(Directory dir, File src, String? artist, String? title) async {
    final name = src.uri.pathSegments.last;
    final ext = name.contains('.') ? name.split('.').last : 'm4a';
    final base = _safeName([artist, title].whereType<String>().where((s) => s.trim().isNotEmpty).join(' - '));
    final stem = base.isEmpty ? name.replaceAll(RegExp(r'\.[^.]+$'), '') : base;
    final sep = Platform.pathSeparator;
    var target = File('${dir.path}$sep$stem.$ext');
    for (var n = 2; await target.exists(); n++) {
      target = File('${dir.path}$sep$stem ($n).$ext');
    }
    return target;
  }

  static String _safeName(String s) {
    final t = s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > 120 ? t.substring(0, 120).trim() : t;
  }

  /// Au lancement : supprime l'APK de mise à jour resté dans le cache après
  /// l'installation (une trentaine de Mo par mise à jour faite depuis l'appli).
  static Future<void> removeLeftoverUpdate() async {
    if (!Platform.isAndroid) return;
    try {
      final tmp = await getTemporaryDirectory();
      // Gardé 10 minutes : l'installeur Android peut être encore en train de le lire.
      final limit = DateTime.now().subtract(const Duration(minutes: 10));
      await for (final e in tmp.list()) {
        if (e is File && e.path.endsWith('.apk') && (await e.lastModified()).isBefore(limit)) {
          await e.delete();
        }
      }
    } catch (_) {}
  }

  /// Détail de la place occupée (Android), du plus gros au plus petit.
  static Future<List<StorageItem>> usage() async {
    if (!Platform.isAndroid) return const [];
    final support = await getApplicationSupportDirectory(); // /data/…/<appli>/files
    final root = support.parent;
    final tmp = await getTemporaryDirectory();
    final docs = await getApplicationDocumentsDirectory();
    final ext = await getExternalStorageDirectory();
    final pub = await publicMusicDir();
    final covers = await _size(Directory('${support.path}/covers'));
    final items = <StorageItem>[
      StorageItem('Musique téléchargée (dans l\'appli)', await _size(Directory('${docs.path}/Platine'))),
      StorageItem(
        'Morceaux reçus et importés',
        (ext == null ? 0 : await _size(ext)) + await _size(Directory('${support.path}/platine_imported')),
      ),
      StorageItem('Pochettes', covers),
      StorageItem('Moteur YouTube (yt-dlp + Python)', await _size(Directory('${root.path}/no_backup'))),
      StorageItem('Connexion YouTube (navigateur intégré)', await _size(Directory('${root.path}/app_webview'))),
      StorageItem('Cache', await _size(tmp), clearable: true),
      if (pub != null) StorageItem('Musique/Platine (hors appli)', await _size(pub), outside: true),
    ];
    items.sort((a, b) => b.bytes.compareTo(a.bytes));
    return items.where((i) => i.bytes > 0).toList();
  }

  /// Vide le cache (copies temporaires, cache du navigateur intégré…).
  /// Les cookies de connexion YouTube ne sont pas dans le cache : on reste connecté.
  static Future<void> clearCache() async {
    final tmp = await getTemporaryDirectory();
    await for (final e in tmp.list()) {
      try {
        await e.delete(recursive: true);
      } catch (_) {}
    }
  }

  static Future<int> _size(Directory d) async {
    var total = 0;
    try {
      if (!await d.exists()) return 0;
      await for (final e in d.list(recursive: true, followLinks: false)) {
        if (e is File) {
          try {
            total += await e.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }
}

class StorageItem {
  final String label;
  final int bytes;
  final bool clearable;

  /// Compté hors de la taille de l'appli (dossier partagé).
  final bool outside;
  const StorageItem(this.label, this.bytes, {this.clearable = false, this.outside = false});

  String get pretty {
    if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} Go';
    if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} Mo';
    return '${(bytes / 1024).ceil()} Ko';
  }
}
