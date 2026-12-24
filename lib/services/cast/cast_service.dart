import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../audio_handler.dart';
import 'cast_device.dart';
import 'cast_discovery.dart';
import 'cast_media_server.dart';
import 'cast_output.dart';
import 'dlna.dart';
import 'google_cast.dart';

/// Diffusion vers les enceintes et téléviseurs du réseau local : liste des
/// appareils, connexion, retour au son de cet appareil.
class CastService extends ChangeNotifier {
  CastService(this.audio);
  final PlatineAudioHandler audio;

  final _devices = <String, CastDevice>{};
  StreamSubscription<CastDevice>? _search;
  final _server = CastMediaServer();

  /// Appareil en cours de connexion.
  CastDevice? connecting;
  CastOutput? _output;
  int _turn = 0;

  /// Message à montrer (erreur, connexion perdue).
  final ValueNotifier<String?> notice = ValueNotifier(null);

  bool get searching => _search != null;
  CastDevice? get current => _output?.device;
  CastOutput? get output => _output;
  List<CastDevice> get devices => _devices.values.toList()
    ..sort((a, b) {
      // Google Cast d'abord : le plus fiable quand un appareil propose les deux.
      final p = a.protocol.index.compareTo(b.protocol.index);
      return p != 0 ? p : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

  static const _native = MethodChannel('platine/keepalive');
  Future<void> _hold(String what, bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _native.invokeMethod<void>(what, on);
    } catch (_) {}
  }

  // ---------- Recherche ----------

  void search() {
    if (searching) return;
    final found = <String>{};
    _hold('holdDiscovery', true);
    _search = CastDiscovery.search().listen((d) {
      found.add(d.id);
      final old = _devices[d.id];
      _devices[d.id] = d;
      if (old == null || old.name != d.name || old.host != d.host) notifyListeners();
    }, onDone: () {
      _search = null;
      _hold('holdDiscovery', false);
      // Ceux qui n'ont pas répondu sont éteints ou partis.
      _devices.removeWhere((id, _) => !found.contains(id) && id != current?.id);
      notifyListeners();
    });
    notifyListeners();
  }

  void stopSearch() {
    if (!searching) return;
    _search?.cancel();
    _search = null;
    _hold('holdDiscovery', false);
  }

  // ---------- Connexion ----------

  Future<void> connect(CastDevice device) async {
    if (device.id == current?.id || device.id == connecting?.id) return;
    final turn = ++_turn;
    connecting = device;
    notifyListeners();
    final link = switch (device.protocol) {
      CastProtocol.google => GoogleCastLink(device),
      CastProtocol.dlna => DlnaLink(device),
    };
    try {
      final host = await _addressFor(device);
      await link.connect();
      final temp = await Directory('${(await getTemporaryDirectory()).path}/platine_cast').create(recursive: true);
      await _server.start();
      if (turn != _turn) return unawaited(link.close());
      // Passer d'une enceinte à l'autre : la musique continue au même endroit.
      final playing = audio.playing;
      if (_output != null) await _release();
      final output = CastOutput(link, _server, host, temp);
      _output = output;
      output.errors.listen((m) => notice.value = m);
      unawaited(link.closed.then((reason) => _onClosed(output, reason)));
      unawaited(_hold('holdCast', true));
      await audio.startCast(output, play: playing);
    } catch (e) {
      unawaited(link.close());
      if (turn == _turn) {
        notice.value = e is CastRefused ? e.reason : 'Impossible de joindre « ${device.name} ».';
      }
    } finally {
      if (turn == _turn) connecting = null;
      notifyListeners();
    }
  }

  /// Revient au son de cet appareil.
  Future<void> disconnect() async {
    _turn++;
    connecting = null;
    if (_output == null) return notifyListeners();
    await _release(resume: true);
    await _cleanUp();
    notifyListeners();
  }

  Future<void> _release({bool resume = false}) async {
    final output = _output!;
    _output = null;
    await audio.stopCast(resume: resume);
    await output.dispose();
    await output.link.close();
  }

  Future<void> _onClosed(CastOutput output, String reason) async {
    if (!identical(output, _output)) return;
    _output = null;
    // Pas de reprise ici : la musique partirait d'un coup sur le téléphone.
    await audio.stopCast();
    await output.dispose();
    await _cleanUp();
    if (reason.isNotEmpty) notice.value = reason;
    notifyListeners();
  }

  Future<void> _cleanUp() async {
    if (_output != null || connecting != null) return;
    unawaited(_hold('holdCast', false));
    await _server.stop();
    try {
      await Directory('${(await getTemporaryDirectory()).path}/platine_cast').delete(recursive: true);
    } catch (_) {}
  }

  /// Adresse de cet appareil sur le réseau de l'enceinte. Avec un VPN, celle choisie
  /// par le système peut être injoignable : on préfère celle du même réseau.
  static Future<String> _addressFor(CastDevice d) async {
    final prefix = '${d.host.split('.').take(3).join('.')}.';
    for (final i in await NetworkInterface.list(includeLoopback: true, type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (a.address.startsWith(prefix)) return a.address;
      }
    }
    final s = await Socket.connect(d.host, d.port, timeout: const Duration(seconds: 6));
    final address = s.address.address;
    s.destroy();
    return address;
  }
}
