import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/track.dart';
import 'library_service.dart';
import 'mp3_service.dart';
import 'youtube_service.dart';

/// Un morceau à importer, venu d'une playlist YouTube, Spotify ou Deezer.
class ImportedTrack {
  final String title;
  final String artist;
  final String? album; // null : single, rangé en cassette
  final int? durationMs;
  final String? youtubeId; // connu pour YouTube, cherché sinon
  final String? coverUrl;
  const ImportedTrack({
    required this.title,
    required this.artist,
    this.album,
    this.durationMs,
    this.youtubeId,
    this.coverUrl,
  });
}

/// Une playlist d'un compte (avant d'en charger les morceaux).
class RemotePlaylist {
  final String source; // youtube, spotify, deezer
  final String id;
  final String name;
  final int? count;
  final String? imageUrl;
  const RemotePlaylist({required this.source, required this.id, required this.name, this.count, this.imageUrl});
}

/// Un import en cours : les morceaux sont cherchés sur YouTube si besoin,
/// téléchargés, rangés dans la collection et ajoutés à une playlist Platine du même nom.
class ImportJob {
  final String name;
  final String source;
  final List<ImportedTrack> tracks;
  final OutputFormat format;
  int index = 0;
  int added = 0;
  int alreadyHad = 0;
  int unconverted = 0; // gardés dans le format de YouTube, la conversion ayant échoué
  final List<String> failures = [];
  String? current;
  double currentProgress = 0;
  bool cancelled = false;
  bool finished = false;
  ImportJob({required this.name, required this.source, required this.tracks, this.format = OutputFormat.mp3});

  double get progress => tracks.isEmpty ? 1 : (index + currentProgress) / tracks.length;
}

/// Connexion aux services de streaming et import de leurs playlists.
///
/// - YouTube / YouTube Music : la session (cookies) de YoutubeService ; yt-dlp liste
///   les playlists du compte, y compris privées et « Titres aimés ». Avec Premium,
///   l'audio 256 kbps de YouTube Music est demandé en premier.
/// - Spotify : connexion OAuth (PKCE) avec l'identifiant d'une appli Spotify créée
///   par l'utilisateur (gratuit, mais Spotify exige un compte Premium pour le mode
///   développement). Spotify ne fournit pas l'audio : chaque morceau est retrouvé sur YouTube.
/// - Liens publics sans connexion : playlists/albums Spotify, Deezer et YouTube.
class ImportService extends ChangeNotifier {
  final YoutubeService youtube;
  final LibraryService library;
  ImportService({required this.youtube, required this.library});

  static const spotifyRedirect = 'http://127.0.0.1:43821/callback';
  static const _spotifyScopes = 'playlist-read-private playlist-read-collaborative user-library-read';

  Map<String, dynamic> _config = {};
  bool _loaded = false;

  Future<File> _configFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}import_accounts.json');
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _configFile();
      if (await f.exists()) _config = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      _config = {};
    }
    notifyListeners();
  }

  Future<void> _saveConfig() async {
    await (await _configFile()).writeAsString(jsonEncode(_config));
    notifyListeners();
  }

  // ---------------------------------------------------------------- Spotify

  String? get spotifyClientId => _config['spotifyClientId'] as String?;
  bool get spotifyConnected => _config['spotifyRefresh'] != null;
  String? get spotifyUser => _config['spotifyUser'] as String?;

  Future<void> setSpotifyClientId(String id) async {
    _config['spotifyClientId'] = id.trim();
    await _saveConfig();
  }

  String? _verifier;
  String? _state;

  /// Adresse de la page de connexion Spotify (à ouvrir dans une WebView ou le navigateur).
  Uri spotifyAuthUrl() {
    final id = spotifyClientId;
    if (id == null || id.isEmpty) throw Exception('Renseigne d\'abord l\'identifiant de ton appli Spotify.');
    final rnd = Random.secure();
    String random(int n) => base64UrlEncode(List.generate(n, (_) => rnd.nextInt(256))).replaceAll('=', '');
    _verifier = random(48);
    _state = random(12);
    final challenge = base64UrlEncode(sha256.convert(ascii.encode(_verifier!)).bytes).replaceAll('=', '');
    return Uri.https('accounts.spotify.com', '/authorize', {
      'client_id': id,
      'response_type': 'code',
      'redirect_uri': spotifyRedirect,
      'code_challenge_method': 'S256',
      'code_challenge': challenge,
      'scope': _spotifyScopes,
      'state': _state!,
    });
  }

  /// Termine la connexion avec l'adresse de retour (…/callback?code=…).
  Future<void> spotifyCompleteAuth(Uri callback) async {
    final err = callback.queryParameters['error'];
    if (err != null) throw Exception(err == 'access_denied' ? 'Connexion refusée.' : 'Spotify : $err');
    if (callback.queryParameters['state'] != _state) throw Exception('Réponse Spotify inattendue, réessaie.');
    final code = callback.queryParameters['code'];
    if (code == null || _verifier == null) throw Exception('Code Spotify manquant.');
    final j = await _spotifyToken({
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': spotifyRedirect,
      'client_id': spotifyClientId!,
      'code_verifier': _verifier!,
    });
    _storeToken(j);
    _verifier = null;
    try {
      final me = await _spotifyGet('/v1/me');
      _config['spotifyUser'] = me['display_name'] ?? me['id'];
    } catch (_) {}
    await _saveConfig();
  }

  /// PC : ouvre la connexion dans le navigateur et attend le retour sur 127.0.0.1.
  Future<void> spotifyLoginDesktop() async {
    final url = spotifyAuthUrl();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 43821, shared: true);
    try {
      await openInBrowser(url.toString());
      await for (final req in server.timeout(const Duration(minutes: 5))) {
        if (req.uri.path != '/callback') {
          req.response.statusCode = 404;
          await req.response.close();
          continue;
        }
        Object? error;
        try {
          await spotifyCompleteAuth(req.uri);
        } catch (e) {
          error = e;
        }
        req.response.headers.contentType = ContentType.html;
        req.response.write('<!doctype html><meta charset="utf-8"><body style="font-family:sans-serif;'
            'background:#221A16;color:#F3E9DC;text-align:center;padding-top:20vh">'
            '<h2>${error == null ? 'Spotify est connecté à Platine.' : 'La connexion a échoué.'}</h2>'
            '<p>Tu peux fermer cet onglet et revenir dans Platine.</p></body>');
        await req.response.close();
        if (error != null) throw error;
        return;
      }
    } on TimeoutException {
      throw Exception('Connexion Spotify abandonnée (pas de réponse en 5 minutes).');
    } finally {
      await server.close(force: true);
    }
  }

  Future<void> spotifySignOut() async {
    _config.remove('spotifyRefresh');
    _config.remove('spotifyAccess');
    _config.remove('spotifyExpiry');
    _config.remove('spotifyUser');
    await _saveConfig();
  }

  void _storeToken(Map<String, dynamic> j) {
    _config['spotifyAccess'] = j['access_token'];
    if (j['refresh_token'] != null) _config['spotifyRefresh'] = j['refresh_token'];
    _config['spotifyExpiry'] =
        DateTime.now().add(Duration(seconds: ((j['expires_in'] as num?) ?? 3600).toInt() - 60)).millisecondsSinceEpoch;
  }

  Future<Map<String, dynamic>> _spotifyToken(Map<String, String> form) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.https('accounts.spotify.com', '/api/token'));
      req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
      req.write(Uri(queryParameters: form).query);
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      final j = jsonDecode(body) as Map<String, dynamic>;
      if (res.statusCode != 200) {
        throw Exception('Spotify : ${j['error_description'] ?? j['error'] ?? 'HTTP ${res.statusCode}'}');
      }
      return j;
    } finally {
      client.close();
    }
  }

  Future<String> _spotifyAccess() async {
    final exp = (_config['spotifyExpiry'] as num?)?.toInt() ?? 0;
    if (_config['spotifyAccess'] != null && DateTime.now().millisecondsSinceEpoch < exp) {
      return _config['spotifyAccess'] as String;
    }
    final refresh = _config['spotifyRefresh'] as String?;
    if (refresh == null) throw Exception('Connecte-toi d\'abord à Spotify.');
    try {
      _storeToken(await _spotifyToken(
          {'grant_type': 'refresh_token', 'refresh_token': refresh, 'client_id': spotifyClientId ?? ''}));
    } catch (e) {
      await spotifySignOut();
      throw Exception('Session Spotify expirée, reconnecte-toi. ($e)');
    }
    await _saveConfig();
    return _config['spotifyAccess'] as String;
  }

  Future<Map<String, dynamic>> _spotifyGet(String pathOrUrl) async {
    final token = await _spotifyAccess();
    final uri = pathOrUrl.startsWith('http') ? Uri.parse(pathOrUrl) : Uri.parse('https://api.spotify.com$pathOrUrl');
    return _getJson(uri, headers: {'Authorization': 'Bearer $token'});
  }

  Future<List<RemotePlaylist>> spotifyPlaylists() async {
    final out = <RemotePlaylist>[const RemotePlaylist(source: 'spotify', id: 'liked', name: 'Titres likés')];
    String? next = '/v1/me/playlists?limit=50';
    while (next != null) {
      final j = await _spotifyGet(next);
      for (final p in (j['items'] as List? ?? []).whereType<Map>()) {
        final images = p['images'] as List?;
        final counts = (p['items'] ?? p['tracks']) as Map?;
        out.add(RemotePlaylist(
          source: 'spotify',
          id: '${p['id']}',
          name: '${p['name']}',
          count: (counts?['total'] as num?)?.toInt(),
          imageUrl: images != null && images.isNotEmpty ? '${(images.first as Map)['url']}' : null,
        ));
      }
      next = j['next'] as String?;
    }
    return out;
  }

  Future<List<ImportedTrack>> spotifyPlaylistTracks(String id) async {
    final out = <ImportedTrack>[];
    String? next = id == 'liked' ? '/v1/me/tracks?limit=50' : '/v1/playlists/$id/items?limit=50';
    while (next != null) {
      final j = await _spotifyGet(next);
      for (final it in (j['items'] as List? ?? []).whereType<Map>()) {
        final t = (it['item'] ?? it['track']) as Map?;
        if (t == null || t['type'] == 'episode' || t['is_local'] == true) continue;
        final album = t['album'] as Map?;
        final images = album?['images'] as List?;
        out.add(_clean(ImportedTrack(
          title: '${t['name']}',
          artist: (t['artists'] as List? ?? []).whereType<Map>().map((a) => a['name']).join(', '),
          album: album?['album_type'] == 'single' ? null : album?['name'] as String?,
          durationMs: (t['duration_ms'] as num?)?.toInt(),
          coverUrl: images != null && images.isNotEmpty ? '${(images.first as Map)['url']}' : null,
        )));
      }
      next = j['next'] as String?;
    }
    return out;
  }

  // ---------------------------------------------------------------- Liens

  /// Playlist ou album à partir d'un lien collé (YouTube, Spotify, Deezer).
  Future<({String name, String source, List<ImportedTrack> tracks})> fromLink(String link) async {
    var url = link.trim();
    if (!url.startsWith('http')) url = 'https://$url';
    var uri = Uri.parse(url);
    // Liens courts Deezer : on suit la redirection.
    if (uri.host.contains('deezer.page.link') || uri.host.startsWith('link.deezer')) {
      uri = await _resolveRedirect(uri);
    }
    final host = uri.host;
    if (host.contains('youtube.com') || host.contains('youtu.be')) {
      final r = await youtube.playlistItems(url);
      return (
        name: r.title,
        source: 'youtube',
        tracks: r.items
            .map((v) => ImportedTrack(
                title: v.title, artist: v.author, durationMs: v.duration?.inMilliseconds, youtubeId: v.id))
            .toList(),
      );
    }
    final m = RegExp(r'/(playlist|album)/([A-Za-z0-9]+)').firstMatch(uri.path);
    if (m == null) throw Exception('Lien non reconnu : colle le lien d\'une playlist ou d\'un album.');
    final kind = m.group(1)!;
    final id = m.group(2)!;
    if (host.contains('spotify.com')) {
      // Playlist à soi avec un compte connecté : l'API donne tout (albums, pochettes).
      if (kind == 'playlist' && spotifyConnected) {
        try {
          final meta = await _spotifyGet('/v1/playlists/$id?fields=name');
          final tracks = await spotifyPlaylistTracks(id);
          if (tracks.isNotEmpty) return (name: '${meta['name']}', source: 'spotify', tracks: tracks);
        } catch (_) {}
      }
      return _spotifyEmbed(kind, id);
    }
    if (host.contains('deezer.com')) return _deezer(kind, id);
    throw Exception('Service non pris en charge (YouTube, Spotify ou Deezer).');
  }

  /// Playlists et albums publics Spotify, sans connexion : page « embed ».
  Future<({String name, String source, List<ImportedTrack> tracks})> _spotifyEmbed(String kind, String id) async {
    final html = await _getText(Uri.parse('https://open.spotify.com/embed/$kind/$id'));
    final m = RegExp(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', dotAll: true).firstMatch(html);
    if (m == null) throw Exception('Playlist Spotify introuvable (privée ?). Connecte ton compte Spotify.');
    final data = jsonDecode(m.group(1)!) as Map<String, dynamic>;
    final entity = (((data['props'] as Map?)?['pageProps'] as Map?)?['state'] as Map?)?['data']?['entity'] as Map?;
    if (entity == null) throw Exception('Format Spotify inattendu.');
    final name = '${entity['name'] ?? entity['title'] ?? 'Spotify'}';
    final tracks = <ImportedTrack>[];
    for (final t in (entity['trackList'] as List? ?? []).whereType<Map>()) {
      tracks.add(_clean(ImportedTrack(
        title: '${t['title']}',
        artist: '${t['subtitle'] ?? ''}'.replaceAll(' ', ' '),
        album: kind == 'album' ? name : null,
        durationMs: (t['duration'] as num?)?.toInt(),
      )));
    }
    return (name: name, source: 'spotify', tracks: tracks);
  }

  /// Deezer : l'API publique ne demande aucune clé pour les playlists et albums publics.
  Future<({String name, String source, List<ImportedTrack> tracks})> _deezer(String kind, String id) async {
    final j = await _getJson(Uri.parse('https://api.deezer.com/$kind/$id'));
    if (j['error'] != null) throw Exception('Deezer : ${(j['error'] as Map)['message']}');
    final name = '${j['title']}';
    final tracks = <ImportedTrack>[];
    void addAll(List items) {
      for (final t in items.whereType<Map>()) {
        final album = (t['album'] as Map?) ?? (kind == 'album' ? j : null);
        tracks.add(_clean(ImportedTrack(
          title: '${t['title']}',
          artist: '${(t['artist'] as Map?)?['name'] ?? ''}',
          album: album?['title'] as String?,
          durationMs: ((t['duration'] as num?) ?? 0).toInt() * 1000,
          coverUrl: (album?['cover_xl'] ?? album?['cover_big']) as String?,
        )));
      }
    }

    var page = j['tracks'] as Map?;
    addAll(page?['data'] as List? ?? []);
    var next = page?['next'] as String?;
    while (next != null) {
      page = await _getJson(Uri.parse(next));
      addAll(page['data'] as List? ?? []);
      next = page['next'] as String?;
    }
    return (name: name, source: 'deezer', tracks: tracks);
  }

  /// Un « album » qui ne contient que ce titre est un single : il reste cassette.
  ImportedTrack _clean(ImportedTrack t) {
    final album = t.album?.trim();
    final single = album == null || album.isEmpty || album.toLowerCase() == t.title.trim().toLowerCase();
    return ImportedTrack(
      title: t.title,
      artist: t.artist,
      album: single ? null : album,
      durationMs: t.durationMs,
      youtubeId: t.youtubeId,
      coverUrl: t.coverUrl,
    );
  }

  // ---------------------------------------------------------------- Import

  ImportJob? _job;
  ImportJob? get job => _job;
  final List<ImportJob> _waiting = [];
  int get waiting => _waiting.length;

  /// Ajoute un import à la file. Les morceaux déjà présents ne sont pas retéléchargés.
  void enqueue(ImportJob job) {
    if (_job == null || _job!.finished) {
      _job = job;
      unawaited(_run(job));
    } else {
      _waiting.add(job);
    }
    notifyListeners();
  }

  void cancel() {
    _job?.cancelled = true;
    _waiting.clear();
    notifyListeners();
  }

  void dismiss() {
    if (_job?.finished ?? false) {
      _job = null;
      notifyListeners();
    }
  }

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

  Future<void> _run(ImportJob job) async {
    final emoji = switch (job.source) { 'spotify' => '🟢', 'deezer' => '💜', _ => '▶️' };
    final existing = library.playlists.where((p) => p.name == job.name).firstOrNull;
    final playlist = existing ?? await library.createPlaylist(job.name, emoji: emoji);

    for (; job.index < job.tracks.length && !job.cancelled; job.index++) {
      final t = job.tracks[job.index];
      job.current = '${t.artist} — ${t.title}';
      job.currentProgress = 0;
      notifyListeners();
      try {
        Track? track;
        // Déjà dans la collection (fichier local ou import précédent) ?
        if (t.youtubeId != null) track = library.byId('yt-${t.youtubeId}');
        track ??= library.tracks
            .where((x) => _norm(x.title) == _norm(t.title) && _norm(x.artist) == _norm(t.artist))
            .firstOrNull;
        if (track != null) {
          job.alreadyHad++;
        } else {
          var ytId = t.youtubeId;
          YtResult? hint;
          if (ytId == null) {
            hint = await youtube.findBest(t.title, t.artist, durationMs: t.durationMs);
            if (hint == null) throw Exception('introuvable sur YouTube');
            ytId = hint.id;
            track = library.byId('yt-$ytId');
          }
          if (track == null) {
            track = await youtube.download(ytId, hint: hint, format: job.format, onProgress: (p) {
              job.currentProgress = p.clamp(0, 1);
              notifyListeners();
            });
            // Spotify/Deezer ont des infos plus propres que le titre de la vidéo.
            if (t.youtubeId == null) {
              track.title = t.title;
              track.artist = t.artist;
              track.album = t.album;
              if (t.coverUrl != null) track.coverPath = await _downloadCover(t.coverUrl!) ?? track.coverPath;
            }
            await library.addTrack(track);
            job.added++;
            if (!job.format.matches(track.path)) job.unconverted++;
          } else {
            job.alreadyHad++;
          }
        }
        await library.addToPlaylist(playlist, track);
      } catch (e) {
        job.failures.add('${t.artist} — ${t.title} : ${'$e'.replaceFirst('Exception: ', '')}');
      }
    }
    job.current = null;
    job.finished = true;
    notifyListeners();
    if (_waiting.isNotEmpty) {
      _job = _waiting.removeAt(0);
      notifyListeners();
      await _run(_job!);
    }
  }

  Future<String?> _downloadCover(String url) async {
    try {
      final support = await getApplicationSupportDirectory();
      final name = sha1.convert(utf8.encode(url)).toString().substring(0, 16);
      final file = File('${support.path}${Platform.pathSeparator}covers${Platform.pathSeparator}import-$name.jpg');
      if (await file.exists()) return file.path;
      await file.parent.create(recursive: true);
      final client = HttpClient();
      try {
        final res = await (await client.getUrl(Uri.parse(url))).close();
        if (res.statusCode != 200) return null;
        await res.pipe(file.openWrite());
        return file.path;
      } finally {
        client.close();
      }
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- HTTP

  static const _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/131.0.0.0 Safari/537.36';

  Future<String> _getText(Uri uri, {Map<String, String> headers = const {}}) async {
    final client = HttpClient()..userAgent = _ua;
    try {
      final req = await client.getUrl(uri);
      headers.forEach(req.headers.set);
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 401) throw Exception('Session expirée, reconnecte-toi.');
      if (res.statusCode == 403) throw Exception('Accès refusé (HTTP 403). $body');
      if (res.statusCode == 429) throw Exception('Trop de requêtes, réessaie dans un moment.');
      if (res.statusCode >= 400) throw Exception('HTTP ${res.statusCode}');
      return body;
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>> _getJson(Uri uri, {Map<String, String> headers = const {}}) async =>
      jsonDecode(await _getText(uri, headers: headers)) as Map<String, dynamic>;

  Future<Uri> _resolveRedirect(Uri uri) async {
    final client = HttpClient()..userAgent = _ua;
    try {
      var current = uri;
      for (var i = 0; i < 5; i++) {
        final req = await client.getUrl(current)..followRedirects = false;
        final res = await req.close();
        await res.drain<void>();
        final loc = res.headers.value(HttpHeaders.locationHeader);
        if (loc == null) return current;
        current = current.resolve(loc);
      }
      return current;
    } finally {
      client.close();
    }
  }
}

/// Ouvre une adresse dans le navigateur du système (PC).
Future<void> openInBrowser(String url) async {
  if (Platform.isWindows) {
    await Process.start('rundll32', ['url.dll,FileProtocolHandler', url]);
  } else if (Platform.isMacOS) {
    await Process.start('open', [url]);
  } else {
    await Process.start('xdg-open', [url]);
  }
}
