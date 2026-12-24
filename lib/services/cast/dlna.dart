import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import 'cast_device.dart';

/// Enceintes et téléviseurs DLNA / UPnP (Sonos, Samsung, LG, Yamaha…).
///
/// Des commandes SOAP en HTTP. L'appareil ne prévient de rien : on lui demande
/// son état chaque seconde.
class DlnaLink extends CastLink {
  DlnaLink(super.device, {this.pollEvery = const Duration(seconds: 1)});

  final Duration pollEvery;
  static const _avTransport = 'urn:schemas-upnp-org:service:AVTransport:1';
  static const _rendering = 'urn:schemas-upnp-org:service:RenderingControl:1';
  static const _connection = 'urn:schemas-upnp-org:service:ConnectionManager:1';

  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 5);

  /// Types de fichiers que l'appareil dit savoir lire (vide = il ne le dit pas).
  Set<String> _accepts = {};
  Timer? _poll;
  bool _polling = false;
  int _misses = 0;
  int _polls = 0;

  CastMedia? _media;

  /// Chaque commande périme les réponses d'état demandées avant elle.
  int _commands = 0;
  int _switching = 0; // changement de morceau en cours : l'état lu mélange l'ancien et le nouveau
  bool _started = false; // l'appareil a vraiment commencé à jouer
  bool _needsUri = false; // il a oublié le morceau : le lui redonner avant de jouer
  Duration? _resumeAt; // départ en cours de morceau, à vérifier
  DateTime _loadedAt = DateTime.now();
  DateTime _ignoreUntil = DateTime.fromMillisecondsSinceEpoch(0);

  // ---------- Découverte ----------

  /// Lit la description d'un appareil ; null s'il ne sait pas jouer de musique.
  static Future<CastDevice?> describe(Uri location) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final res = await (await client.getUrl(location)).close().timeout(const Duration(seconds: 6));
      final doc = XmlDocument.parse(await res.transform(const Utf8Decoder(allowMalformed: true)).join());
      final base = Uri.tryParse(_text(doc, 'URLBase') ?? '');
      Uri? control(String type) {
        for (final s in doc.descendantElements.where((e) => e.name.local == 'service')) {
          if (!(_text(s, 'serviceType') ?? '').contains(':service:$type:')) continue;
          final url = _text(s, 'controlURL');
          if (url != null) return (base != null && base.hasScheme ? base : location).resolve(url);
        }
        return null;
      }

      final transport = control('AVTransport');
      if (transport == null) return null;
      return CastDevice(
        id: 'dlna:${_text(doc, 'UDN') ?? location}',
        name: _text(doc, 'friendlyName') ?? location.host,
        model: _text(doc, 'modelName') ?? '',
        protocol: CastProtocol.dlna,
        host: location.host,
        port: location.port,
        avTransport: transport,
        renderingControl: control('RenderingControl'),
        connectionManager: control('ConnectionManager'),
      );
    } finally {
      client.close(force: true);
    }
  }

  static String? _text(XmlNode node, String name) {
    final t = node.descendantElements.where((e) => e.name.local == name).firstOrNull?.innerText.trim();
    return t == null || t.isEmpty ? null : t;
  }

  // ---------- Connexion ----------

  @override
  Future<void> connect() async {
    await _soap(_avTransport, 'GetTransportInfo'); // l'appareil est-il là ?
    if (device.connectionManager != null) {
      try {
        final info = await _soap(_connection, 'GetProtocolInfo');
        _accepts = {
          for (final p in (_text(info, 'Sink') ?? '').split(','))
            if (p.split(':').length > 2) p.split(':')[2].split(';').first.trim().toLowerCase(),
        }..remove('');
      } catch (_) {}
    }
    await _readVolume();
    _poll = Timer.periodic(pollEvery, (_) => _refresh());
  }

  @override
  String? acceptedMime(List<String> mimes) {
    if (_accepts.isEmpty || _accepts.contains('*') || _accepts.contains('audio/*')) return mimes.first;
    return mimes.where(_accepts.contains).firstOrNull;
  }

  // ---------- Commandes ----------

  @override
  Future<void> load(CastMedia media, {Duration position = Duration.zero, bool play = true}) async {
    _media = media;
    _commands++;
    _started = false;
    _resumeAt = null;
    _needsUri = false;
    update(CastStatus(
      phase: CastPhase.buffering,
      position: position,
      duration: media.duration > Duration.zero ? media.duration : null,
      volume: status.volume,
    ));
    _switching++;
    try {
      try {
        await _soap(_avTransport, 'Stop');
      } catch (_) {} // refusé si rien ne joue : sans importance
      if (_media != media) return;
      await _soap(_avTransport, 'SetAVTransportURI', {
        'CurrentURI': '${media.url}',
        'CurrentURIMetaData': didl(media),
      });
      if (_media != media) return;
    } finally {
      _switching--;
    }
    if (play) {
      await _playFrom(position);
    } else {
      _commands++;
      update(status.copyWith(phase: CastPhase.paused, position: position));
    }
  }

  Future<void> _playFrom(Duration position) async {
    _commands++;
    _loadedAt = DateTime.now();
    await _soap(_avTransport, 'Play', {'Speed': '1'});
    if (position > const Duration(seconds: 1)) {
      // Beaucoup d'appareils refusent de se déplacer tant que la lecture n'a pas démarré.
      final media = _media;
      for (var i = 0; i < 10 && _media == media; i++) {
        final state = _text(await _soap(_avTransport, 'GetTransportInfo'), 'CurrentTransportState');
        if (state == 'PLAYING') break;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      if (_media == media) {
        await seek(position);
        _resumeAt = position;
      }
    }
  }

  @override
  Future<void> play() async {
    final media = _media;
    if (media == null) return;
    final from = status.livePosition;
    if (_needsUri) return load(media, position: from);
    // En pause avant même d'avoir joué : la position demandée reste à atteindre.
    if (!_started) {
      update(status.copyWith(phase: CastPhase.buffering));
      return _playFrom(from);
    }
    _commands++;
    await _soap(_avTransport, 'Play', {'Speed': '1'});
    update(status.copyWith(phase: CastPhase.playing));
  }

  @override
  Future<void> pause() async {
    if (_media == null) return;
    _commands++;
    update(status.copyWith(phase: CastPhase.paused));
    await _soap(_avTransport, 'Pause');
  }

  @override
  Future<void> seek(Duration position) async {
    _commands++;
    _resumeAt = null;
    update(status.copyWith(position: position));
    if (!_started && status.phase == CastPhase.paused) return; // appliqué au démarrage
    _ignoreUntil = DateTime.now().add(const Duration(seconds: 2));
    await _soap(_avTransport, 'Seek', {'Unit': 'REL_TIME', 'Target': formatTime(position)});
  }

  @override
  Future<void> setVolume(double volume) async {
    if (device.renderingControl == null) return;
    update(status.copyWith(volume: volume));
    await _soap(_rendering, 'SetVolume', {'Channel': 'Master', 'DesiredVolume': '${(volume * 100).round()}'});
  }

  Future<void> _readVolume() async {
    if (device.renderingControl == null) return;
    try {
      final r = await _soap(_rendering, 'GetVolume', {'Channel': 'Master'});
      final v = int.tryParse(_text(r, 'CurrentVolume') ?? '');
      if (v != null) update(status.copyWith(volume: (v / 100).clamp(0.0, 1.0)));
    } catch (_) {}
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _media = null;
    _commands++;
    _poll?.cancel();
    try {
      await _soap(_avTransport, 'Stop').timeout(const Duration(seconds: 3));
    } catch (_) {}
    _end('');
  }

  void _end(String reason) {
    _poll?.cancel();
    _http.close(force: true);
    notifyClosed(reason);
  }

  // ---------- État ----------

  Future<void> _refresh() async {
    if (_polling || isClosed) return;
    _polling = true;
    final asked = _commands;
    try {
      final state = _text(await _soap(_avTransport, 'GetTransportInfo'), 'CurrentTransportState');
      _misses = 0;
      if (++_polls % 5 == 0) await _readVolume();
      if (_media == null) return;
      final info = await _soap(_avTransport, 'GetPositionInfo');
      // Une commande est partie entre-temps : cette réponse ne vaut plus rien.
      if (asked != _commands || _switching > 0 || _media == null) return;
      _onState(state, parseTime(_text(info, 'RelTime')), parseTime(_text(info, 'TrackDuration')));
    } catch (_) {
      if (++_misses >= 6) _end('Connexion perdue avec « ${device.name} ».');
    } finally {
      _polling = false;
    }
  }

  void _onState(String? state, Duration? position, Duration? duration) {
    switch (state) {
      case 'PLAYING' || 'PAUSED_PLAYBACK':
        _started = true;
        final settled = DateTime.now().isAfter(_ignoreUntil);
        final resumeAt = _resumeAt;
        if (settled && resumeAt != null && position != null) {
          _resumeAt = null;
          // Déplacement oublié par l'appareil, qui venait à peine de démarrer : on le redemande.
          if (position < resumeAt - const Duration(seconds: 2)) {
            seek(resumeAt).ignore();
            return;
          }
        }
        update(status.copyWith(
          phase: state == 'PLAYING' ? CastPhase.playing : CastPhase.paused,
          position: settled ? position : null,
          duration: duration == Duration.zero ? null : duration,
        ));
      case 'TRANSITIONING':
        update(status.copyWith(phase: CastPhase.buffering));
      case 'STOPPED' || 'NO_MEDIA_PRESENT':
        if (_started) {
          final total = status.duration;
          final left = total == null ? Duration.zero : total - status.livePosition;
          _started = false;
          if (left < const Duration(seconds: 5)) {
            _media = null;
            update(status.copyWith(phase: CastPhase.idle));
            notifyFinished();
          } else {
            // Arrêté depuis l'appareil ou sa télécommande.
            _needsUri = true;
            update(status.copyWith(phase: CastPhase.paused));
          }
        } else if (status.phase == CastPhase.buffering &&
            DateTime.now().difference(_loadedAt) > const Duration(seconds: 12)) {
          _media = null;
          update(status.copyWith(phase: CastPhase.idle));
          notifyFailed('« ${device.name} » n\'arrive pas à lire ce morceau.');
        }
    }
  }

  // ---------- SOAP ----------

  Future<XmlDocument> _soap(String service, String action, [Map<String, String> args = const {}]) async {
    final uri = switch (service) {
      _avTransport => device.avTransport!,
      _rendering => device.renderingControl!,
      _ => device.connectionManager!,
    };
    final b = XmlBuilder()..processing('xml', 'version="1.0" encoding="utf-8"');
    b.element('s:Envelope', attributes: {
      'xmlns:s': 'http://schemas.xmlsoap.org/soap/envelope/',
      's:encodingStyle': 'http://schemas.xmlsoap.org/soap/encoding/',
    }, nest: () {
      b.element('s:Body', nest: () {
        b.element('u:$action', attributes: {'xmlns:u': service}, nest: () {
          if (service != _connection) b.element('InstanceID', nest: '0');
          args.forEach((k, v) => b.element(k, nest: v));
        });
      });
    });
    final body = utf8.encode(b.buildDocument().toXmlString());
    final req = await _http.postUrl(uri);
    // Beaucoup d'appareils ferment la connexion après chaque réponse sans prévenir :
    // la réutiliser ferait échouer la commande suivante.
    req.persistentConnection = false;
    // Nom exact attendu par les appareils pointilleux sur la casse.
    req.headers.set('SOAPAction', '"$service#$action"', preserveHeaderCase: true);
    req.headers.set(HttpHeaders.contentTypeHeader, 'text/xml; charset="utf-8"');
    req.contentLength = body.length;
    req.add(body);
    final res = await req.close().timeout(const Duration(seconds: 8));
    final text = await res.transform(const Utf8Decoder(allowMalformed: true)).join();
    if (res.statusCode != 200) {
      throw CastRefused('« ${device.name} » a refusé la commande ($action, erreur ${res.statusCode}).');
    }
    return XmlDocument.parse(text);
  }

  /// Fiche du morceau au format attendu par les appareils DLNA.
  static String didl(CastMedia m) {
    final b = XmlBuilder();
    b.element('DIDL-Lite', attributes: {
      'xmlns': 'urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/',
      'xmlns:dc': 'http://purl.org/dc/elements/1.1/',
      'xmlns:upnp': 'urn:schemas-upnp-org:metadata-1-0/upnp/',
    }, nest: () {
      b.element('item', attributes: {'id': '0', 'parentID': '-1', 'restricted': '1'}, nest: () {
        b.element('dc:title', nest: m.title);
        b.element('dc:creator', nest: m.artist);
        b.element('upnp:artist', nest: m.artist);
        if (m.album != null) b.element('upnp:album', nest: m.album);
        if (m.cover != null) b.element('upnp:albumArtURI', nest: '${m.cover}');
        b.element('upnp:class', nest: 'object.item.audioItem.musicTrack');
        b.element('res', attributes: {
          'protocolInfo': 'http-get:*:${m.mime}:DLNA.ORG_OP=01;DLNA.ORG_CI=0',
          if (m.duration > Duration.zero) 'duration': formatTime(m.duration),
          if (m.size != null) 'size': '${m.size}',
        }, nest: '${m.url}');
      });
    });
    return b.buildDocument().toXmlString();
  }

  static String formatTime(Duration d) {
    String two(int n) => '$n'.padLeft(2, '0');
    return '${d.inHours}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  }

  /// « 0:03:25.120 » ; null si l'appareil ne sait pas (« NOT_IMPLEMENTED »).
  static Duration? parseTime(String? s) {
    final m = RegExp(r'^(\d+):(\d+):(\d+)(?:\.(\d{1,3}))?').firstMatch(s ?? '');
    if (m == null) return null;
    return Duration(
      hours: int.parse(m[1]!),
      minutes: int.parse(m[2]!),
      seconds: int.parse(m[3]!),
      milliseconds: int.parse((m[4] ?? '0').padRight(3, '0')),
    );
  }
}
