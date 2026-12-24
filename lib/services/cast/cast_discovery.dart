import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cast_device.dart';
import 'dlna.dart';

/// Cherche les appareils du réseau local : Google Cast (mDNS) et DLNA (SSDP).
class CastDiscovery {
  static final _mdnsGroup = InternetAddress('224.0.0.251');
  static const _mdnsPort = 5353;
  static final _ssdpGroup = InternetAddress('239.255.255.250');
  static const _ssdpPort = 1900;
  static const _googleService = '_googlecast._tcp.local';

  /// Émet chaque appareil trouvé (il peut être émis plusieurs fois).
  static Stream<CastDevice> search({Duration duration = const Duration(seconds: 8)}) {
    final sockets = <RawDatagramSocket>[];
    final timers = <Timer>[];
    final mdns = MdnsCache();
    final ssdpSeen = <String>{};
    late final StreamController<CastDevice> out;

    void stop() {
      for (final t in timers) {
        t.cancel();
      }
      for (final s in sockets) {
        s.close();
      }
      sockets.clear();
      if (!out.isClosed) out.close();
    }

    void onPacket(Datagram d) {
      final text = d.data.length > 5 ? latin1.decode(d.data.sublist(0, 5)) : '';
      if (text.startsWith('HTTP/')) {
        final location = RegExp(r'^location:\s*(\S+)', multiLine: true, caseSensitive: false)
            .firstMatch(latin1.decode(d.data))
            ?.group(1);
        // Un appareil répond plusieurs fois : sa description n'est lue qu'une fois.
        if (location == null || !ssdpSeen.add(location)) return;
        DlnaLink.describe(Uri.parse(location)).then((device) {
          if (device != null && !out.isClosed) out.add(device);
        }, onError: (_) {
          ssdpSeen.remove(location); // nouvelle chance à la prochaine réponse
        });
      } else {
        mdns.add(d.data, d.address.address);
        for (final device in mdns.devices()) {
          if (!out.isClosed) out.add(device);
        }
      }
    }

    void listen(RawDatagramSocket s) {
      if (out.isClosed) return s.close();
      sockets.add(s);
      s.listen((e) {
        if (e != RawSocketEvent.read) return;
        for (var d = s.receive(); d != null; d = s.receive()) {
          try {
            onPacket(d);
          } catch (_) {
            // Paquet illisible d'un autre programme : on l'ignore.
          }
        }
      }, onError: (_) {});
    }

    Future<void> start() async {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      final targets = <(RawDatagramSocket, InternetAddress, int, List<int>)>[];
      final question = mdnsQuery(_googleService);
      final search = utf8.encode('M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 2\r\n'
          'ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n');

      // Une prise par carte réseau : avec un VPN ou une carte virtuelle, le système
      // n'enverrait la question que sur l'une d'elles, pas forcément le Wi-Fi.
      // Les appareils répondent directement à cette prise (pas besoin du port 5353).
      for (final i in interfaces) {
        for (final a in i.addresses) {
          try {
            final s = await RawDatagramSocket.bind(a, 0);
            s.multicastHops = 4;
            s.setRawOption(RawSocketOption(
                RawSocketOption.levelIPv4, RawSocketOption.IPv4MulticastInterface, a.rawAddress));
            listen(s);
            targets.add((s, _mdnsGroup, _mdnsPort, question));
            targets.add((s, _ssdpGroup, _ssdpPort, search));
          } catch (_) {}
        }
      }
      // Certains appareils ne répondent qu'à tout le monde, sur le port 5353.
      try {
        final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _mdnsPort,
            reuseAddress: true, reusePort: !Platform.isWindows);
        for (final i in interfaces) {
          try {
            s.joinMulticast(_mdnsGroup, i);
          } catch (_) {}
        }
        listen(s);
        targets.add((s, _mdnsGroup, _mdnsPort, question));
      } catch (_) {
        // Port déjà pris par un autre programme : les réponses directes suffisent en général.
      }

      void ask() {
        for (final (s, group, port, data) in targets) {
          try {
            s.send(data, group, port);
          } catch (_) {}
        }
      }

      if (out.isClosed) return;
      ask();
      // Le Wi-Fi perd facilement ces messages : on repose la question.
      for (final ms in const [700, 2000, 4500]) {
        timers.add(Timer(Duration(milliseconds: ms), ask));
      }
      timers.add(Timer(duration, stop));
    }

    out = StreamController<CastDevice>(
      onListen: () => start().catchError((Object _) => stop()),
      onCancel: stop,
    );
    return out.stream;
  }
}

/// Question mDNS « qui propose [service] ? ».
Uint8List mdnsQuery(String service) {
  final b = BytesBuilder()..add([0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
  for (final label in service.split('.')) {
    final l = utf8.encode(label);
    b
      ..addByte(l.length)
      ..add(l);
  }
  b.add([0, 0, 12, 0, 1]); // fin du nom, type PTR, classe IN
  return b.toBytes();
}

/// Rassemble les réponses mDNS : un appareil est décrit par plusieurs
/// enregistrements (SRV, TXT, A), parfois répartis dans plusieurs paquets.
class MdnsCache {
  final _srv = <String, (String, int)>{}; // appareil -> (machine, port)
  final _txt = <String, Map<String, String>>{};
  final _a = <String, String>{}; // machine -> adresse IP
  final _from = <String, String>{}; // appareil -> adresse d'où vient la réponse

  void add(Uint8List p, String from) {
    final data = ByteData.sublistView(p);
    if (p.length < 12 || data.getUint16(2) & 0x8000 == 0) return; // question, pas réponse
    var pos = 12;

    String name() {
      final labels = <String>[];
      var at = pos;
      var jumped = false;
      for (var hops = 0; hops < 64; hops++) {
        final len = p[at];
        if (len & 0xC0 == 0xC0) {
          if (!jumped) pos = at + 2;
          jumped = true;
          at = data.getUint16(at) & 0x3FFF;
        } else if (len == 0) {
          if (!jumped) pos = at + 1;
          return labels.join('.');
        } else {
          labels.add(utf8.decode(p.sublist(at + 1, at + 1 + len), allowMalformed: true));
          at += len + 1;
        }
      }
      throw const FormatException('nom mDNS en boucle');
    }

    for (var i = data.getUint16(4); i > 0; i--) {
      name();
      pos += 4;
    }
    for (var i = data.getUint16(6) + data.getUint16(8) + data.getUint16(10); i > 0; i--) {
      final owner = name();
      final type = data.getUint16(pos);
      final length = data.getUint16(pos + 8);
      pos += 10;
      final end = pos + length;
      switch (type) {
        case 1 when length == 4:
          _a[owner] = p.sublist(pos, end).join('.');
        case 16:
          final values = <String, String>{};
          while (pos < end) {
            final entry = utf8.decode(p.sublist(pos + 1, pos + 1 + p[pos]), allowMalformed: true);
            final eq = entry.indexOf('=');
            if (eq > 0) values[entry.substring(0, eq)] = entry.substring(eq + 1);
            pos += p[pos] + 1;
          }
          _txt[owner] = values;
        case 33:
          final port = data.getUint16(pos + 4);
          pos += 6;
          _srv[owner] = (name(), port);
          _from[owner] = from;
      }
      pos = end;
    }
  }

  Iterable<CastDevice> devices() sync* {
    for (final MapEntry(key: service, value: (machine, port)) in _srv.entries) {
      final txt = _txt[service];
      if (!service.endsWith(CastDiscovery._googleService) || txt == null) continue;
      final capabilities = int.tryParse(txt['ca'] ?? '') ?? 0;
      yield CastDevice(
        id: 'google:${txt['id'] ?? service}',
        name: txt['fn'] ?? service.split('.').first,
        model: txt['md'] ?? '',
        protocol: CastProtocol.google,
        host: _a[machine] ?? _from[service]!,
        port: port,
        hasScreen: capabilities & 1 != 0,
        isGroup: capabilities & 32 != 0,
      );
    }
  }
}
