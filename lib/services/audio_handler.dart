import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

import '../models/track.dart';
import 'crash_log.dart';

/// Une place dans la file de lecture.
class QueueEntry {
  final String uid;
  final Track track;

  /// Ajouté par « Ajouter à la file d'attente » et pas encore joué.
  bool upNext;
  QueueEntry(this.uid, this.track, {this.upNext = false});
}

/// Pont entre just_audio et audio_service.
/// Sur Android/iOS, audio_service expose la lecture au système : notification,
/// écran verrouillé, boutons du casque/écouteurs, lecture en veille.
/// Sur Windows, la même classe est utilisée directement (sans service système).
///
/// La file du lecteur est l'ordre réel de lecture :
/// [historique…, en cours, « à suivre »…, suite de la liste…].
/// - « À suivre » : chaque ajout se place après le dernier ajouté ;
///   choisir un titre à la main vide cette liste.
/// - Aléatoire : on tire un ordre où chaque titre passe une fois ; quand
///   tout est écouté, on retire un nouvel ordre (une boucle sans répétition).
///
/// Le lecteur ne reçoit qu'une fenêtre de la liste (quelques dizaines de
/// titres d'avance) : le reste attend dans [_pending] et arrive au fur et à
/// mesure. Ainsi une bibliothèque de n'importe quelle taille (2 000, 20 000
/// titres…) est jouée en entier sans charger des milliers de sources.
class PlatineAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  final AudioPlayer player = AudioPlayer();
  final List<QueueEntry> _entries = [];
  List<Track> _context = [];

  /// La suite de la liste, pas encore donnée au lecteur (dans l'ordre de lecture).
  List<Track> _pending = [];

  /// Titres d'avance donnés au lecteur à chaque fois.
  static const _window = 30;

  /// Quand il reste moins de titres d'avance que ça, on recharge.
  static const _lowWater = 8;

  /// Historique gardé dans le lecteur (pour « précédent »).
  static const _history = 100;
  String contextLabel = '';
  bool _shuffle = false;
  AudioServiceRepeatMode _repeat = AudioServiceRepeatMode.none;
  int _uid = 0;
  final _rng = Random();

  /// Les changements de file passent un par un.
  Future<void> _ops = Future.value();
  Future<T> _serial<T>(Future<T> Function() op) {
    final done = _ops.then((_) => op());
    _ops = done.then((_) {}, onError: (_) {});
    return done;
  }

  PlatineAudioHandler() {
    _init();
  }

  Future<void> _init() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    player.playbackEventStream.listen(_broadcastState, onError: (Object e, StackTrace st) {});
    player.playingStream.listen((_) => _broadcastState(player.playbackEvent));
    player.currentIndexStream.listen((i) {
      if (i == null || i >= _entries.length) return;
      // Les titres « à suivre » déjà joués redeviennent de l'historique.
      for (var k = 0; k <= i; k++) {
        _entries[k].upNext = false;
      }
      if (i < queue.value.length) mediaItem.add(queue.value[i]);
      _publish();
      _serial(() => _extendIfNeeded());
    });
    player.durationStream.listen((d) {
      final i = player.currentIndex;
      if (d == null || i == null || i >= queue.value.length) return;
      final item = queue.value[i].copyWith(duration: d);
      final q = [...queue.value]..[i] = item;
      queue.add(q);
      mediaItem.add(item);
    });
  }

  /// Toute la file, y compris la suite pas encore chargée dans le lecteur.
  List<Track> get tracks => [..._entries.map((e) => e.track), ..._pending];
  List<QueueEntry> get entries => List.unmodifiable(_entries);

  /// La suite de la liste après les titres chargés dans le lecteur.
  List<Track> get pending => List.unmodifiable(_pending);
  bool get shuffle => _shuffle;

  Track? get currentTrack {
    final i = player.currentIndex;
    if (i == null || i >= _entries.length) return null;
    return _entries[i].track;
  }

  /// Position interpolée en continu (utile pour faire tourner le disque à 60 i/s).
  Duration get livePosition => player.position;

  static MediaItem _toItem(Track t) => MediaItem(
        id: t.id,
        title: t.title,
        artist: t.artist,
        album: t.album,
        duration: t.durationMs > 0 ? t.duration : null,
        artUri: t.coverPath != null ? Uri.file(t.coverPath!) : null,
      );

  static AudioSource _source(QueueEntry e) => e.track.path.startsWith('http')
      // Morceau d'un autre appareil, lu en streaming sur le réseau local.
      ? AudioSource.uri(Uri.parse(e.track.path), tag: e.uid)
      : AudioSource.file(e.track.path, tag: e.uid);

  QueueEntry _entry(Track t, {bool upNext = false}) => QueueEntry('${_uid++}', t, upNext: upNext);

  void _publish() => queue.add(_entries.map((e) => _toItem(e.track)).toList());

  List<Track> _shuffled(List<Track> list, {Track? notFirst}) {
    final out = List.of(list)..shuffle(_rng);
    // Pas le même titre deux fois d'affilée en passant d'un tour à l'autre.
    if (notFirst != null && out.length > 1 && out.first.id == notFirst.id) {
      out.add(out.removeAt(0));
    }
    return out;
  }

  /// Lance une liste (un album, une playlist, tous les titres…).
  /// Choisir un titre à la main vide la liste « à suivre ».
  Future<void> playTracks(List<Track> tracks, {int startIndex = 0, String? label, bool? shuffle}) =>
      _serial(() async {
        if (tracks.isEmpty) return;
        if (shuffle != null) {
          _shuffle = shuffle;
          playbackState.add(playbackState.value.copyWith(
              shuffleMode: shuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none));
        }
        _context = List.of(tracks);
        contextLabel = label ?? '';
        final start = startIndex.clamp(0, tracks.length - 1);
        _entries.clear();
        List<Track> order;
        int first;
        if (_shuffle) {
          final rest = List.of(tracks)..removeAt(start);
          order = [tracks[start], ..._shuffled(rest)];
          first = 0;
        } else {
          // Un peu d'historique avant le titre choisi, pour « précédent ».
          final from = max(0, start - _history);
          order = tracks.sublist(from);
          first = start - from;
        }
        final end = min(order.length, first + 1 + _window);
        _entries.addAll(order.sublist(0, end).map(_entry));
        _pending = order.sublist(end);
        _publish();
        await player.setAudioSources(
          _entries.map(_source).toList(),
          initialIndex: first,
          initialPosition: Duration.zero,
        );
        mediaItem.add(queue.value[first]);
        unawaited(player.play()); // play() ne se termine qu'à la pause : ne pas l'attendre
      });

  /// Lecture aléatoire d'une liste entière, en partant d'un titre au hasard.
  Future<void> playShuffled(List<Track> tracks, {String? label}) =>
      playTracks(tracks, startIndex: tracks.isEmpty ? 0 : _rng.nextInt(tracks.length), label: label, shuffle: true);

  /// « Ajouter à la file d'attente » : après le dernier titre ajouté.
  Future<void> addToUpNext(List<Track> tracks) async {
    if (tracks.isEmpty) return;
    if (_entries.isEmpty || player.currentIndex == null) {
      await playTracks(tracks, label: 'File d\'attente');
      return;
    }
    await _serial(() async {
      final i = player.currentIndex!.clamp(0, _entries.length - 1);
      var at = i + 1;
      while (at < _entries.length && _entries[at].upNext) {
        at++;
      }
      final added = tracks.map((t) => _entry(t, upNext: true)).toList();
      _entries.insertAll(at, added);
      _publish();
      await player.insertAudioSources(at, added.map(_source).toList());
    });
  }

  /// Nombre de titres « à suivre » pas encore joués.
  int get upNextCount => _entries.where((e) => e.upNext).length;

  /// Retire une place de la file (pas le titre en cours).
  Future<void> removeAt(int index) => _serial(() async {
        if (index < 0 || index >= _entries.length || index == player.currentIndex) return;
        _entries.removeAt(index);
        _publish();
        await player.removeAudioSourceAt(index);
      });

  /// Retire un titre de la suite pas encore chargée.
  Future<void> removePendingAt(int index) => _serial(() async {
        if (index < 0 || index >= _pending.length) return;
        _pending.removeAt(index);
        _publish();
      });

  /// Choisir dans la file un titre de la suite pas encore chargée : comme
  /// [skipToQueueItem], les titres sautés passent (ils ne seront pas joués).
  Future<void> skipToPending(int index) => _serial(() async {
        if (index < 0 || index >= _pending.length) return;
        await _clearUpNext();
        final i = player.currentIndex ?? -1;
        // Les titres chargés d'avance sont sautés eux aussi.
        if (i + 1 < _entries.length) {
          _entries.removeRange(i + 1, _entries.length);
          await player.removeAudioSourceRange(i + 1, player.sequence.length);
        }
        _pending = _pending.sublist(index);
        final at = _entries.length;
        await _load(_window + 1);
        if (at < _entries.length) await player.seek(Duration.zero, index: at);
        unawaited(player.play());
      });

  /// Vide la liste « à suivre ».
  Future<void> clearUpNext({QueueEntry? keep}) => _serial(() => _clearUpNext(keep: keep));

  Future<void> _clearUpNext({QueueEntry? keep}) async {
    for (var k = _entries.length - 1; k >= 0; k--) {
      if (_entries[k].upNext && _entries[k] != keep) {
        _entries.removeAt(k);
        await player.removeAudioSourceAt(k);
      }
    }
    _publish();
  }

  /// Donne au lecteur les [n] titres suivants de [_pending].
  Future<void> _load(int n) async {
    final k = min(n, _pending.length);
    if (k == 0) return;
    final added = _pending.sublist(0, k).map(_entry).toList();
    _pending = _pending.sublist(k);
    _entries.addAll(added);
    _publish();
    await player.addAudioSources(added.map(_source).toList());
  }

  /// Garde quelques dizaines de titres d'avance dans le lecteur.
  /// Quand toute la liste est passée : en aléatoire on retire un nouvel ordre
  /// (boucle), en « tout répéter » on recommence la liste. On allège aussi
  /// l'historique.
  Future<void> _extendIfNeeded() async {
    final i = player.currentIndex;
    if (i == null || _context.isEmpty) return;
    final ahead = _entries.length - 1 - i;
    if (ahead < _lowWater) {
      if (_pending.isEmpty) {
        if (_shuffle) {
          _pending = _shuffled(_context, notFirst: _entries.isEmpty ? null : _entries.last.track);
        } else if (_repeat == AudioServiceRepeatMode.all || _repeat == AudioServiceRepeatMode.group) {
          _pending = List.of(_context);
        }
      }
      await _load(_window);
    }
    if (i > _history * 3) {
      _entries.removeRange(0, i - _history);
      _publish();
      await player.removeAudioSourceRange(0, i - _history);
    }
  }

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() async {
    await player.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> skipToNext() => player.seekToNext();

  @override
  Future<void> skipToPrevious() async {
    // Comme une vraie appli : retour au début si on est à plus de 3 s.
    if (player.position > const Duration(seconds: 3)) {
      await player.seek(Duration.zero);
    } else {
      await player.seekToPrevious();
    }
  }

  /// Choisir un titre dans la file : c'est un choix manuel, donc la liste
  /// « à suivre » se vide (sauf si c'est un de ses titres qu'on lance).
  @override
  Future<void> skipToQueueItem(int index) => _serial(() async {
        if (index < 0 || index >= _entries.length) return;
        final target = _entries[index];
        await _clearUpNext(keep: target);
        final j = _entries.indexOf(target);
        if (j >= 0) await player.seek(Duration.zero, index: j);
        unawaited(player.play());
      });

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) => _serial(() async {
        final on = shuffleMode != AudioServiceShuffleMode.none;
        _shuffle = on;
        playbackState.add(playbackState.value.copyWith(shuffleMode: shuffleMode));
        final i = player.currentIndex;
        if (i == null || i >= _entries.length) return;
        // On garde le titre en cours et la liste « à suivre », et on refait la suite.
        final current = _entries[i].track;
        final upNext = _entries.skip(i + 1).where((e) => e.upNext).toList();
        List<Track> tail;
        if (on) {
          final rest = List.of(_context);
          final pos = rest.indexWhere((t) => t.id == current.id);
          if (pos >= 0) rest.removeAt(pos);
          tail = _shuffled(rest);
        } else {
          final pos = _context.indexWhere((t) => t.id == current.id);
          tail = pos >= 0 ? _context.sublist(pos + 1) : const [];
        }
        if (i + 1 < _entries.length) {
          _entries.removeRange(i + 1, _entries.length);
          await player.removeAudioSourceRange(i + 1, player.sequence.length);
        }
        _entries.addAll(upNext);
        _pending = tail;
        _publish();
        if (upNext.isNotEmpty) await player.addAudioSources(upNext.map(_source).toList());
        await _load(_window);
        await _extendIfNeeded();
      });

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) => _serial(() async {
        _repeat = repeatMode;
        // « Tout répéter » est géré par la file elle-même (voir _extendIfNeeded).
        await player.setLoopMode(repeatMode == AudioServiceRepeatMode.one ? LoopMode.one : LoopMode.off);
        playbackState.add(playbackState.value.copyWith(repeatMode: repeatMode));
        await _extendIfNeeded();
      });

  void _broadcastState(PlaybackEvent event) {
    final playing = player.playing;
    playbackState.add(playbackState.value.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[player.processingState]!,
      playing: playing,
      updatePosition: player.position,
      bufferedPosition: player.bufferedPosition,
      speed: player.speed,
      queueIndex: event.currentIndex,
    ));
  }
}

/// Démarre le service audio adapté à la plateforme.
Future<PlatineAudioHandler> initAudio() async {
  // Windows : audio_service_win expose Platine aux contrôles média de Windows (SMTC) :
  // touches multimédia, panneau du volume, et le widget de barre des tâches (Platine Barre).
  if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows) {
    try {
      return await _initService();
    } catch (e, st) {
      // Service système indisponible : on joue quand même (sans notification)
      // plutôt que de rester bloqué sur un écran noir.
      unawaited(CrashLog.write(e, st));
      return PlatineAudioHandler();
    }
  }
  // Linux : pas de service système.
  return PlatineAudioHandler();
}

Future<PlatineAudioHandler> _initService() => AudioService.init(
      builder: PlatineAudioHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'fr.platine.audio',
        androidNotificationChannelName: 'Lecture Platine',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
