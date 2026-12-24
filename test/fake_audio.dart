import 'dart:async';

import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

/// Lecteur factice : garde le titre et la position, sans son.
class FakeAudio extends JustAudioPlatform {
  static late FakePlayer last;
  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async => last = FakePlayer(request.id);
  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest request) async => DisposePlayerResponse();
}

class FakePlayer extends AudioPlayerPlatform {
  FakePlayer(super.id);
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  int index = 0;
  Duration position = Duration.zero;
  bool played = false;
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
    played = true;
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest r) async => PauseResponse();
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
