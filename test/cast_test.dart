import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:platine/models/track.dart';
import 'package:platine/services/audio_handler.dart';
import 'package:platine/services/cast/cast_device.dart';
import 'package:platine/services/cast/cast_discovery.dart';
import 'package:platine/services/cast/cast_service.dart';
import 'package:platine/services/cast/dlna.dart';
import 'package:platine/services/cast/google_cast.dart';

/// Lecteur local factice : garde la file et la position, sans son.
class _FakeAudio extends JustAudioPlatform {
  static late _FakePlayer last;
  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async => last = _FakePlayer(request.id);
  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest request) async => DisposePlayerResponse();
  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(DisposeAllPlayersRequest request) async =>
      DisposeAllPlayersResponse();
}

class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(super.id);
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  int index = 0;
  Duration position = Duration.zero;
  bool playing = false;
  void _emit() => _events.add(PlaybackEventMessage(
        processingState: ProcessingStateMessage.ready,
        updateTime: DateTime.now(),
        updatePosition: position,
        bufferedPosition: position,
        duration: const Duration(minutes: 3),
        icyMetadata: null,
        currentIndex: index,
        androidAudioSessionId: null,
      ));
  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  @override
  Future<LoadResponse> load(LoadRequest r) async {
    index = r.initialIndex ?? 0;
    position = r.initialPosition ?? Duration.zero;
    _emit();
    return LoadResponse(duration: const Duration(minutes: 3));
  }

  @override
  Future<PlayResponse> play(PlayRequest r) async {
    playing = true;
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest r) async {
    playing = false;
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest r) async {
    index = r.index ?? index;
    position = r.position ?? Duration.zero;
    _emit();
    return SeekResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest r) async => SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest r) async => SetSpeedResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest r) async => SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(SetShuffleModeRequest r) async => SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(SetShuffleOrderRequest r) async => SetShuffleOrderResponse();
  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(ConcatenatingInsertAllRequest r) async =>
      ConcatenatingInsertAllResponse();
  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(ConcatenatingRemoveRangeRequest r) async =>
      ConcatenatingRemoveRangeResponse();
}

/// Google Home factice : lance le lecteur, télécharge le fichier, refuse l'Apple Lossless.
class _FakeGoogle {
  late SecureServerSocket server;
  SecureSocket? client;
  final loaded = <Map<String, dynamic>>[];
  final commands = <String>[];
  final bodies = <List<int>>[];
  int media = 0;
  String state = 'IDLE';
  double time = 0;

  static Future<_FakeGoogle> start(Directory dir) async {
    final r = await Process.run('openssl', [
      'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', '-subj', '/CN=cast', //
      '-keyout', '${dir.path}/k.pem', '-out', '${dir.path}/c.pem',
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final f = _FakeGoogle();
    f.server = await SecureServerSocket.bind(InternetAddress.loopbackIPv4, 0,
        SecurityContext()..useCertificateChain('${dir.path}/c.pem')..usePrivateKey('${dir.path}/k.pem'));
    f.server.listen(f._accept);
    return f;
  }

  CastDevice get device =>
      CastDevice(id: 'g', name: 'Salon', protocol: CastProtocol.google, host: '127.0.0.1', port: server.port);

  void _accept(SecureSocket s) {
    client = s;
    var buffer = <int>[];
    s.listen((data) {
      buffer.addAll(data);
      while (buffer.length >= 4) {
        final n = ByteData.sublistView(Uint8List.fromList(buffer.sublist(0, 4))).getUint32(0);
        if (buffer.length < 4 + n) return;
        final m = CastMessage.decode(Uint8List.fromList(buffer.sublist(4, 4 + n)));
        buffer = buffer.sublist(4 + n);
        _on(m, jsonDecode(m.payload) as Map<String, dynamic>);
      }
    }, onError: (_) {});
  }

  void send(String from, String ns, Map<String, Object?> j) {
    final b = CastMessage(from, '*', 'urn:x-cast:com.google.cast.$ns', jsonEncode(j)).encode();
    // Envoyé en deux morceaux : le client doit recoller les messages.
    client!.add([...(ByteData(4)..setUint32(0, b.length)).buffer.asUint8List(), ...b.sublist(0, 10)]);
    client!.add(b.sublist(10));
  }

  void status([int id = 0, String? idleReason]) => send('app-1', 'media', {
        'type': 'MEDIA_STATUS',
        'requestId': id,
        'status': [
          {'mediaSessionId': media, 'playerState': state, 'currentTime': time, 'idleReason': ?idleReason}
        ],
      });

  void finish() {
    state = 'IDLE';
    status(0, 'FINISHED');
  }

  Future<void> _on(CastMessage m, Map<String, dynamic> j) async {
    final id = j['requestId'] as int? ?? 0;
    final type = j['type'] as String;
    if (type != 'PING' && type != 'GET_STATUS') commands.add(type);
    switch (type) {
      case 'LAUNCH' || 'SET_VOLUME':
        send('receiver-0', 'receiver', {
          'type': 'RECEIVER_STATUS',
          'requestId': id,
          'status': {
            'volume': {'level': (j['volume'] as Map?)?['level'] ?? 0.4},
            'applications': [
              {'appId': 'CC1AD845', 'sessionId': 's1', 'transportId': 'app-1'}
            ],
          },
        });
      case 'LOAD':
        loaded.add(j);
        final req = await HttpClient().getUrl(Uri.parse(j['media']['contentId'] as String));
        final res = await req.close();
        final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
        bodies.add(body);
        if (latin1.decode(body).contains('alac')) {
          return send('app-1', 'media', {'type': 'LOAD_FAILED', 'requestId': id});
        }
        media++;
        time = (j['currentTime'] as num).toDouble();
        state = j['autoplay'] == true ? 'PLAYING' : 'PAUSED';
        status(id);
      case 'PLAY' || 'PAUSE' || 'SEEK':
        if (type == 'PLAY') state = 'PLAYING';
        if (type == 'PAUSE') state = 'PAUSED';
        if (type == 'SEEK') time = (j['currentTime'] as num).toDouble();
        status(id);
      case 'STOP':
        send('receiver-0', 'receiver', {
          'type': 'RECEIVER_STATUS',
          'requestId': id,
          'status': {'applications': <Object>[]},
        });
    }
  }
}

/// Enceinte DLNA factice, qui ne lit que le MP3.
class _FakeDlna {
  late HttpServer server;
  String state = 'NO_MEDIA_PRESENT';
  String uri = '';
  String didl = '';
  int volume = 30;
  String time = '0:00:00';
  final actions = <String>[];

  static Future<_FakeDlna> start() async {
    final f = _FakeDlna()..server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    f.server.listen(f._on);
    return f;
  }

  static const _description = '''<?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0"><device>
<deviceType>urn:schemas-upnp-org:device:ZonePlayer:1</deviceType><friendlyName>Cuisine &amp; co</friendlyName>
<modelName>One</modelName><UDN>uuid:42</UDN><deviceList><device><friendlyName>x</friendlyName><serviceList>
<service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/av</controlURL></service>
<service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><controlURL>/rc</controlURL></service>
<service><serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType><controlURL>/cm</controlURL></service>
</serviceList></device></deviceList></device></root>''';

  Future<void> _on(HttpRequest r) async {
    if (r.method == 'GET') {
      r.response.write(_description);
      return r.response.close();
    }
    final action = r.headers.value('soapaction')!.split('#').last.replaceAll('"', '');
    final body = await utf8.decoder.bind(r).join();
    String arg(String n) => RegExp('<$n>(.*?)</$n>', dotAll: true).firstMatch(body)?[1] ?? '';
    if (!action.startsWith('Get')) actions.add(action);
    switch (action) {
      case 'SetAVTransportURI':
        uri = arg('CurrentURI');
        didl = arg('CurrentURIMetaData');
        state = 'STOPPED';
      case 'Play':
        state = 'PLAYING';
      case 'Pause':
        state = 'PAUSED_PLAYBACK';
      case 'Stop':
        state = 'STOPPED';
      case 'Seek':
        time = arg('Target');
      case 'SetVolume':
        volume = int.parse(arg('DesiredVolume'));
    }
    r.response.write('<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:${action}Response xmlns:u="x">'
        '<CurrentTransportState>$state</CurrentTransportState><RelTime>$time</RelTime>'
        '<TrackDuration>0:03:00</TrackDuration><CurrentVolume>$volume</CurrentVolume>'
        '<Sink>http-get:*:audio/mpeg:DLNA.ORG_PN=MP3,http-get:*:audio/x-flac:*</Sink></u:${action}Response></s:Body></s:Envelope>');
    return r.response.close();
  }
}

Future<void> _until(bool Function() ok, String what) async {
  for (var i = 0; i < 400; i++) {
    if (ok()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Jamais arrivé : $what');
}

bool _has(String command, List<String> args) {
  try {
    return Process.runSync(command, args).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Les tests Flutter bloquent les vraies connexions par défaut.
  HttpOverrides.global = null;
  JustAudioPlatform.instance = _FakeAudio();
  final openssl = _has('openssl', ['version']);

  late Directory dir;
  late PlatineAudioHandler audio;
  late CastService service;
  late List<Track> tracks;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('platine_cast_test');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    messenger.setMockMethodCallHandler(const MethodChannel('com.ryanheise.audio_session'), (_) async => null);
    audio = PlatineAudioHandler();
    service = CastService(audio);
    tracks = [
      for (final n in ['un', 'deux', 'trois'])
        Track(id: n, path: (File('${dir.path}/$n.mp3')..writeAsStringSync('son de $n')).path, title: n, artist: 'A', durationMs: 180000),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  tearDown(() async {
    await service.disconnect();
    dir.deleteSync(recursive: true);
  });

  test('mDNS : appareil reconstitué, noms compressés compris', () {
    final b = BytesBuilder()..add([0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 3]);
    void label(String s) => b..addByte(utf8.encode(s).length)..add(utf8.encode(s));
    void record(int type, List<int> data) => b..add([0, type, 0, 1, 0, 0, 0, 60, data.length >> 8, data.length & 255])..add(data);
    const service = 12; // position de « _googlecast._tcp.local » dans le paquet
    label('_googlecast');
    label('_tcp');
    label('local');
    b.addByte(0);
    record(12, [3, ...utf8.encode('abc'), 0xC0, service]);
    final instance = b.length - 6;
    b.add([0xC0, instance]);
    record(16, [
      for (final t in ['id=77', 'fn=Salon d\'été', 'md=Google Home', 'ca=36']) ...[utf8.encode(t).length, ...utf8.encode(t)]
    ]);
    b.add([0xC0, instance]);
    record(33, [0, 0, 0, 0, 0x1F, 0x49, 4, ...utf8.encode('host'), 0xC0, service + 17]);
    final host = b.length - 7;
    b.add([0xC0, host]);
    record(1, [192, 168, 1, 20]);

    final d = (MdnsCache()..add(b.toBytes(), '10.0.0.1')).devices().single;
    expect((d.id, d.name, d.model, d.host, d.port), ('google:77', 'Salon d\'été', 'Google Home', '192.168.1.20', 8009));
    expect((d.isGroup, d.hasScreen), (true, false));
  });

  test('Google Cast : reprise au même endroit, commandes, titre suivant, retour', () async {
    final google = await _FakeGoogle.start(dir);
    await audio.playTracks(tracks);
    await audio.seek(const Duration(seconds: 42));
    await service.connect(google.device);
    await _until(() => google.state == 'PLAYING' && audio.playbackState.value.playing && !audio.cast!.buffering, 'lecture sur l\'enceinte');
    expect(_FakeAudio.last.playing, isFalse, reason: 'le téléphone se tait');
    expect(google.loaded.single['currentTime'], closeTo(42, 1));
    expect(utf8.decode(google.bodies.single), 'son de un');
    expect(audio.livePosition.inSeconds, inInclusiveRange(42, 44));
    expect(audio.volume, 0.4);

    await audio.pause();
    expect((google.state, audio.playing), ('PAUSED', false));
    await audio.seek(const Duration(seconds: 100));
    expect(google.time, 100);
    await audio.play();
    await audio.setVolume(0.7);
    await _until(() => audio.volume == 0.7, 'volume');

    google.finish();
    await _until(() => google.loaded.length == 2 && google.state == 'PLAYING', 'titre suivant');
    expect(utf8.decode(google.bodies.last), 'son de deux');
    await _until(() => audio.currentTrack?.id == 'deux' && !audio.cast!.buffering, 'titre affiché');

    // Deux appuis rapides ne doivent pas en perdre un.
    unawaited(audio.skipToPrevious());
    await audio.skipToNext();
    await _until(() => utf8.decode(google.bodies.last) == 'son de deux' && google.media >= 3, 'précédent puis suivant');
    await _until(() => !audio.cast!.buffering, 'chargé');

    await audio.setRepeatMode(AudioServiceRepeatMode.one);
    final before = google.loaded.length;
    google.finish();
    await _until(() => google.loaded.length == before + 1, 'répéter ce titre');
    expect(utf8.decode(google.bodies.last), 'son de deux');
    await audio.setRepeatMode(AudioServiceRepeatMode.none);
    await _until(() => audio.playing && !audio.cast!.buffering, 'rejoué');

    await audio.seek(const Duration(seconds: 90));
    await service.disconnect();
    expect(google.commands.last, 'STOP');
    expect(audio.cast, isNull);
    await _until(() => _FakeAudio.last.playing, 'reprise ici');
    expect(audio.currentTrack?.id, 'deux');
    expect(_FakeAudio.last.position.inSeconds, inInclusiveRange(90, 92));
  }, skip: !openssl);

  test('Google Cast : fin de la file, puis relecture', () async {
    final google = await _FakeGoogle.start(dir);
    await service.connect(google.device);
    await audio.playTracks([tracks.last]);
    await _until(() => google.state == 'PLAYING' && !audio.cast!.buffering, 'lecture');
    google.finish();
    await _until(() => !audio.playbackState.value.playing, 'arrêt');
    await audio.play();
    await _until(() => google.loaded.length == 2 && audio.playing, 'relecture');
  }, skip: !openssl);

  test('Google Cast : connexion perdue, le téléphone reste en pause', () async {
    final google = await _FakeGoogle.start(dir);
    await audio.playTracks(tracks);
    await service.connect(google.device);
    await _until(() => google.state == 'PLAYING' && !audio.cast!.buffering, 'lecture');
    google.client!.destroy();
    await _until(() => audio.cast == null, 'retour');
    await _until(() => service.notice.value != null, 'message');
    expect(service.notice.value, contains('Salon'));
    expect(_FakeAudio.last.playing, isFalse);
  }, skip: !openssl);

  test('Google Cast : format refusé, converti en MP3', () async {
    final source = '${dir.path}/lossless.m4a';
    Process.runSync('ffmpeg', ['-f', 'lavfi', '-i', 'sine=d=2', '-c:a', 'alac', source]);
    final google = await _FakeGoogle.start(dir);
    await service.connect(google.device);
    await audio.playTracks([Track(id: 'x', path: source, title: 'x', artist: 'A', durationMs: 2000)]);
    await _until(() => google.state == 'PLAYING', 'lecture après conversion');
    expect([for (final l in google.loaded) l['media']['contentType']], ['audio/mp4', 'audio/mpeg']);
  }, skip: !openssl || !_has('ffmpeg', ['-version']));

  test('DLNA : description, lecture, déplacement, fin de morceau', () async {
    final dlna = await _FakeDlna.start();
    final device = (await DlnaLink.describe(Uri.parse('http://127.0.0.1:${dlna.server.port}/d.xml')))!;
    expect((device.name, device.model), ('Cuisine & co', 'One'));
    await audio.playTracks(tracks);
    await service.connect(device);
    await _until(() => dlna.state == 'PLAYING' && !audio.cast!.buffering, 'lecture');
    expect(dlna.didl, contains('http-get:*:audio/mpeg'));
    expect(audio.volume, 0.3);
    final res = await (await (HttpClient().getUrl(Uri.parse(dlna.uri)).then((r) => r..headers.set('range', 'bytes=4-')))).close();
    expect((res.statusCode, await utf8.decoder.bind(res).join()), (206, 'de un'));

    await audio.seek(const Duration(minutes: 2, seconds: 58));
    expect(dlna.time, '0:02:58');
    await audio.setVolume(0.5);
    expect(dlna.volume, 50);
    // L'enceinte s'arrête d'elle-même à la fin : on enchaîne.
    dlna.state = 'STOPPED';
    final first = dlna.uri;
    await _until(() => dlna.uri != first && dlna.state == 'PLAYING', 'titre suivant');
    dlna.time = '0:00:10';
    await _until(() => audio.livePosition.inSeconds == 10, 'position');

    // Arrêtée en plein morceau depuis sa télécommande : en pause, pas de saut.
    dlna.state = 'STOPPED';
    await _until(() => !audio.playing, 'pause');
    expect(audio.currentTrack?.id, 'deux');
    await audio.play();
    await _until(() => dlna.state == 'PLAYING' && dlna.time.startsWith('0:00:1'), 'reprise');
  });
}
