import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

import '../models/track.dart';

/// Pont entre just_audio et audio_service.
/// Sur Android/iOS, audio_service expose la lecture au système : notification,
/// écran verrouillé, boutons du casque/écouteurs, lecture en veille.
/// Sur Windows, la même classe est utilisée directement (sans service système).
class PlatineAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  final AudioPlayer player = AudioPlayer();
  List<Track> _tracks = [];

  PlatineAudioHandler() {
    _init();
  }

  Future<void> _init() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    player.playbackEventStream.listen(_broadcastState, onError: (Object e, StackTrace st) {});
    player.playingStream.listen((_) => _broadcastState(player.playbackEvent));
    player.currentIndexStream.listen((i) {
      if (i != null && i < (queue.value.length)) {
        mediaItem.add(queue.value[i]);
      }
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

  List<Track> get tracks => _tracks;
  Track? get currentTrack {
    final i = player.currentIndex;
    if (i == null || i >= _tracks.length) return null;
    return _tracks[i];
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

  /// Charge une file de lecture (un album, une playlist ou les cassettes).
  Future<void> playTracks(List<Track> tracks, {int startIndex = 0}) async {
    _tracks = List.of(tracks);
    final items = _tracks.map(_toItem).toList();
    queue.add(items);
    await player.setAudioSources(
      _tracks
          .map((t) => t.path.startsWith('http')
              // Morceau d'un autre appareil, lu en streaming sur le réseau local.
              ? AudioSource.uri(Uri.parse(t.path), tag: t.id)
              : AudioSource.file(t.path, tag: t.id))
          .toList(),
      initialIndex: startIndex,
      initialPosition: Duration.zero,
    );
    mediaItem.add(items[startIndex]);
    unawaited(player.play()); // play() ne se termine qu'à la pause : ne pas l'attendre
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

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    await player.seek(Duration.zero, index: index);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final on = shuffleMode != AudioServiceShuffleMode.none;
    if (on) await player.shuffle();
    await player.setShuffleModeEnabled(on);
    playbackState.add(playbackState.value.copyWith(shuffleMode: shuffleMode));
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    await player.setLoopMode(switch (repeatMode) {
      AudioServiceRepeatMode.one => LoopMode.one,
      AudioServiceRepeatMode.all || AudioServiceRepeatMode.group => LoopMode.all,
      AudioServiceRepeatMode.none => LoopMode.off,
    });
    playbackState.add(playbackState.value.copyWith(repeatMode: repeatMode));
  }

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
  if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
    return AudioService.init(
      builder: PlatineAudioHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'fr.platine.audio',
        androidNotificationChannelName: 'Lecture Platine',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
  }
  // Windows / Linux : pas de service système dans audio_service.
  // Les contrôles Windows (SMTC, barre des tâches) arrivent en phase 2.
  return PlatineAudioHandler();
}
