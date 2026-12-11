import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/track.dart';

/// Un résultat de recherche YouTube.
class YtResult {
  final String id;
  final String title;
  final String author;
  final Duration? duration;
  final String thumbUrl;
  const YtResult({required this.id, required this.title, required this.author, this.duration, required this.thumbUrl});
}

/// Recherche et téléchargement audio depuis YouTube.
///
/// - PC (Windows/Linux/macOS) : yt-dlp, l'outil open source utilisé par la plupart
///   des applis de téléchargement. L'exécutable est téléchargé au premier usage
///   dans le dossier de l'appli et peut être mis à jour depuis l'appli.
/// - Mobile, ou PC si yt-dlp échoue : youtube_explode_dart (pur Dart, aucune dépendance).
///
/// On récupère le flux audio d'origine (m4a de préférence) sans réencodage,
/// donc pas besoin de ffmpeg. Titre, artiste, album et pochette sont repris de
/// YouTube (« musicData » quand la vidéo est un morceau référencé).
class YoutubeService {
  final _yt = YoutubeExplode();

  /// yt-dlp embarqué dans l'APK Android (youtubedl-android, comme Seal).
  static const _android = MethodChannel('platine/ytdlp');

  YoutubeService() {
    _android.setMethodCallHandler((call) async {
      if (call.method == 'progress') {
        final a = (call.arguments as Map).cast<String, Object?>();
        _androidProgress[a['id']]?.call(((a['progress'] as num?) ?? 0).toDouble() / 100);
      }
      return null;
    });
  }

  final Map<Object?, void Function(double)> _androidProgress = {};

  // ---------- Cookies YouTube (optionnel) ----------
  // Fichier cookies.txt (format Netscape) exporté depuis un navigateur connecté à YouTube.
  // yt-dlp l'utilise pour passer le contrôle « Sign in to confirm you're not a bot ».

  Future<File> _cookiesFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}youtube_cookies.txt');
  }

  Future<bool> hasCookies() async => (await _cookiesFile()).exists();

  /// Cookies de la connexion intégrée (WebView Android), au format Netscape pour yt-dlp.
  Future<bool> saveCookiesFromWebView() async {
    final header = await _android.invokeMethod<String>('cookies');
    if (header == null || header.isEmpty) return false;
    final pairs = header.split(';').map((c) => c.trim()).where((c) => c.contains('=')).toList();
    final loggedIn = pairs.any((c) => c.startsWith('SID=') || c.startsWith('__Secure-3PSID=') || c.startsWith('LOGIN_INFO='));
    if (!loggedIn) return false;
    final expiry = DateTime.now().add(const Duration(days: 180)).millisecondsSinceEpoch ~/ 1000;
    final b = StringBuffer('# Netscape HTTP Cookie File\n');
    for (final c in pairs) {
      final i = c.indexOf('=');
      b.writeln(['.youtube.com', 'TRUE', '/', 'TRUE', '$expiry', c.substring(0, i), c.substring(i + 1)].join('\t'));
    }
    await (await _cookiesFile()).writeAsString(b.toString());
    return true;
  }

  /// Déconnexion : oublie les cookies (fichier + WebView).
  Future<void> signOut() async {
    await clearCookies();
    if (Platform.isAndroid) await _android.invokeMethod<void>('clearCookies');
  }

  Future<void> importCookies(String path) async {
    final content = await File(path).readAsString();
    if (!content.contains('youtube.com')) {
      throw Exception('Ce fichier ne contient pas de cookies youtube.com.');
    }
    await (await _cookiesFile()).writeAsString(content);
  }

  Future<void> clearCookies() async {
    final f = await _cookiesFile();
    if (await f.exists()) await f.delete();
  }

  Future<String?> _cookiesPath() async {
    final f = await _cookiesFile();
    return await f.exists() ? f.path : null;
  }

  bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Future<List<YtResult>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    // Lien ou identifiant collé : on renvoie directement la vidéo.
    final id = VideoId.parseVideoId(q);
    if (id != null) {
      final v = await _yt.videos.get(id);
      return [_toResult(v)];
    }
    final list = await _yt.search.search(q);
    return list.where((v) => !v.isLive).map(_toResult).toList();
  }

  YtResult _toResult(Video v) => YtResult(
        id: v.id.value,
        title: v.title,
        author: v.author.replaceAll(RegExp(r'\s*-\s*Topic$'), ''),
        duration: v.duration,
        thumbUrl: v.thumbnails.highResUrl,
      );

  /// Dossier où ranger les morceaux téléchargés.
  Future<Directory> musicDir() async {
    Directory base;
    if (Platform.isWindows && Platform.environment['USERPROFILE'] != null) {
      base = Directory('${Platform.environment['USERPROFILE']}\\Music');
    } else if (_desktop && Platform.environment['HOME'] != null) {
      base = Directory('${Platform.environment['HOME']}/Music');
    } else {
      base = await getApplicationDocumentsDirectory();
    }
    final dir = Directory('${base.path}${Platform.pathSeparator}Platine');
    await dir.create(recursive: true);
    return dir;
  }

  /// Télécharge l'audio d'une vidéo et renvoie le morceau prêt à entrer dans la collection.
  /// [onProgress] reçoit une valeur entre 0 et 1.
  Future<Track> download(String videoId, {YtResult? hint, void Function(double)? onProgress}) async {
    // La page de la vidéo peut être refusée alors que les flux sont accessibles :
    // dans ce cas on garde les infos de la recherche.
    Video? video;
    try {
      video = await _yt.videos.get(videoId);
    } catch (_) {
      video = null;
    }
    final dir = await musicDir();

    String? path;
    Object? ytDlpError;
    if (_desktop || Platform.isAndroid) {
      try {
        path = Platform.isAndroid
            ? await _downloadWithAndroidYtDlp(videoId, dir, onProgress)
            : await _downloadWithYtDlp(videoId, dir, onProgress);
      } catch (e) {
        ytDlpError = e; // on retente avec la bibliothèque Dart
      }
    }
    try {
      path ??= await _downloadWithExplode(VideoId(videoId), dir, onProgress);
    } catch (e) {
      throw Exception(ytDlpError != null ? '$e (yt-dlp : $ytDlpError)' : '$e');
    }

    final cover = await _downloadCover(videoId);
    final music = (video?.musicData.isNotEmpty ?? false) ? video!.musicData.first : null;
    final rawAuthor = video?.author ?? hint?.author ?? 'Artiste inconnu';
    final artist = music?.artist ?? rawAuthor.replaceAll(RegExp(r'\s*-\s*Topic$'), '');
    final rawTitle = video?.title ?? hint?.title ?? videoId;
    return Track(
      id: 'yt-$videoId',
      path: path,
      title: music?.song ?? _cleanTitle(rawTitle, artist),
      artist: artist,
      album: music?.album, // sans album => rangé en cassette
      durationMs: (video?.duration ?? hint?.duration)?.inMilliseconds ?? 0,
      coverPath: cover,
    );
  }

  /// « Artiste - Titre (Official Video) » -> « Titre ».
  String _cleanTitle(String title, String artist) {
    var t = title.replaceAll(
        RegExp(r'\s*[\(\[][^\)\]]*(official|lyrics?|audio|video|clip|visualizer|hd|4k)[^\)\]]*[\)\]]',
            caseSensitive: false),
        '');
    final prefix = RegExp('^${RegExp.escape(artist)}\\s*[-–—:]\\s*', caseSensitive: false);
    t = t.replaceFirst(prefix, '');
    return t.trim().isEmpty ? title : t.trim();
  }

  // ---------- youtube_explode_dart ----------

  /// YouTube refuse régulièrement certains « clients » : on en essaie plusieurs,
  /// sans exiger la page de la vidéo (souvent bloquée sur mobile).
  static final _clientSets = <List<YoutubeApiClient>>[
    [YoutubeApiClient.androidVr],
    [YoutubeApiClient.tv],
    [YoutubeApiClient.androidSdkless],
    [YoutubeApiClient.ios],
    [YoutubeApiClient.safari],
    [YoutubeApiClient.mweb],
  ];

  Future<StreamManifest> _manifest(VideoId id) async {
    Object? last;
    for (final clients in _clientSets) {
      try {
        final m = await _yt.videos.streams.getManifest(id, ytClients: clients, requireWatchPage: false);
        if (m.audioOnly.isNotEmpty) return m;
      } catch (e) {
        last = e;
      }
    }
    throw Exception('YouTube refuse de fournir le flux audio de cette vidéo ($last)');
  }

  Future<String> _downloadWithExplode(VideoId id, Directory dir, void Function(double)? onProgress) async {
    final manifest = await _manifest(id);
    final audio = manifest.audioOnly;
    if (audio.isEmpty) throw Exception('Aucun flux audio disponible pour cette vidéo.');
    final m4a = audio.where((s) => s.container == StreamContainer.mp4).toList();
    final info = m4a.isNotEmpty ? m4a.withHighestBitrate() : audio.withHighestBitrate();
    final ext = info.container == StreamContainer.mp4 ? 'm4a' : info.container.name;
    final file = File('${dir.path}${Platform.pathSeparator}${id.value}.$ext');

    final total = info.size.totalBytes;
    var received = 0;
    final sink = file.openWrite();
    try {
      await for (final chunk in _yt.videos.streams.get(info)) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) onProgress?.call(received / total);
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
    return file.path;
  }

  // ---------- yt-dlp (PC) ----------

  Future<File> _ytDlpBinary() async {
    final support = await getApplicationSupportDirectory();
    final name = Platform.isWindows ? 'yt-dlp.exe' : 'yt-dlp';
    return File('${support.path}${Platform.pathSeparator}bin${Platform.pathSeparator}$name');
  }

  /// Télécharge (ou remplace) yt-dlp depuis ses publications officielles sur GitHub.
  Future<File> installYtDlp() async {
    final bin = await _ytDlpBinary();
    await bin.parent.create(recursive: true);
    final asset = Platform.isWindows
        ? 'yt-dlp.exe'
        : Platform.isMacOS
            ? 'yt-dlp_macos'
            : 'yt-dlp_linux';
    final url = Uri.parse('https://github.com/yt-dlp/yt-dlp/releases/latest/download/$asset');
    final client = HttpClient();
    try {
      final req = await client.getUrl(url);
      final res = await req.close();
      if (res.statusCode != 200) throw Exception('yt-dlp introuvable (HTTP ${res.statusCode})');
      final tmp = File('${bin.path}.part');
      await res.pipe(tmp.openWrite());
      await tmp.rename(bin.path);
    } finally {
      client.close();
    }
    if (!Platform.isWindows) await Process.run('chmod', ['+x', bin.path]);
    return bin;
  }

  /// Met à jour yt-dlp (YouTube change souvent, yt-dlp suit).
  Future<String> updateYtDlp() async {
    if (Platform.isAndroid) {
      final r = await _android.invokeMethod<String>('update');
      return r ?? 'yt-dlp à jour.';
    }
    final bin = await _ytDlpBinary();
    if (!await bin.exists()) {
      await installYtDlp();
      return 'yt-dlp installé.';
    }
    final r = await Process.run(bin.path, ['-U']);
    return '${r.stdout}'.trim().split('\n').last;
  }

  Future<String> _downloadWithYtDlp(String id, Directory dir, void Function(double)? onProgress) async {
    var bin = await _ytDlpBinary();
    if (!await bin.exists()) bin = await installYtDlp();

    final sep = Platform.pathSeparator;
    final cookies = await _cookiesPath();
    final proc = await Process.start(bin.path, [
      if (cookies != null) ...['--cookies', cookies],
      '-f', 'bestaudio[ext=m4a]/bestaudio',
      '--no-playlist',
      '--newline',
      '--progress',
      '-o', '${dir.path}$sep%(id)s.%(ext)s',
      '--print', 'after_move:filepath',
      'https://www.youtube.com/watch?v=$id',
    ]);

    final percent = RegExp(r'\[download\]\s+([\d.]+)%');
    String? finalPath;
    String? lastError;
    void onLine(String line) {
      if (line.startsWith('ERROR')) lastError = line;
      final m = percent.firstMatch(line);
      if (m != null) {
        onProgress?.call((double.tryParse(m.group(1)!) ?? 0) / 100);
      } else if (line.trim().isNotEmpty && File(line.trim()).existsSync()) {
        finalPath = line.trim();
      }
    }

    final out = proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(onLine);
    final err = proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(onLine);
    final code = await proc.exitCode;
    await out.cancel();
    await err.cancel();
    if (code != 0 || finalPath == null) throw Exception(lastError ?? 'yt-dlp a échoué (code $code)');
    return finalPath!;
  }

  Future<String> _downloadWithAndroidYtDlp(String id, Directory dir, void Function(double)? onProgress) async {
    if (onProgress != null) _androidProgress[id] = onProgress;
    try {
      final path = await _android.invokeMethod<String>('download', {
        'id': id,
        'url': 'https://www.youtube.com/watch?v=$id',
        'dir': dir.path,
        'cookies': await _cookiesPath(),
      });
      if (path == null) throw Exception('yt-dlp n\'a produit aucun fichier.');
      return path;
    } on PlatformException catch (e) {
      throw Exception(e.message ?? e.code);
    } finally {
      _androidProgress.remove(id);
    }
  }

  // ---------- Pochette ----------

  Future<String?> _downloadCover(String videoId) async {
    final support = await getApplicationSupportDirectory();
    final file = File('${support.path}${Platform.pathSeparator}covers${Platform.pathSeparator}yt-$videoId.jpg');
    final thumbs = ThumbnailSet(videoId);
    await file.parent.create(recursive: true);
    final client = HttpClient();
    try {
      for (final url in [thumbs.maxResUrl, thumbs.highResUrl]) {
        final res = await (await client.getUrl(Uri.parse(url))).close();
        if (res.statusCode == 200) {
          await res.pipe(file.openWrite());
          return file.path;
        }
        await res.drain<void>();
      }
    } catch (_) {
      // pas de pochette : on en génère une à l'affichage
    } finally {
      client.close();
    }
    return null;
  }

  void dispose() => _yt.close();
}
