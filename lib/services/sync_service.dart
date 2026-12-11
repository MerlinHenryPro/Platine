import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';

import '../models/sleeve.dart';
import '../models/track.dart';
import 'audio_handler.dart';
import 'library_service.dart';

/// Port HTTP de Platine sur le réseau local, et port UDP de découverte.
const kSyncPort = 47321;
const kDiscoveryPort = 47322;

/// Un autre appareil Platine sur le même Wi-Fi.
class SyncPeer {
  final String id;
  String name;
  String host;
  int port;
  String? code; // code de jumelage de l'autre appareil, mémorisé une fois saisi
  DateTime lastSeen;

  SyncPeer({
    required this.id,
    required this.name,
    required this.host,
    this.port = kSyncPort,
    this.code,
    DateTime? lastSeen,
  }) : lastSeen = lastSeen ?? DateTime.fromMillisecondsSinceEpoch(0);

  bool get paired => code != null;
  bool get online => DateTime.now().difference(lastSeen) < const Duration(seconds: 12);
  String get base => 'http://$host:$port';

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'host': host, 'port': port, 'code': code};
  factory SyncPeer.fromJson(Map<String, dynamic> j) => SyncPeer(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Appareil',
        host: j['host'] as String,
        port: j['port'] as int? ?? kSyncPort,
        code: j['code'] as String?,
      );
}

/// Un morceau tel que décrit par un autre appareil.
class RemoteTrack {
  final String id;
  final String title;
  final String artist;
  final String? album;
  final String? albumArtist;
  final int? trackNumber;
  final int durationMs;
  final String fileName;
  final int size;
  final bool hasCover;

  RemoteTrack.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        title = j['title'] as String? ?? 'Sans titre',
        artist = j['artist'] as String? ?? 'Artiste inconnu',
        album = j['album'] as String?,
        albumArtist = j['albumArtist'] as String?,
        trackNumber = j['trackNumber'] as int?,
        durationMs = j['durationMs'] as int? ?? 0,
        fileName = j['fileName'] as String? ?? 'morceau',
        size = j['size'] as int? ?? 0,
        hasCover = j['hasCover'] as bool? ?? false;

  Map<String, dynamic> meta() => {
        'title': title,
        'artist': artist,
        'album': album,
        'albumArtist': albumArtist,
        'trackNumber': trackNumber,
        'durationMs': durationMs,
      };
}

/// Une playlist telle que décrite par un autre appareil.
class RemotePlaylist {
  final String id;
  final String name;
  final String? emoji;
  final List<String> trackIds;

  RemotePlaylist.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = j['name'] as String? ?? 'Playlist',
        emoji = j['emoji'] as String?,
        trackIds = (j['trackIds'] as List? ?? []).cast<String>();
}

/// Progression d'un transfert en cours.
class TransferProgress {
  final String label;
  final int done;
  final int total;
  final double current; // 0..1 pour le fichier en cours
  const TransferProgress(this.label, this.done, this.total, this.current);
  double get overall => total == 0 ? 1 : (done + current) / total;
}

/// Synchro PC/mobile sur le réseau local :
/// - chaque appareil fait tourner un petit serveur HTTP (bibliothèque, fichiers, réception) ;
/// - les appareils s'annoncent en UDP broadcast pour se trouver tout seuls ;
/// - un code de jumelage à 6 chiffres protège l'accès (saisi une seule fois par appareil).
class SyncService extends ChangeNotifier {
  final LibraryService library;
  final PlatineAudioHandler audio;

  SyncService({required this.library, required this.audio});

  late String deviceId;
  late String deviceName;
  late String code;
  final Map<String, SyncPeer> _peers = {};
  HttpServer? _server;
  RawDatagramSocket? _udp;
  Timer? _announceTimer;
  late Directory _dataDir;
  late Directory receiveDir;
  List<String> localAddresses = [];
  String? lastError;
  TransferProgress? progress;
  bool _cancel = false;

  /// Android : garder Platine joignable quand l'appli est réduite
  /// (service de premier plan avec une notification discrète).
  bool background = true;

  /// Dernier message reçu d'un autre appareil (ex. « 3 morceaux reçus de PC »).
  final ValueNotifier<String?> incoming = ValueNotifier(null);

  bool get running => _server != null;
  List<SyncPeer> get peers => _peers.values.toList()
    ..sort((a, b) {
      if (a.online != b.online) return a.online ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

  // ---------- Démarrage ----------

  Future<void> init() async {
    _dataDir = await getApplicationSupportDirectory();
    receiveDir = await _defaultReceiveDir();
    await _load();
    await start();
  }

  Future<Directory> _defaultReceiveDir() async {
    Directory base;
    if (Platform.isAndroid) {
      // Dossier de l'appli sur le stockage partagé (pas de permission requise).
      base = (await getExternalStorageDirectory()) ?? await getApplicationDocumentsDirectory();
    } else {
      base = await getApplicationDocumentsDirectory();
    }
    final d = Directory('${base.path}${Platform.pathSeparator}Platine${Platform.pathSeparator}Reçus');
    await d.create(recursive: true);
    return d;
  }

  File get _file => File('${_dataDir.path}/sync.json');

  Future<void> _load() async {
    final rnd = Random.secure();
    try {
      if (await _file.exists()) {
        final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
        deviceId = j['deviceId'] as String;
        deviceName = j['deviceName'] as String;
        code = j['code'] as String;
        background = j['background'] as bool? ?? true;
        for (final p in (j['peers'] as List? ?? [])) {
          final peer = SyncPeer.fromJson(p as Map<String, dynamic>);
          _peers[peer.id] = peer;
        }
        return;
      }
    } catch (_) {}
    deviceId = List.generate(12, (_) => rnd.nextInt(16).toRadixString(16)).join();
    deviceName = _guessName();
    code = (100000 + rnd.nextInt(900000)).toString();
    await _save();
  }

  String _guessName() {
    final host = Platform.localHostname;
    if (host.isNotEmpty && host != 'localhost') return host;
    if (Platform.isAndroid) return 'Téléphone Android';
    if (Platform.isIOS) return 'iPhone';
    if (Platform.isWindows) return 'PC Windows';
    return 'Appareil Platine';
  }

  Future<void> _save() async {
    await _file.writeAsString(jsonEncode({
      'deviceId': deviceId,
      'deviceName': deviceName,
      'code': code,
      'background': background,
      'peers': _peers.values.where((p) => p.paired).map((p) => p.toJson()).toList(),
    }));
  }

  Future<void> rename(String name) async {
    if (name.trim().isEmpty) return;
    deviceName = name.trim();
    await _save();
    _announce();
    notifyListeners();
  }

  // ---------- Arrière-plan (Android) ----------

  bool get backgroundSupported => Platform.isAndroid;

  /// À appeler quand l'appli est au premier plan (Android interdit de lancer
  /// un service de premier plan depuis l'arrière-plan).
  Future<void> startBackground() async {
    if (!backgroundSupported || !background) return;
    try {
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'fr.platine.sync',
          channelName: 'Synchro Platine',
          channelDescription: 'Garde Platine joignable par tes autres appareils.',
          channelImportance: NotificationChannelImportance.MIN,
          priority: NotificationPriority.MIN,
          onlyAlertOnce: true,
          showWhen: false,
        ),
        iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
      if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (await FlutterForegroundTask.isRunningService) return;
      await FlutterForegroundTask.startService(
        serviceId: 4732,
        serviceTypes: [ForegroundServiceTypes.specialUse],
        notificationTitle: 'Platine : synchro active',
        notificationText: 'Tes autres appareils peuvent t\'envoyer ou écouter ta musique.',
        callback: syncServiceCallback,
      );
    } catch (e) {
      debugPrint('Synchro en arrière-plan impossible : $e');
    }
  }

  Future<void> setBackground(bool on) async {
    background = on;
    await _save();
    notifyListeners();
    if (!backgroundSupported) return;
    if (on) {
      await startBackground();
    } else {
      try {
        await FlutterForegroundTask.stopService();
      } catch (_) {}
    }
  }

  /// Ouvre le réglage Android pour ne pas mettre Platine en veille.
  Future<void> openBatterySettings() async {
    if (!backgroundSupported) return;
    try {
      if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
        await FlutterForegroundTask.openIgnoreBatteryOptimizationSettings();
      }
    } catch (_) {}
  }

  Future<void> start() async {
    if (_server != null) return;
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, kSyncPort, shared: true);
      _server!.listen(_handle, onError: (_) {});
    } catch (e) {
      lastError = 'Serveur de synchro indisponible : $e';
    }
    try {
      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, kDiscoveryPort, reuseAddress: true);
      _udp!.broadcastEnabled = true;
      _udp!.listen(_onDatagram);
      _announceTimer = Timer.periodic(const Duration(seconds: 4), (_) => _announce());
      _announce();
    } catch (e) {
      lastError ??= 'Découverte automatique indisponible : ajoute l\'appareil par son adresse IP.';
    }
    await refreshAddresses();
    notifyListeners();
  }

  Future<void> refreshAddresses() async {
    try {
      final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
      localAddresses = [
        for (final i in ifs)
          for (final a in i.addresses)
            if (!a.isLoopback && !a.isLinkLocal) a.address,
      ];
    } catch (_) {}
  }

  @override
  void dispose() {
    _announceTimer?.cancel();
    _udp?.close();
    _server?.close(force: true);
    super.dispose();
  }

  // ---------- Découverte ----------

  void _announce() {
    final udp = _udp;
    if (udp == null) return;
    final msg = utf8.encode(jsonEncode({
      'app': 'platine',
      'v': 1,
      'id': deviceId,
      'name': deviceName,
      'port': kSyncPort,
    }));
    try {
      udp.send(msg, InternetAddress('255.255.255.255'), kDiscoveryPort);
    } catch (_) {}
  }

  void _onDatagram(RawSocketEvent e) {
    if (e != RawSocketEvent.read) return;
    final d = _udp?.receive();
    if (d == null) return;
    try {
      final j = jsonDecode(utf8.decode(d.data)) as Map<String, dynamic>;
      if (j['app'] != 'platine') return;
      final id = j['id'] as String;
      if (id == deviceId) return;
      final peer = _peers.putIfAbsent(
          id, () => SyncPeer(id: id, name: j['name'] as String? ?? 'Appareil', host: d.address.address));
      final changed = peer.host != d.address.address || peer.name != j['name'] || !peer.online;
      peer
        ..host = d.address.address
        ..name = j['name'] as String? ?? peer.name
        ..port = j['port'] as int? ?? kSyncPort
        ..lastSeen = DateTime.now();
      if (changed) notifyListeners();
    } catch (_) {}
  }

  /// Ajout manuel par adresse IP (si le Wi-Fi bloque la découverte).
  Future<SyncPeer> addByAddress(String host, String peerCode) async {
    final h = host.trim().replaceFirst(RegExp(r'^https?://'), '').split(':').first;
    final info = await _getJson(Uri.parse('http://$h:$kSyncPort/info'));
    final peer = SyncPeer(
      id: info['id'] as String,
      name: info['name'] as String? ?? h,
      host: h,
      lastSeen: DateTime.now(),
    );
    _peers[peer.id] = peer;
    await pair(peer, peerCode);
    return peer;
  }

  /// Vérifie le code affiché sur l'autre appareil et le mémorise.
  Future<void> pair(SyncPeer peer, String peerCode) async {
    final c = peerCode.trim();
    final res = await _getJson(Uri.parse('${peer.base}/hello?k=$c&from=${Uri.encodeComponent(deviceName)}'));
    if (res['ok'] != true) throw Exception('Code incorrect.');
    peer
      ..code = c
      ..lastSeen = DateTime.now();
    await _save();
    notifyListeners();
  }

  Future<void> forget(SyncPeer peer) async {
    peer.code = null;
    if (!peer.online) _peers.remove(peer.id);
    await _save();
    notifyListeners();
  }

  // ---------- Client : parler à un autre appareil ----------

  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 6);

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    try {
      final req = await _http.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 403) throw Exception('Code de jumelage refusé.');
      if (res.statusCode != 200) throw Exception('Erreur ${res.statusCode}');
      return jsonDecode(body) as Map<String, dynamic>;
    } on SocketException {
      throw Exception('Appareil injoignable. Vérifie qu\'il est sur le même Wi-Fi et que Platine est ouvert.');
    } on TimeoutException {
      throw Exception('L\'appareil ne répond pas.');
    }
  }

  Uri trackUri(SyncPeer p, String trackId) => Uri.parse('${p.base}/track/$trackId?k=${p.code}');
  Uri coverUri(SyncPeer p, String trackId) => Uri.parse('${p.base}/cover/$trackId?k=${p.code}');

  /// Bibliothèque de l'autre appareil : morceaux et playlists.
  Future<(List<RemoteTrack>, List<RemotePlaylist>)> remoteLibrary(SyncPeer p) async {
    final j = await _getJson(Uri.parse('${p.base}/library?k=${p.code}'));
    p.lastSeen = DateTime.now();
    return (
      (j['tracks'] as List).map((t) => RemoteTrack.fromJson(t as Map<String, dynamic>)).toList(),
      (j['playlists'] as List? ?? []).map((t) => RemotePlaylist.fromJson(t as Map<String, dynamic>)).toList(),
    );
  }

  /// Écouter ici, en streaming, des morceaux stockés sur l'autre appareil.
  Future<void> streamHere(SyncPeer p, List<RemoteTrack> tracks, {int startIndex = 0}) async {
    final list = [
      for (final t in tracks)
        Track(
          id: 'remote:${p.id}:${t.id}',
          path: trackUri(p, t.id).toString(),
          title: t.title,
          artist: t.artist,
          album: t.album,
          albumArtist: t.albumArtist,
          trackNumber: t.trackNumber,
          durationMs: t.durationMs,
        ),
    ];
    await audio.playTracks(list, startIndex: startIndex);
  }

  /// Faire jouer l'autre appareil : il lit en streaming les fichiers de celui-ci.
  Future<void> playThere(SyncPeer p, List<Track> tracks, {int startIndex = 0, Duration? position}) async {
    final me = await _addressFor(p.host);
    final body = jsonEncode({
      'from': deviceName,
      'startIndex': startIndex,
      'positionMs': position?.inMilliseconds ?? 0,
      'tracks': [
        for (final t in tracks)
          {
            ..._describe(t),
            'url': 'http://$me:$kSyncPort/track/${t.id}?k=$code',
          }
      ],
    });
    await _post(Uri.parse('${p.base}/play?k=${p.code}'), utf8.encode(body), contentType: ContentType.json);
  }

  /// Adresse locale sur le même réseau que [peerHost] (pour que l'autre appareil puisse nous joindre).
  Future<String> _addressFor(String peerHost) async {
    await refreshAddresses();
    final prefix = peerHost.split('.').take(3).join('.');
    return localAddresses.firstWhere((a) => a.startsWith('$prefix.'),
        orElse: () => localAddresses.isNotEmpty ? localAddresses.first : '127.0.0.1');
  }

  Future<void> _post(Uri uri, List<int> body, {ContentType? contentType}) async {
    try {
      final req = await _http.postUrl(uri);
      if (contentType != null) req.headers.contentType = contentType;
      req.contentLength = body.length;
      req.add(body);
      final res = await req.close().timeout(const Duration(seconds: 20));
      await res.drain<void>();
      if (res.statusCode == 403) throw Exception('Code de jumelage refusé.');
      if (res.statusCode != 200) throw Exception('Erreur ${res.statusCode}');
    } on SocketException {
      throw Exception('Appareil injoignable.');
    }
  }

  void cancelTransfer() => _cancel = true;

  /// Récupérer sur cet appareil des morceaux choisis sur l'autre.
  /// [playlists] : playlists cochées, recréées ici avec les morceaux reçus.
  Future<int> download(SyncPeer p, List<RemoteTrack> tracks, {List<RemotePlaylist> playlists = const []}) async {
    _cancel = false;
    var ok = 0;
    final localIds = <String, String>{}; // id distant -> id local
    try {
      for (var i = 0; i < tracks.length; i++) {
        if (_cancel) break;
        final t = tracks[i];
        _setProgress(TransferProgress('Réception : ${t.title}', i, tracks.length, 0));
        final (dest, existing) = await _uniqueFile(t.fileName, t.size);
        if (dest == null) {
          if (existing != null) localIds[t.id] = existing.id;
          ok++; // déjà présent
          continue;
        }
        final req = await _http.getUrl(trackUri(p, t.id));
        final res = await req.close();
        if (res.statusCode != 200) {
          await res.drain<void>();
          throw Exception('Erreur ${res.statusCode} sur « ${t.title} »');
        }
        final total = res.contentLength > 0 ? res.contentLength : t.size;
        final tmp = File('${dest.path}.part');
        final sink = tmp.openWrite();
        var got = 0;
        await for (final chunk in res) {
          if (_cancel) break;
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) _setProgress(TransferProgress('Réception : ${t.title}', i, tracks.length, got / total));
        }
        await sink.close();
        if (_cancel) {
          await tmp.delete();
          break;
        }
        await tmp.rename(dest.path);
        String? cover;
        if (t.hasCover) cover = await _fetchCover(p, t.id, dest.path);
        final local = await library.importReceived(dest.path, t.meta(), coverPath: cover);
        localIds[t.id] = local.id;
        ok++;
      }
      for (final pl in playlists) {
        final ids = pl.trackIds.map((id) => localIds[id]).whereType<String>().toList();
        await _mergePlaylist(pl.name, pl.emoji, ids);
      }
    } finally {
      _setProgress(null);
    }
    return ok;
  }

  Future<String?> _fetchCover(SyncPeer p, String id, String audioPath) async {
    try {
      final req = await _http.getUrl(coverUri(p, id));
      final res = await req.close();
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      final bytes = await res.fold<List<int>>([], (a, b) => a..addAll(b));
      final ext = (res.headers.contentType?.subType ?? 'jpeg').contains('png') ? 'png' : 'jpg';
      final f = File('${_dataDir.path}/covers/recu_$id.$ext');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes);
      return f.path;
    } catch (_) {
      return null;
    }
  }

  /// Envoyer vers l'autre appareil des morceaux choisis ici.
  /// [playlists] : playlists cochées, recréées sur l'autre appareil.
  Future<int> upload(SyncPeer p, List<Track> tracks, {List<Playlist> playlists = const []}) async {
    _cancel = false;
    var ok = 0;
    final remoteIds = <String, String>{}; // id ici -> id là-bas
    try {
      for (var i = 0; i < tracks.length; i++) {
        if (_cancel) break;
        final t = tracks[i];
        final f = File(t.path);
        if (!await f.exists()) continue;
        final size = await f.length();
        _setProgress(TransferProgress('Envoi : ${t.title}', i, tracks.length, 0));
        final meta = base64Url.encode(utf8.encode(jsonEncode({
          ..._describe(t),
          'from': deviceName,
          'batch': tracks.length,
          'index': i,
        })));
        final req = await _http.postUrl(Uri.parse('${p.base}/upload?k=${p.code}'));
        req.headers.set('x-platine-meta', meta);
        req.contentLength = size;
        var sent = 0;
        await req.addStream(f.openRead().map((chunk) {
          sent += chunk.length;
          _setProgress(TransferProgress('Envoi : ${t.title}', i, tracks.length, sent / size));
          return chunk;
        }));
        final res = await req.close();
        final body = await res.transform(utf8.decoder).join();
        if (res.statusCode == 403) throw Exception('Code de jumelage refusé.');
        if (res.statusCode != 200) throw Exception('Erreur ${res.statusCode} sur « ${t.title} »');
        final id = (jsonDecode(body) as Map<String, dynamic>)['id'];
        if (id is String) remoteIds[t.id] = id;
        ok++;
      }
      for (final pl in playlists) {
        final ids = pl.trackIds.map((id) => remoteIds[id]).whereType<String>().toList();
        if (ids.isEmpty) continue;
        await _post(
          Uri.parse('${p.base}/playlist?k=${p.code}'),
          utf8.encode(jsonEncode({'name': pl.name, 'emoji': pl.emoji, 'trackIds': ids, 'from': deviceName})),
          contentType: ContentType.json,
        );
      }
    } finally {
      _setProgress(null);
    }
    return ok;
  }

  void _setProgress(TransferProgress? p) {
    progress = p;
    notifyListeners();
  }

  /// Fichier de destination libre, ou (null, morceau) si le même fichier (nom + taille) est déjà reçu.
  Future<(File?, Track?)> _uniqueFile(String fileName, int size) async {
    final safe = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final dot = safe.lastIndexOf('.');
    final stem = dot > 0 ? safe.substring(0, dot) : safe;
    final ext = dot > 0 ? safe.substring(dot) : '';
    var f = File('${receiveDir.path}${Platform.pathSeparator}$safe');
    var n = 2;
    while (await f.exists()) {
      if (size > 0 && await f.length() == size) {
        if (!library.containsPath(f.path)) await library.importPaths([f.path]);
        return (null, library.trackByPath(f.path));
      }
      f = File('${receiveDir.path}${Platform.pathSeparator}$stem ($n)$ext');
      n++;
    }
    return (f, null);
  }

  /// Ajoute les morceaux à la playlist du même nom (créée si besoin).
  Future<void> _mergePlaylist(String name, String? emoji, List<String> trackIds) async {
    final tracks = trackIds.map(library.trackById).whereType<Track>().toList();
    if (tracks.isEmpty) return;
    final pl = library.playlists.where((x) => x.name == name).firstOrNull ??
        await library.createPlaylist(name, emoji: emoji);
    await library.addAllToPlaylist(pl, tracks);
  }

  Map<String, dynamic> _describe(Track t) {
    final f = File(t.path);
    return {
      'id': t.id,
      'title': t.title,
      'artist': t.artist,
      'album': t.album,
      'albumArtist': t.albumArtist,
      'trackNumber': t.trackNumber,
      'durationMs': t.durationMs,
      'fileName': t.path.split(RegExp(r'[\\/]')).last,
      'size': f.existsSync() ? f.lengthSync() : 0,
      'hasCover': t.coverPath != null && File(t.coverPath!).existsSync(),
    };
  }

  // ---------- Serveur : répondre aux autres appareils ----------

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final seg = req.uri.pathSegments;
    try {
      final path = seg.isEmpty ? '' : seg.first;
      if (path == 'info') {
        return await _json(res, {'app': 'platine', 'id': deviceId, 'name': deviceName});
      }
      if (req.uri.queryParameters['k'] != code) {
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }
      switch (path) {
        case 'hello':
          final from = req.uri.queryParameters['from'];
          if (from != null) incoming.value = '« $from » est maintenant jumelé avec cet appareil.';
          return await _json(res, {'ok': true, 'id': deviceId, 'name': deviceName});
        case 'library':
          return await _json(res, {
            'tracks': [
              for (final t in library.tracks)
                if (!t.path.startsWith('http')) _describe(t)
            ],
            'playlists': [
              for (final pl in library.playlists)
                {'id': pl.id, 'name': pl.name, 'emoji': pl.emoji, 'trackIds': pl.trackIds},
            ],
          });
        case 'track' when seg.length > 1:
          final t = library.trackById(seg[1]);
          if (t == null) return await _notFound(res);
          return await _serveFile(req, File(t.path));
        case 'cover' when seg.length > 1:
          final t = library.trackById(seg[1]);
          if (t?.coverPath == null) return await _notFound(res);
          return await _serveFile(req, File(t!.coverPath!));
        case 'upload' when req.method == 'POST':
          return await _receiveUpload(req);
        case 'playlist' when req.method == 'POST':
          final j = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
          await _mergePlaylist(j['name'] as String? ?? 'Playlist', j['emoji'] as String?,
              (j['trackIds'] as List? ?? []).cast<String>());
          incoming.value = 'Playlist « ${j['name']} » reçue de ${j['from'] ?? 'l\'autre appareil'}.';
          return await _json(res, {'ok': true});
        case 'play' when req.method == 'POST':
          return await _receivePlay(req);
      }
      return await _notFound(res);
    } catch (e) {
      try {
        res.statusCode = HttpStatus.internalServerError;
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> _json(HttpResponse res, Object body) async {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    await res.close();
  }

  Future<void> _notFound(HttpResponse res) async {
    res.statusCode = HttpStatus.notFound;
    await res.close();
  }

  static const _mime = {
    'mp3': 'audio/mpeg',
    'm4a': 'audio/mp4',
    'mp4': 'video/mp4',
    'aac': 'audio/aac',
    'flac': 'audio/flac',
    'ogg': 'audio/ogg',
    'opus': 'audio/ogg',
    'wav': 'audio/wav',
    'webm': 'audio/webm',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
  };

  /// Envoie un fichier en gérant les requêtes partielles (Range) : indispensable
  /// pour pouvoir avancer/reculer dans un morceau écouté en streaming.
  Future<void> _serveFile(HttpRequest req, File f) async {
    final res = req.response;
    if (!await f.exists()) return _notFound(res);
    final len = await f.length();
    final ext = f.path.split('.').last.toLowerCase();
    final type = _mime[ext] ?? 'application/octet-stream';
    res.headers
      ..set(HttpHeaders.contentTypeHeader, type)
      ..set(HttpHeaders.acceptRangesHeader, 'bytes');
    var start = 0;
    var end = len - 1;
    final range = req.headers.value(HttpHeaders.rangeHeader);
    final m = range == null ? null : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
    if (m != null) {
      if (m[1]!.isEmpty && m[2]!.isNotEmpty) {
        start = max(0, len - int.parse(m[2]!));
      } else {
        start = int.tryParse(m[1]!) ?? 0;
        if (m[2]!.isNotEmpty) end = min(int.parse(m[2]!), len - 1);
      }
      if (start >= len || start > end) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$len');
        await res.close();
        return;
      }
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$len');
    }
    res.contentLength = end - start + 1;
    if (req.method == 'HEAD') {
      await res.close();
      return;
    }
    await res.addStream(f.openRead(start, end + 1));
    await res.close();
  }

  Future<void> _receiveUpload(HttpRequest req) async {
    final raw = req.headers.value('x-platine-meta');
    final meta = raw == null
        ? <String, dynamic>{}
        : jsonDecode(utf8.decode(base64Url.decode(raw))) as Map<String, dynamic>;
    final name = meta['fileName'] as String? ?? 'morceau-${DateTime.now().millisecondsSinceEpoch}';
    final size = req.contentLength;
    final (dest, existing) = await _uniqueFile(name, size);
    if (dest == null) {
      await req.drain<void>();
      return _json(req.response, {'ok': true, 'skipped': true, 'id': existing?.id});
    }
    final tmp = File('${dest.path}.part');
    final sink = tmp.openWrite();
    await sink.addStream(req);
    await sink.close();
    if (size > 0 && await tmp.length() != size) {
      await tmp.delete();
      req.response.statusCode = HttpStatus.badRequest;
      await req.response.close();
      return;
    }
    await tmp.rename(dest.path);
    final local = await library.importReceived(dest.path, meta);
    final batch = meta['batch'] as int? ?? 1;
    final index = meta['index'] as int? ?? 0;
    if (index == batch - 1) {
      incoming.value = '${batch > 1 ? '$batch morceaux reçus' : '« ${meta['title']} » reçu'} de ${meta['from'] ?? 'l\'autre appareil'}.';
    }
    return _json(req.response, {'ok': true, 'id': local.id});
  }

  Future<void> _receivePlay(HttpRequest req) async {
    final j = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
    final tracks = [
      for (final t in (j['tracks'] as List).cast<Map<String, dynamic>>())
        Track(
          id: 'remote:${t['id']}',
          path: t['url'] as String,
          title: t['title'] as String? ?? 'Sans titre',
          artist: t['artist'] as String? ?? 'Artiste inconnu',
          album: t['album'] as String?,
          albumArtist: t['albumArtist'] as String?,
          trackNumber: t['trackNumber'] as int?,
          durationMs: t['durationMs'] as int? ?? 0,
        ),
    ];
    if (tracks.isEmpty) return _json(req.response, {'ok': false});
    await _json(req.response, {'ok': true});
    final start = (j['startIndex'] as int? ?? 0).clamp(0, tracks.length - 1);
    await audio.playTracks(tracks, startIndex: start);
    final pos = j['positionMs'] as int? ?? 0;
    if (pos > 0) await audio.seek(Duration(milliseconds: pos));
    incoming.value = 'Lecture lancée depuis ${j['from'] ?? 'l\'autre appareil'}.';
  }
}

/// Le service de premier plan sert seulement à garder l'appli en vie :
/// le serveur de synchro tourne dans l'isolate principal.
@pragma('vm:entry-point')
void syncServiceCallback() {
  FlutterForegroundTask.setTaskHandler(_KeepAliveHandler());
}

class _KeepAliveHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();
}
