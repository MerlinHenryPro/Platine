import 'dart:io';
import 'dart:math';

/// Petit serveur HTTP où l'appareil vient chercher la musique.
///
/// Il ne tourne que pendant une diffusion et ne donne que les fichiers publiés
/// avec [publish], à des adresses impossibles à deviner (contrairement au serveur
/// de synchro, on ne donne pas le code de jumelage à l'enceinte).
class CastMediaServer {
  HttpServer? _server;
  final _files = <String, (File, String)>{};
  final _keys = <String, String>{};
  final _rng = Random.secure();

  /// Adresses gardées : morceau en cours et précédents (audio + pochette).
  static const _kept = 40;

  Future<void> start() async {
    if (_server != null) return;
    final server = _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    server.listen((r) => _handle(r).catchError((Object _) {}), onError: (_) {});
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _files.clear();
    _keys.clear();
  }

  /// Rend [file] accessible et renvoie son adresse, vue depuis [host] (cet appareil).
  Uri publish(File file, String mime, String host) {
    final key = _keys.putIfAbsent('$mime ${file.path}',
        () => List.generate(20, (_) => _rng.nextInt(16).toRadixString(16)).join());
    _files.remove(key);
    _files[key] = (file, mime);
    while (_files.length > _kept) {
      final old = _files.keys.first;
      _files.remove(old);
      _keys.removeWhere((_, k) => k == old);
    }
    // L'extension aide les appareils qui ignorent le type annoncé.
    final dot = file.path.lastIndexOf('.');
    final ext = dot < 0 ? '' : file.path.substring(dot).toLowerCase();
    return Uri(scheme: 'http', host: host, port: _server!.port, pathSegments: ['$key$ext']);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final entry = _files[req.uri.pathSegments.firstOrNull?.split('.').first];
    if (entry == null || (req.method != 'GET' && req.method != 'HEAD') || !await entry.$1.exists()) {
      res.statusCode = HttpStatus.notFound;
      return res.close();
    }
    final (file, mime) = entry;
    final length = await file.length();
    res.headers
      ..set(HttpHeaders.contentTypeHeader, mime)
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set('Access-Control-Allow-Origin', '*')
      // Demandés par certains téléviseurs DLNA avant d'accepter le fichier.
      ..set('transferMode.dlna.org', 'Streaming')
      ..set('contentFeatures.dlna.org', 'DLNA.ORG_OP=01;DLNA.ORG_CI=0');

    var start = 0;
    var end = length - 1;
    final range = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(req.headers.value(HttpHeaders.rangeHeader) ?? '');
    if (range != null && (range[1]!.isNotEmpty || range[2]!.isNotEmpty)) {
      if (range[1]!.isEmpty) {
        start = max(0, length - int.parse(range[2]!));
      } else {
        start = int.parse(range[1]!);
        if (range[2]!.isNotEmpty) end = min(int.parse(range[2]!), end);
      }
      if (start > end) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        return res.close();
      }
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$length');
    }
    res.contentLength = end - start + 1;
    if (req.method == 'GET' && length > 0) await res.addStream(file.openRead(start, end + 1));
    return res.close();
  }
}
