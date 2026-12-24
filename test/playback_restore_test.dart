import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:platine/models/track.dart';
import 'package:platine/services/audio_handler.dart';
import 'package:platine/services/playback_store.dart';

/// Lecteur factice : garde le titre et la position, sans son.
class _FakeAudio extends JustAudioPlatform {
  static late _FakePlayer last;
  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async => last = _FakePlayer(request.id);
  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest request) async => DisposePlayerResponse();
}

class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(super.id);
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Map<String, Track> library;
  Track track(int i) => Track(id: 't$i', path: '/m/$i.mp3', title: 'Titre $i', artist: 'A');
  PlaybackStore store() => PlaybackStore(dir, (id) => library[id]);
  List<String> ids(PlatineAudioHandler a) => a.tracks.map((t) => t.id).toList();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.ryanheise.audio_session'), (_) async => null);
    JustAudioPlatform.instance = _FakeAudio();
    dir = Directory.systemTemp.createTempSync('platine_lecture');
    library = {for (var i = 0; i < 20; i++) 't$i': track(i)};
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Une appli neuve, comme après une mise à jour.
  Future<PlatineAudioHandler> launch() async {
    final a = PlatineAudioHandler();
    await a.restore(store());
    await pumpEventQueue();
    return a;
  }

  test('la file mélangée, « à suivre » et l\'avancée reviennent, en pause', () async {
    final a = await launch();
    await a.playTracks(library.values.toList(), startIndex: 4, label: 'Ma playlist', shuffle: true);
    await a.setRepeatMode(AudioServiceRepeatMode.all);
    await a.addToUpNext([library['t7']!]);
    await a.skipToNext();
    await a.addToUpNext([library['t9']!]);
    await a.seek(const Duration(seconds: 83));
    await pumpEventQueue();
    await a.pause();
    await a.saveNow();
    final before = ids(a);
    expect(a.currentTrack!.id, 't7');
    final index = a.player.currentIndex;

    final b = await launch();
    expect(ids(b), before);
    expect(b.player.currentIndex, index);
    expect(b.currentTrack!.id, 't7');
    expect(b.livePosition.inSeconds, 83);
    expect(b.mediaItem.value!.id, 't7');
    expect(b.upNextCount, 1);
    expect(b.contextLabel, 'Ma playlist');
    expect(b.shuffle, isTrue);
    expect(b.playbackState.value.shuffleMode, AudioServiceShuffleMode.all);
    expect(b.playbackState.value.repeatMode, AudioServiceRepeatMode.all);
    expect(b.playing, isFalse);
    expect(_FakeAudio.last.played, isFalse);

    // L'ordre normal de la liste est gardé pour quand on coupe l'aléatoire.
    await b.setShuffleMode(AudioServiceShuffleMode.none);
    expect(ids(b).sublist(index! + 1), ['t9', for (var i = 8; i < 20; i++) 't$i']);
  });

  test('sans saveNow, la lecture est enregistrée toute seule', () async {
    final a = await launch();
    await a.playTracks(library.values.toList(), startIndex: 2);
    await a.seek(const Duration(seconds: 30));
    await Future<void>.delayed(const Duration(milliseconds: 900));
    final b = await launch();
    expect(b.currentTrack!.id, 't2');
    expect(b.livePosition, greaterThanOrEqualTo(const Duration(seconds: 30)));
  });

  test('morceaux supprimés entre-temps', () async {
    final a = await launch();
    await a.playTracks(library.values.toList(), startIndex: 5);
    await a.seek(const Duration(seconds: 30));
    await a.pause();
    await a.saveNow();
    library.remove('t1');
    final b = await launch();
    expect(b.currentTrack!.id, 't5');
    expect(b.livePosition.inSeconds, 30);
    library.remove('t5');
    final c = await launch();
    expect(c.currentTrack!.id, 't6');
    expect(c.livePosition, Duration.zero);
  });

  test('morceau lu depuis un autre appareil', () async {
    final a = await launch();
    final remote = Track(id: 't3', path: 'http://192.168.1.5:47321/t3', title: 'Distant', artist: 'B');
    await a.playTracks([library['t3']!, remote], startIndex: 1);
    await a.saveNow();
    final b = await launch();
    expect(b.currentTrack!.title, 'Distant');
    expect(b.tracks.first.path, '/m/3.mp3');
  });

  test('rien d\'enregistré, fichier abîmé ou position décalée', () async {
    expect((await launch()).tracks, isEmpty);
    File('${dir.path}/lecture.json').writeAsStringSync('{"entries":[0');
    expect((await launch()).tracks, isEmpty);

    final s = store();
    await s.saveQueue(SavedPlayback(entries: [for (var i = 10; i < 20; i++) (track: track(i), upNext: false)]));
    await s.savePosition(15, track(15), const Duration(seconds: 9));
    final b = await launch();
    expect(b.currentTrack!.id, 't15');
    expect(b.livePosition.inSeconds, 9);
  });
}
