import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platine/services/mp3_service.dart';
import 'package:platine/services/storage_service.dart';

bool _hasLame() {
  try {
    DynamicLibrary.open('libmp3lame.so');
    return true;
  } catch (_) {
    return false;
  }
}

bool _hasFfmpeg() {
  try {
    return Process.runSync('ffmpeg', ['-version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

double _seconds(File f) => (readMetadata(f).duration ?? Duration.zero).inMilliseconds / 1000;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('platine_mp3');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => '${dir.path}/support');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('débit choisi selon la source', () {
    expect(Mp3Service.bitrateFor(null), 192);
    expect(Mp3Service.bitrateFor(129), 192);
    expect(Mp3Service.bitrateFor(256), 320);
  });

  test('choix de format enregistré', () {
    expect('${OutputFormat.parse('mp3:320')}', 'mp3:320');
    expect('${OutputFormat.parse('flac')}', 'flac');
    expect('${OutputFormat.parse('mp3:999')}', 'mp3');
    expect('${OutputFormat.parse(null)}', 'mp3');
    expect('${OutputFormat.parse('exe')}', 'mp3');
  });

  test('fichier nommé d\'après le titre, sans écraser', () async {
    File('${dir.path}/dQw4w9WgXcQ.mp3').writeAsStringSync('a');
    File('${dir.path}/AC_DC - Où _.mp3').writeAsStringSync('b');
    final p = await StorageService.renameToTitle('${dir.path}/dQw4w9WgXcQ.mp3', artist: 'AC/DC', title: 'Où ?');
    expect(p, '${dir.path}/AC_DC - Où _ (2).mp3');
    expect(File(p).readAsStringSync(), 'a');
  });

  // Chemin Android : blocs PCM (de tailles inégales) -> LAME.
  // libmp3lame.so vient du plugin flutter_lame : LD_LIBRARY_PATH=<dossier> flutter test
  for (final channels in [1, 2]) {
    test('encode du PCM $channels canal(aux)', () async {
      const rate = 44100;
      const total = rate * 5;
      var done = 0;
      final out = File('${dir.path}/x.mp3');
      final frames = await Mp3Service.encodePcm(() async {
        final n = min(total - done, 40000 + done % 777);
        final b = ByteData(n * 2 * channels);
        for (var i = 0; i < n; i++) {
          final v = (8000 * sin(2 * pi * 440 * (done + i) / rate)).round();
          for (var c = 0; c < channels; c++) {
            b.setInt16((i * channels + c) * 2, v, Endian.little);
          }
        }
        done += n;
        return b.buffer.asUint8List();
      }, out, rate: rate, channels: channels, bitrate: 192);
      expect(frames, total);
      expect(_seconds(out), closeTo(5, 0.2));
      // Platine doit pouvoir écrire titre et artiste dans ce fichier sans tag.
      updateMetadata(out, (m) {
        m.setTitle('Été');
        m.setArtist('Moi');
      });
      expect(readMetadata(out).title, 'Été');
      final keep = Platform.environment['MP3_OUT'];
      if (keep != null) out.copySync('$keep/lame$channels.mp3');
    }, skip: _hasLame() ? false : 'libmp3lame.so absente');
  }

  group('ffmpeg (PC)', () {
    test('convertit un m4a et supprime l\'original', () async {
      final src = File('${dir.path}/abc.def.m4a');
      Process.runSync('ffmpeg', ['-f', 'lavfi', '-i', 'sine=440:duration=8', '-c:a', 'aac', '-b:a', '128k', src.path]);
      final progress = <double>[];
      final path = await Mp3Service().convert(src.path, onProgress: progress.add);
      expect(path, '${dir.path}/abc.def.mp3');
      expect(_seconds(File(path)), closeTo(8, 0.2));
      expect(src.existsSync(), isFalse);
      expect(progress.last, closeTo(1, 0.05));
      updateMetadata(File(path), (m) => m.setTitle('Été'));
      expect(readMetadata(File(path)).title, 'Été');
    });

    for (final (format, codec) in const [
      (OutputFormat('mp3', 320), 'mp3'),
      (OutputFormat('opus', 128), 'opus'),
      (OutputFormat('flac'), 'flac'),
      (OutputFormat('wav'), 'pcm_s16le'),
    ]) {
      test('convertit en $format', () async {
        final src = File('${dir.path}/abc.m4a');
        Process.runSync('ffmpeg', ['-f', 'lavfi', '-i', 'sine=440:duration=8', '-c:a', 'aac', src.path]);
        final path = await Mp3Service().convert(src.path, format: format);
        expect(path, '${dir.path}/abc.${format.ext}');
        final info = '${Process.runSync('ffmpeg', ['-hide_banner', '-i', path]).stderr}';
        expect(info, contains('Audio: $codec'));
        expect(info, contains('Duration: 00:00:08.0'));
        if (format.ext == 'mp3') expect(info, contains('320 kb/s'));
      });
    }

    test('m4a : le fichier de YouTube est gardé tel quel', () async {
      final src = File('${dir.path}/abc.m4a')..writeAsBytesSync([1, 2, 3]);
      expect(await Mp3Service().convert(src.path, format: const OutputFormat('m4a')), src.path);
      expect(src.readAsBytesSync(), [1, 2, 3]);
    });

    test('garde l\'original si la conversion échoue', () async {
      final src = File('${dir.path}/abc.m4a')..writeAsBytesSync(List.filled(5000, 7));
      await expectLater(Mp3Service().convert(src.path), throwsException);
      expect(src.existsSync(), isTrue);
      expect(dir.listSync().length, 1);
    });
  }, skip: _hasFfmpeg() ? false : 'ffmpeg absent');
}
