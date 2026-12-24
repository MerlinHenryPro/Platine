import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cast_device.dart';

/// Google Cast (Google Home, Nest, Chromecast, Android TV).
///
/// Protocole CASTV2 : une connexion TLS, des messages protobuf qui contiennent du
/// JSON. L'appareil lance son lecteur standard et va chercher le fichier lui-même.
class GoogleCastLink extends CastLink {
  GoogleCastLink(super.device);

  static const _app = 'CC1AD845'; // lecteur multimédia standard de Google
  static const _nsConnection = 'urn:x-cast:com.google.cast.tp.connection';
  static const _nsHeartbeat = 'urn:x-cast:com.google.cast.tp.heartbeat';
  static const _nsReceiver = 'urn:x-cast:com.google.cast.receiver';
  static const _nsMedia = 'urn:x-cast:com.google.cast.media';
  static const _me = 'sender-0';
  static const _receiver = 'receiver-0';

  SecureSocket? _socket;
  final _buffer = BytesBuilder(copy: false);
  final _waiting = <int, Completer<Map<String, dynamic>>>{};
  int _requestId = 0;
  Timer? _heartbeat;
  DateTime _lastSeen = DateTime.now();
  int _beats = 0;

  String? _transport; // adresse du lecteur lancé sur l'appareil
  String? _session;
  Completer<void>? _launched;
  int? _media; // numéro du morceau en cours chez l'appareil
  int _loading = 0;
  int _seeking = 0;

  @override
  String? acceptedMime(List<String> mimes) {
    const ok = {'audio/mpeg', 'audio/mp4', 'audio/aac', 'audio/flac', 'audio/ogg', 'audio/wav', 'audio/webm'};
    return mimes.where(ok.contains).firstOrNull;
  }

  @override
  Future<void> connect() async {
    // Les appareils Cast ont un certificat auto-signé : c'est normal.
    final socket = await SecureSocket.connect(device.host, device.port,
        onBadCertificate: (_) => true, timeout: const Duration(seconds: 8));
    _socket = socket;
    socket.listen(_onData, onError: (_) => _lost(), onDone: _lost, cancelOnError: true);
    unawaited(socket.done.then((_) {}, onError: (_) => _lost()));

    _send(_receiver, _nsConnection, {'type': 'CONNECT'});
    _heartbeat = Timer.periodic(const Duration(seconds: 5), (_) => _beat());
    final launched = _launched = Completer<void>();
    final reply = await _request(_receiver, _nsReceiver, {'type': 'LAUNCH', 'appId': _app},
        timeout: const Duration(seconds: 20));
    if (reply['type'] == 'LAUNCH_ERROR') {
      throw CastRefused('« ${device.name} » n\'a pas pu lancer son lecteur.');
    }
    await launched.future.timeout(const Duration(seconds: 20));
    _send(_transport!, _nsConnection, {'type': 'CONNECT'});
  }

  void _beat() {
    if (DateTime.now().difference(_lastSeen) > const Duration(seconds: 16)) return _lost();
    _send(_receiver, _nsHeartbeat, {'type': 'PING'});
    // L'appareil n'annonce que les changements : on recale la position de temps en temps.
    _beats++;
    if (_beats.isEven && _media != null && _loading == 0) {
      _send(_transport!, _nsMedia, {'type': 'GET_STATUS', 'requestId': ++_requestId});
    }
  }

  void _lost() => _end('Connexion perdue avec « ${device.name} ».');

  void _end(String reason) {
    _heartbeat?.cancel();
    _socket?.destroy();
    for (final c in _waiting.values) {
      c.completeError(CastRefused(reason));
    }
    _waiting.clear();
    final launched = _launched;
    if (launched != null && !launched.isCompleted) {
      launched.future.ignore();
      launched.completeError(CastRefused(reason));
    }
    notifyClosed(reason);
  }

  // ---------- Commandes ----------

  @override
  Future<void> load(CastMedia media, {Duration position = Duration.zero, bool play = true}) async {
    _loading++;
    // Repartir de zéro : la position et la durée de l'ancien morceau ne valent plus.
    update(CastStatus(
      phase: CastPhase.buffering,
      position: position,
      duration: media.duration > Duration.zero ? media.duration : null,
      volume: status.volume,
    ));
    try {
      final reply = await _request(
        _transport!,
        _nsMedia,
        {
          'type': 'LOAD',
          'sessionId': _session,
          'autoplay': play,
          'currentTime': position.inMilliseconds / 1000,
          'media': {
            'contentId': '${media.url}',
            'contentType': media.mime,
            'streamType': 'BUFFERED',
            if (media.duration > Duration.zero) 'duration': media.duration.inMilliseconds / 1000,
            'metadata': {
              'metadataType': 3, // morceau de musique
              'title': media.title,
              'artist': media.artist,
              'albumName': ?media.album,
              if (media.cover != null)
                'images': [
                  {'url': '${media.cover}'}
                ],
            },
          },
        },
        timeout: const Duration(seconds: 30),
      );
      if (reply['type'] != 'MEDIA_STATUS') {
        throw CastRefused('« ${device.name} » n\'arrive pas à lire « ${media.title} ».');
      }
      final s = (reply['status'] as List?)?.firstOrNull as Map<String, dynamic>?;
      _media = s?['mediaSessionId'] as int? ?? _media;
    } finally {
      _loading--;
    }
  }

  @override
  Future<void> play() => _command('PLAY');

  @override
  Future<void> pause() => _command('PAUSE');

  @override
  Future<void> seek(Duration position) async {
    // Les positions reçues avant la réponse datent d'avant le saut.
    _seeking++;
    update(status.copyWith(position: position));
    try {
      await _command('SEEK', {'currentTime': position.inMilliseconds / 1000});
    } finally {
      _seeking--;
    }
  }

  Future<void> _command(String type, [Map<String, Object?> more = const {}]) async {
    if (_media == null) return;
    await _request(_transport!, _nsMedia, {'type': type, 'mediaSessionId': _media, ...more});
  }

  @override
  Future<void> setVolume(double volume) async {
    update(status.copyWith(volume: volume));
    _send(_receiver, _nsReceiver, {
      'type': 'SET_VOLUME',
      'requestId': ++_requestId,
      'volume': {'level': volume},
    });
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    if (_session != null) {
      try {
        await _request(_receiver, _nsReceiver, {'type': 'STOP', 'sessionId': _session},
            timeout: const Duration(seconds: 3));
      } catch (_) {}
    }
    _end('');
  }

  // ---------- Messages reçus ----------

  void _onData(Uint8List data) {
    _buffer.add(data);
    if (_buffer.length < 4) return;
    final all = _buffer.takeBytes();
    var pos = 0;
    while (all.length - pos >= 4) {
      final length = ByteData.sublistView(all, pos).getUint32(0);
      if (length > 1 << 20) return _lost(); // l'appareil envoie n'importe quoi
      if (all.length - pos - 4 < length) break;
      try {
        _onMessage(CastMessage.decode(Uint8List.sublistView(all, pos + 4, pos + 4 + length)));
      } catch (_) {
        // Message inattendu : on passe au suivant plutôt que de couper la musique.
      }
      pos += 4 + length;
    }
    if (pos < all.length) _buffer.add(all.sublist(pos));
  }

  void _onMessage(CastMessage m) {
    _lastSeen = DateTime.now();
    if (isClosed) return;
    final Map<String, dynamic> j;
    try {
      j = jsonDecode(m.payload) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m.namespace) {
      case _nsHeartbeat when j['type'] == 'PING':
        _send(m.source, _nsHeartbeat, {'type': 'PONG'});
      case _nsConnection when j['type'] == 'CLOSE' && (m.source == _transport || m.source == _receiver):
        _end('« ${device.name} » a été repris par une autre appli.');
      case _nsReceiver when j['type'] == 'RECEIVER_STATUS':
        _onReceiverStatus(j['status'] as Map<String, dynamic>? ?? const {});
      case _nsMedia when j['type'] == 'MEDIA_STATUS':
        final s = (j['status'] as List?)?.firstOrNull;
        if (s is Map<String, dynamic>) _onMediaStatus(s);
    }
    _waiting.remove(j['requestId'])?.complete(j);
  }

  void _onReceiverStatus(Map<String, dynamic> s) {
    final level = (s['volume'] as Map?)?['level'] as num?;
    if (level != null) update(status.copyWith(volume: level.toDouble()));
    final apps = (s['applications'] as List? ?? const []).cast<Map<String, dynamic>>();
    final launched = _launched!;
    if (!launched.isCompleted) {
      final app = apps.where((a) => a['appId'] == _app && a['transportId'] != null).firstOrNull;
      if (app == null) return;
      _transport = app['transportId'] as String;
      _session = app['sessionId'] as String?;
      launched.complete();
    } else if (!apps.any((a) => a['sessionId'] == _session)) {
      _end('« ${device.name} » a été arrêté ou repris par une autre appli.');
    }
  }

  void _onMediaStatus(Map<String, dynamic> s) {
    final id = s['mediaSessionId'] as int?;
    final state = s['playerState'] as String?;
    if (_loading > 0) {
      // Le nouveau morceau peut s'annoncer avant la réponse à la demande ;
      // l'ancien, lui, annonce son arrêt : à ignorer.
      if (state == 'IDLE' || id == _media) return;
      _media = id;
    } else if (id != _media) {
      return;
    }
    if (state == 'IDLE') {
      final reason = s['idleReason'];
      if (reason == null) return; // encore en chargement
      _media = null;
      update(status.copyWith(phase: CastPhase.idle));
      if (reason == 'FINISHED') notifyFinished();
      if (reason == 'ERROR') notifyFailed('« ${device.name} » n\'arrive pas à lire ce morceau.');
      return;
    }
    final time = s['currentTime'] as num?;
    final duration = (s['media'] as Map?)?['duration'] as num?;
    update(status.copyWith(
      phase: switch (state) {
        'PLAYING' => CastPhase.playing,
        'PAUSED' => CastPhase.paused,
        _ => CastPhase.buffering,
      },
      position: time == null || _seeking > 0 ? null : Duration(milliseconds: (time * 1000).round()),
      duration: duration == null || duration <= 0 ? null : Duration(milliseconds: (duration * 1000).round()),
    ));
  }

  // ---------- Envoi ----------

  Future<Map<String, dynamic>> _request(String to, String ns, Map<String, Object?> body,
      {Duration timeout = const Duration(seconds: 10)}) {
    if (isClosed) return Future.error(CastRefused('« ${device.name} » n\'est plus connecté.'));
    final id = ++_requestId;
    final c = _waiting[id] = Completer();
    _send(to, ns, {...body, 'requestId': id});
    return c.future.timeout(timeout, onTimeout: () {
      _waiting.remove(id);
      throw CastRefused('« ${device.name} » ne répond pas.');
    });
  }

  void _send(String to, String ns, Map<String, Object?> body) {
    if (isClosed) return;
    final message = CastMessage(_me, to, ns, jsonEncode(body)).encode();
    try {
      _socket?.add([...(ByteData(4)..setUint32(0, message.length)).buffer.asUint8List(), ...message]);
    } catch (_) {
      _lost();
    }
  }
}

/// Le message protobuf `CastMessage`, seul format échangé avec l'appareil.
class CastMessage {
  final String source;
  final String destination;
  final String namespace;
  final String payload;
  const CastMessage(this.source, this.destination, this.namespace, this.payload);

  Uint8List encode() {
    final b = BytesBuilder();
    void varint(int v) {
      while (v > 0x7F) {
        b.addByte(v & 0x7F | 0x80);
        v >>= 7;
      }
      b.addByte(v);
    }

    void text(int field, String s) {
      final bytes = utf8.encode(s);
      b.addByte(field << 3 | 2);
      varint(bytes.length);
      b.add(bytes);
    }

    b.add([0x08, 0]); // version CASTV2_1_0
    text(2, source);
    text(3, destination);
    text(4, namespace);
    b.add([0x28, 0]); // contenu texte
    text(6, payload);
    return b.toBytes();
  }

  static CastMessage decode(Uint8List p) {
    var pos = 0;
    int varint() {
      var v = 0;
      for (var shift = 0; ; shift += 7) {
        final byte = p[pos++];
        v |= (byte & 0x7F) << shift;
        if (byte < 0x80) return v;
      }
    }

    final text = <int, String>{};
    while (pos < p.length) {
      final tag = varint();
      if (tag & 7 == 2) {
        final length = varint();
        text[tag >> 3] = utf8.decode(p.sublist(pos, pos + length), allowMalformed: true);
        pos += length;
      } else {
        varint();
      }
    }
    return CastMessage(text[2] ?? '', text[3] ?? '', text[4] ?? '', text[6] ?? '');
  }
}
