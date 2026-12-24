import 'dart:async';
import 'dart:io';

import '../../models/track.dart';
import '../convert_service.dart';
import '../mp3_service.dart';
import 'cast_device.dart';
import 'cast_media_server.dart';

/// La sortie son « enceinte du réseau » du lecteur : donne les morceaux à
/// l'appareil, dans un format qu'il sait lire, et applique lecture/pause/position.
class CastOutput {
  CastOutput(this.link, this.server, this.host, this.tempDir) {
    _subs = [
      link.changes.listen((_) => _changed()),
      link.finished.listen((_) {
        if (!_loading) _finished.add(null);
      }),
      link.failed.listen((reason) => _onFailed(reason)),
    ];
  }

  final CastLink link;
  final CastMediaServer server;

  /// Adresse de cet appareil, telle que l'enceinte peut la joindre.
  final String host;
  final Directory tempDir;
  late final List<StreamSubscription<Object?>> _subs;

  CastDevice get device => link.device;

  final _changes = StreamController<void>.broadcast(sync: true);
  Stream<void> get changes => _changes.stream;
  final _finished = StreamController<void>.broadcast();
  Stream<void> get finished => _finished.stream;
  final _errors = StreamController<String>.broadcast();

  /// Le morceau ne peut pas être joué sur cet appareil, même converti.
  Stream<String> get errors => _errors.stream;

  Track? _track;
  int _turn = 0; // chaque nouveau morceau annule le chargement du précédent
  bool _loading = false;
  bool _wantPlay = false;
  Duration _wantPosition = Duration.zero;
  bool _converted = false;
  ConvertCancel? _conversion;

  /// Vrai pendant qu'un morceau est converti dans un format lisible par l'appareil.
  bool get converting => _conversion != null;

  bool get playing => _loading
      ? _wantPlay
      : link.status.phase == CastPhase.playing || link.status.phase == CastPhase.buffering;
  bool get buffering => _loading || link.status.phase == CastPhase.buffering;
  bool get idle => !_loading && link.status.phase == CastPhase.idle;
  Duration get position => _loading ? _wantPosition : link.status.livePosition;
  Duration? get duration => _loading ? null : link.status.duration;
  double? get volume => link.status.volume;

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Types annoncés pour chaque extension, du plus courant au plus rare.
  static const _mimes = {
    'mp3': ['audio/mpeg', 'audio/mp3', 'audio/x-mp3', 'audio/x-mpeg'],
    'm4a': ['audio/mp4', 'audio/x-m4a', 'audio/m4a', 'audio/aac'],
    'mp4': ['audio/mp4', 'audio/x-m4a', 'audio/m4a', 'audio/aac'],
    'aac': ['audio/aac', 'audio/x-aac', 'audio/vnd.dlna.adts'],
    'flac': ['audio/flac', 'audio/x-flac'],
    'ogg': ['audio/ogg', 'audio/x-ogg', 'application/ogg'],
    'oga': ['audio/ogg', 'audio/x-ogg', 'application/ogg'],
    'opus': ['audio/ogg', 'audio/opus'],
    'wav': ['audio/wav', 'audio/x-wav', 'audio/wave'],
    'webm': ['audio/webm'],
  };

  /// Joue [track] sur l'appareil. Ne lève rien : les échecs passent par [errors].
  Future<void> load(Track track, {Duration position = Duration.zero, bool play = true}) =>
      _load(track, position: position, play: play, convert: false);

  Future<void> _load(Track track, {required Duration position, required bool play, required bool convert}) async {
    final turn = ++_turn;
    _conversion?.cancel();
    _conversion = null;
    _track = track;
    _loading = true;
    _wantPlay = play;
    _wantPosition = position;
    _converted = convert;
    _changed();
    try {
      var file = await _localFile(track);
      var mime = _accepted(file);
      if (turn != _turn) return;
      if (convert || mime == null) {
        _converted = true;
        file = await _toMp3(file, track, turn);
        mime = _accepted(file) ?? 'audio/mpeg';
        if (turn != _turn) return;
      }
      final cover = track.coverPath == null ? null : File(track.coverPath!);
      final at = _wantPosition;
      final started = _wantPlay;
      final media = CastMedia(
        url: server.publish(file, mime, host),
        mime: mime,
        title: track.title,
        artist: track.artist,
        album: track.isLoose ? null : track.album,
        cover: cover != null && await cover.exists()
            ? server.publish(cover, cover.path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg', host)
            : null,
        duration: track.duration,
        size: await file.length(),
      );
      if (turn != _turn) return;
      await link.load(media, position: at, play: started);
      if (turn != _turn) return;
      _loading = false;
      // Gestes faits pendant le chargement.
      if (_wantPosition != at) await link.seek(_wantPosition);
      if (_wantPlay != started) await (_wantPlay ? link.play() : link.pause());
      _changed();
    } catch (e) {
      if (turn != _turn || link.isClosed) return;
      if (e is CastRefused && !_converted) {
        // Ex. : Apple Lossless dans un .m4a, que l'extension ne trahit pas.
        return _load(track, position: _wantPosition, play: _wantPlay, convert: true);
      }
      _loading = false;
      link.update(link.status.copyWith(phase: CastPhase.idle)); // rien ne joue
      _errors.add(e is CastRefused ? '$e' : 'Impossible de diffuser « ${track.title} ».');
    }
  }

  void _onFailed(String reason) {
    final track = _track;
    if (_loading || track == null) return;
    if (!_converted) {
      _load(track, position: link.status.position, play: true, convert: true);
    } else {
      _errors.add(reason);
    }
  }

  String? _accepted(File f) {
    final mimes = _mimes[_ext(f.path)];
    return mimes == null ? null : link.acceptedMime(mimes);
  }

  static String _ext(String path) => path.split('.').last.toLowerCase();

  /// Le fichier du morceau ; celui d'un autre appareil Platine est d'abord copié ici.
  Future<File> _localFile(Track t) async {
    if (!t.path.startsWith('http')) return File(t.path);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final res = await (await client.getUrl(Uri.parse(t.path))).close();
      if (res.statusCode != 200) throw HttpException('Erreur ${res.statusCode}');
      final mime = res.headers.contentType?.mimeType;
      final ext = mime == 'video/mp4'
          ? 'mp4'
          : _mimes.entries.where((e) => e.value.contains(mime)).firstOrNull?.key ?? 'bin';
      final file = File('${tempDir.path}/${_safe(t.id)}.$ext');
      if (await file.exists() && await file.length() == res.contentLength) return file;
      final part = File('${file.path}.${_turn}part');
      await res.pipe(part.openWrite());
      return await part.rename(file.path);
    } finally {
      client.close(force: true);
    }
  }

  Future<File> _toMp3(File source, Track t, int turn) async {
    final target = File('${tempDir.path}/${_safe(t.id)}.cast.mp3');
    if (await target.exists()) return target;
    final cancel = _conversion = ConvertCancel();
    _changed();
    try {
      await ConvertService.convertFile(source.path, target.path, const OutputFormat('mp3', 320),
          duration: t.durationMs > 0 ? t.duration : null, cancel: cancel);
    } finally {
      if (identical(_conversion, cancel)) _conversion = null;
      _changed();
    }
    return target;
  }

  static String _safe(String id) => id.replaceAll(RegExp(r'[^\w-]'), '_');

  // ---------- Commandes ----------

  Future<void> play() async {
    if (idle && _track != null) return load(_track!);
    _wantPlay = true;
    if (!_loading) await _try(link.play);
    _changed();
  }

  Future<void> pause() async {
    _wantPlay = false;
    if (!_loading) await _try(link.pause);
    _changed();
  }

  Future<void> seek(Duration position) async {
    _wantPosition = position;
    if (!_loading) await _try(() => link.seek(position));
    _changed();
  }

  Future<void> setVolume(double volume) => _try(() => link.setVolume(volume.clamp(0.0, 1.0)));

  /// Une commande refusée ne doit pas faire planter l'appli : l'état affiché
  /// se recale au prochain message de l'appareil.
  Future<void> _try(Future<void> Function() command) async {
    try {
      await command();
    } catch (_) {}
  }

  Future<void> dispose() async {
    _turn++;
    _conversion?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    await _changes.close();
    await _finished.close();
    await _errors.close();
  }
}
