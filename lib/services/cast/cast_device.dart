import 'dart:async';

/// Comment on parle à l'appareil.
enum CastProtocol {
  /// Google Home / Nest, Chromecast, Android TV, enceintes « Cast intégré ».
  google,

  /// Enceintes et téléviseurs réseau (Sonos, Samsung, LG, Yamaha, Freebox…).
  dlna,
}

/// Un appareil du réseau local capable de jouer de la musique.
class CastDevice {
  final String id;
  final String name;
  final String model;
  final CastProtocol protocol;
  final String host;
  final int port;

  /// Google Cast : groupe d'enceintes créé dans Google Home.
  final bool isGroup;

  /// Google Cast : l'appareil a un écran (téléviseur, Nest Hub).
  final bool hasScreen;

  /// DLNA : adresses des commandes, lues dans la description de l'appareil.
  final Uri? avTransport;
  final Uri? renderingControl;
  final Uri? connectionManager;

  const CastDevice({
    required this.id,
    required this.name,
    this.model = '',
    required this.protocol,
    required this.host,
    required this.port,
    this.isGroup = false,
    this.hasScreen = false,
    this.avTransport,
    this.renderingControl,
    this.connectionManager,
  });
}

/// Le morceau tel qu'on le donne à l'appareil : il le télécharge à [url].
class CastMedia {
  final Uri url;
  final String mime;
  final String title;
  final String artist;
  final String? album;
  final Uri? cover;
  final Duration duration;
  final int? size;
  const CastMedia({
    required this.url,
    required this.mime,
    required this.title,
    required this.artist,
    this.album,
    this.cover,
    this.duration = Duration.zero,
    this.size,
  });
}

enum CastPhase { idle, buffering, playing, paused }

/// Ce que l'appareil est en train de faire.
class CastStatus {
  final CastPhase phase;
  final Duration position;
  final DateTime at; // moment où [position] a été mesurée
  final Duration? duration;
  final double? volume; // 0..1, null si l'appareil ne le dit pas

  CastStatus({
    this.phase = CastPhase.idle,
    this.position = Duration.zero,
    DateTime? at,
    this.duration,
    this.volume,
  }) : at = at ?? DateTime.now();

  /// Position actuelle, estimée entre deux messages de l'appareil.
  Duration get livePosition {
    if (phase != CastPhase.playing) return position;
    final p = position + DateTime.now().difference(at);
    final d = duration;
    return d != null && d > Duration.zero && p > d ? d : p;
  }

  CastStatus copyWith({CastPhase? phase, Duration? position, Duration? duration, double? volume}) => CastStatus(
        phase: phase ?? this.phase,
        // Figer la position actuelle : la phase peut changer (lecture vers pause).
        position: position ?? livePosition,
        duration: duration ?? this.duration,
        volume: volume ?? this.volume,
      );
}

/// L'appareil a refusé le morceau (format non géré, fichier injoignable…).
class CastRefused implements Exception {
  final String reason;
  const CastRefused(this.reason);
  @override
  String toString() => reason;
}

/// Connexion à un appareil, quel que soit son protocole.
abstract class CastLink {
  CastLink(this.device);
  final CastDevice device;

  CastStatus _status = CastStatus();
  CastStatus get status => _status;
  final _changes = StreamController<CastStatus>.broadcast(sync: true);
  Stream<CastStatus> get changes => _changes.stream;

  final _finished = StreamController<void>.broadcast();

  /// Le morceau est arrivé au bout.
  Stream<void> get finished => _finished.stream;

  final _failed = StreamController<String>.broadcast();

  /// L'appareil a abandonné le morceau après l'avoir accepté.
  Stream<String> get failed => _failed.stream;

  final _closed = Completer<String>();

  /// Terminé quand la connexion est perdue ou reprise par quelqu'un d'autre (avec la raison).
  Future<String> get closed => _closed.future;
  bool get isClosed => _closed.isCompleted;

  void update(CastStatus s) {
    if (isClosed) return;
    _status = s;
    _changes.add(s);
  }

  void notifyFinished() => isClosed ? null : _finished.add(null);
  void notifyFailed(String reason) => isClosed ? null : _failed.add(reason);

  void notifyClosed(String reason) {
    if (isClosed) return;
    _closed.complete(reason);
    _changes.close();
    _finished.close();
    _failed.close();
  }

  Future<void> connect();

  /// Vrai si l'appareil lit ce type de fichier ; renvoie le type exact à lui annoncer.
  String? acceptedMime(List<String> mimes);

  /// Lance [media]. Lève [CastRefused] si l'appareil n'en veut pas.
  Future<void> load(CastMedia media, {Duration position = Duration.zero, bool play = true});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);

  /// Arrête la musique sur l'appareil et ferme la connexion.
  Future<void> close();
}
