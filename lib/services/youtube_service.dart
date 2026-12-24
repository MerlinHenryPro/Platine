import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/track.dart';
import 'mp3_service.dart';
import 'storage_service.dart';

/// Un résultat de recherche YouTube.
/// Une playlist du compte YouTube.
class YtPlaylist {
  final String id;
  final String title;
  final int? count;
  final String? thumbUrl;
  const YtPlaylist({required this.id, required this.title, this.count, this.thumbUrl});
}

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
/// On récupère le flux audio d'origine (m4a de préférence, YouTube n'a pas de MP3),
/// puis Mp3Service le convertit au format choisi (MP3 par défaut). Titre, artiste, album et pochette sont repris de
/// YouTube (« musicData » quand la vidéo est un morceau référencé).
class YoutubeService {
  final _yt = YoutubeExplode();
  final _mp3 = Mp3Service();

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
      try {
        return [_toResult(await _yt.videos.get(id))];
      } catch (_) {
        // Page refusée (contrôle anti-robot) : le titre reste disponible par oEmbed.
        final r = await _oEmbed(id);
        if (r == null) rethrow;
        return [r];
      }
    }
    final list = await _yt.search.search(q);
    return list.where((v) => !v.isLive).map(_toResult).toList();
  }

  /// La saisie est-elle un lien (ou un identifiant) de vidéo ?
  static bool isVideoLink(String q) => VideoId.parseVideoId(q.trim()) != null;

  /// Titre et chaîne d'une vidéo par l'API publique oEmbed ; null si indisponible.
  Future<YtResult?> _oEmbed(String id) async {
    final client = HttpClient();
    try {
      final res = await (await client.getUrl(Uri.https('www.youtube.com', '/oembed',
              {'url': 'https://www.youtube.com/watch?v=$id', 'format': 'json'})))
          .close();
      if (res.statusCode != 200) return null;
      final j = jsonDecode(await res.transform(utf8.decoder).join()) as Map;
      return YtResult(
        id: id,
        title: '${j['title']}',
        author: '${j['author_name'] ?? ''}'.replaceAll(RegExp(r'\s*-\s*Topic$'), ''),
        thumbUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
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
  /// Si la conversion au [format] demandé échoue, le morceau est gardé dans son format d'origine
  /// (voir [Track.path]) plutôt que perdu.
  Future<Track> download(String videoId,
      {YtResult? hint, OutputFormat format = OutputFormat.mp3, void Function(double)? onProgress}) async {
    // La page de la vidéo peut être refusée alors que les flux sont accessibles :
    // dans ce cas on garde les infos de la recherche.
    Video? video;
    try {
      video = await _yt.videos.get(videoId);
    } catch (_) {
      video = null;
    }
    final dir = await musicDir();
    // La conversion occupe la fin de la barre de progression.
    final onDownload = onProgress == null ? null : (double p) => onProgress(p * 0.85);

    String? path;
    Object? ytDlpError;
    if (_desktop || Platform.isAndroid) {
      try {
        path = Platform.isAndroid
            ? await _downloadWithAndroidYtDlp(videoId, dir, onDownload)
            : await _downloadWithYtDlp(videoId, dir, onDownload);
      } catch (e) {
        ytDlpError = e; // on retente avec la bibliothèque Dart
      }
    }
    try {
      path ??= await _downloadWithExplode(VideoId(videoId), dir, onDownload);
    } catch (e) {
      throw Exception(ytDlpError != null ? '$e (yt-dlp : $ytDlpError)' : '$e');
    }

    var file = path;
    try {
      file = await _mp3.convert(path,
          format: format, duration: video?.duration ?? hint?.duration, onProgress: onProgress == null ? null : (p) => onProgress(0.85 + p * 0.15));
    } catch (e) {
      debugPrint('Conversion en ${format.ext} impossible : $e');
    }

    final cover = await _downloadCover(videoId);
    final music = (video?.musicData.isNotEmpty ?? false) ? video!.musicData.first : null;
    final rawAuthor = video?.author ?? hint?.author ?? 'Artiste inconnu';
    final artist = music?.artist ?? rawAuthor.replaceAll(RegExp(r'\s*-\s*Topic$'), '');
    final rawTitle = video?.title ?? hint?.title ?? videoId;
    final title = music?.song ?? _cleanTitle(rawTitle, artist);
    // Android : rangé dans Musique/Platine, hors du dossier privé de l'appli
    // (sinon chaque morceau grossit la taille de Platine dans les réglages du téléphone).
    if (Platform.isAndroid) {
      file = await StorageService.moveToPublicMusic(file, artist: artist, title: title);
    } else {
      file = await StorageService.renameToTitle(file, artist: artist, title: title);
    }
    return Track(
      id: 'yt-$videoId',
      path: file,
      title: title,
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
    // Avec un compte (Premium), YouTube Music peut fournir l'audio 256 kbps : on le tente d'abord.
    final hosts = [if (cookies != null) 'music.youtube.com', 'www.youtube.com'];
    Object? lastFailure;
    for (final host in hosts) {
      try {
        return await _runYtDlp(bin, cookies, 'https://$host/watch?v=$id', dir, sep, onProgress);
      } catch (e) {
        lastFailure = e;
      }
    }
    throw lastFailure!;
  }

  Future<String> _runYtDlp(File bin, String? cookies, String url, Directory dir, String sep,
      void Function(double)? onProgress) async {
    final proc = await Process.start(bin.path, [
      if (cookies != null) ...['--cookies', cookies],
      '-f', 'bestaudio[ext=m4a]/bestaudio',
      '--no-playlist',
      '--newline',
      '--progress',
      '-o', '${dir.path}$sep%(id)s.%(ext)s',
      '--print', 'after_move:filepath',
      url,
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

  // ---------- Compte YouTube : playlists ----------

  /// PC : récupère la session YouTube du navigateur (yt-dlp --cookies-from-browser)
  /// et la garde comme cookies.txt, limitée aux cookies YouTube/Google.
  /// [browser] : firefox, edge, chrome, brave, opera, vivaldi, chromium.
  Future<void> cookiesFromBrowser(String browser) async {
    var bin = await _ytDlpBinary();
    if (!await bin.exists()) bin = await installYtDlp();
    final tmp = File('${(await _cookiesFile()).path}.all');
    try {
      final r = await Process.run(bin.path, [
        '--cookies-from-browser', browser,
        '--cookies', tmp.path,
        '--skip-download', '--flat-playlist', '--no-warnings',
        'https://www.youtube.com/watch?v=jNQXAC9IVRw',
      ]);
      if (!await tmp.exists()) {
        final err = '${r.stderr}'.trim().split('\n').where((l) => l.startsWith('ERROR')).lastOrNull;
        throw Exception(err ?? 'Impossible de lire les cookies de $browser.');
      }
      final keep = (await tmp.readAsLines()).where((l) {
        if (l.startsWith('#') || l.trim().isEmpty) return true;
        final domain = l.split('\t').first.replaceFirst('#HttpOnly_', '');
        return domain.endsWith('youtube.com') || domain.endsWith('google.com');
      }).toList();
      final loggedIn = keep.any((l) {
        final f = l.split('\t');
        return f.length > 5 && f[0].contains('youtube.com') && {'SID', '__Secure-3PSID', 'LOGIN_INFO'}.contains(f[5]);
      });
      if (!loggedIn) {
        throw Exception('Aucune session YouTube trouvée dans $browser : connecte-toi à YouTube dans ce navigateur, '
            'ferme-le, puis réessaie.');
      }
      await (await _cookiesFile()).writeAsString('${keep.join('\n')}\n');
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  /// Lance yt-dlp en mode « liste » (--flat-playlist -J) et renvoie son JSON.
  Future<Map<String, dynamic>> _flat(String url) async {
    final cookies = await _cookiesPath();
    String out;
    if (Platform.isAndroid) {
      try {
        out = await _android.invokeMethod<String>('flat', {'url': url, 'cookies': cookies}) ?? '';
      } on PlatformException catch (e) {
        throw Exception(e.message ?? e.code);
      }
    } else {
      var bin = await _ytDlpBinary();
      if (!await bin.exists()) bin = await installYtDlp();
      final r = await Process.run(
        bin.path,
        [if (cookies != null) ...['--cookies', cookies], '--flat-playlist', '-J', '--no-warnings', url],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      if (r.exitCode != 0) {
        final err = '${r.stderr}'.trim().split('\n').where((l) => l.startsWith('ERROR')).lastOrNull;
        throw Exception(err ?? 'yt-dlp a échoué (code ${r.exitCode})');
      }
      out = '${r.stdout}';
    }
    final start = out.indexOf('{');
    if (start < 0) throw Exception('Réponse vide de yt-dlp.');
    return jsonDecode(out.substring(start)) as Map<String, dynamic>;
  }

  /// Playlists du compte connecté (yt-dlp + cookies), plus les titres aimés.
  Future<List<YtPlaylist>> accountPlaylists() async {
    if (!await hasCookies()) throw Exception('Connecte-toi d\'abord à YouTube.');
    final found = <YtPlaylist>[
      const YtPlaylist(id: 'LM', title: 'Titres aimés (YouTube Music)'),
      const YtPlaylist(id: 'LL', title: 'Vidéos « J\'aime »'),
    ];
    Object? lastError;
    for (final url in ['https://www.youtube.com/feed/playlists', 'https://www.youtube.com/feed/library']) {
      try {
        final j = await _flat(url);
        for (final e in (j['entries'] as List? ?? []).whereType<Map>()) {
          final link = '${e['url'] ?? ''}';
          final id = Uri.tryParse(link)?.queryParameters['list'] ?? '${e['id'] ?? ''}';
          if (id.isEmpty || id.length < 10 || found.any((p) => p.id == id)) continue;
          found.add(YtPlaylist(
            id: id,
            title: '${e['title'] ?? id}',
            count: (e['playlist_count'] as num?)?.toInt(),
            thumbUrl: _thumb(e),
          ));
        }
        if (found.length > 2) break;
      } catch (e) {
        lastError = e;
      }
    }
    if (found.length == 2 && lastError != null && '$lastError'.contains('Sign in')) throw lastError;
    return found;
  }

  /// Morceaux d'une playlist YouTube (identifiant ou lien). Avec les cookies,
  /// les playlists privées et « Titres aimés » sont accessibles.
  Future<({String title, List<YtResult> items})> playlistItems(String idOrUrl) async {
    final id = PlaylistId.parsePlaylistId(idOrUrl) ?? idOrUrl;
    Object? ytDlpError;
    if (_desktop || Platform.isAndroid) {
      try {
        final host = id == 'LM' ? 'music.youtube.com' : 'www.youtube.com';
        final j = await _flat('https://$host/playlist?list=$id');
        final items = <YtResult>[];
        for (final e in (j['entries'] as List? ?? []).whereType<Map>()) {
          final vid = '${e['id'] ?? ''}';
          if (vid.length != 11) continue;
          items.add(YtResult(
            id: vid,
            title: '${e['title'] ?? vid}',
            author: '${e['channel'] ?? e['uploader'] ?? ''}'.replaceAll(RegExp(r'\s*-\s*Topic$'), ''),
            duration: e['duration'] is num ? Duration(seconds: (e['duration'] as num).round()) : null,
            thumbUrl: _thumb(e) ?? 'https://i.ytimg.com/vi/$vid/hqdefault.jpg',
          ));
        }
        return (title: '${j['title'] ?? 'Playlist YouTube'}', items: items);
      } catch (e) {
        ytDlpError = e;
      }
    }
    // Secours (playlists publiques uniquement).
    try {
      final pl = await _yt.playlists.get(id);
      final videos = await _yt.playlists.getVideos(pl.id).toList();
      return (title: pl.title, items: videos.map(_toResult).toList());
    } catch (e) {
      throw Exception(ytDlpError != null ? '$ytDlpError' : '$e');
    }
  }

  String? _thumb(Map e) {
    final t = e['thumbnails'];
    if (t is List && t.isNotEmpty && t.last is Map) return '${(t.last as Map)['url']}';
    return null;
  }

  /// Retrouve sur YouTube le morceau le plus proche (import Spotify/Deezer…).
  Future<YtResult?> findBest(String title, String artist, {int? durationMs}) async {
    final list = await _yt.search.search('$artist - $title');
    final candidates = list.where((v) => !v.isLive).take(8).map(_toResult).toList();
    if (candidates.isEmpty) return null;
    final want = durationMs != null && durationMs > 0 ? Duration(milliseconds: durationMs) : null;
    final a = artist.toLowerCase();
    double score(YtResult r) {
      var s = 0.0;
      final t = r.title.toLowerCase();
      if (r.author.toLowerCase().contains(a) || a.contains(r.author.toLowerCase())) s += 3;
      if (t.contains(title.toLowerCase())) s += 2;
      if (RegExp(r'\b(live|cover|remix|karaok|reaction|8d|sped up|slowed)\b').hasMatch(t) &&
          !RegExp(r'\b(live|cover|remix|sped up|slowed)\b').hasMatch(title.toLowerCase())) {
        s -= 4;
      }
      if (want != null && r.duration != null) {
        final diff = (r.duration! - want).inSeconds.abs();
        s += diff <= 3 ? 4 : diff <= 10 ? 2 : diff <= 30 ? 0 : -3;
      }
      return s;
    }

    candidates.sort((x, y) => score(y).compareTo(score(x)));
    return candidates.first;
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
