import 'dart:convert';
import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:platine/services/convert_service.dart';
import 'package:platine/services/library_service.dart';
import 'package:platine/services/mp3_service.dart';
import 'package:platine/theme/platine_theme.dart';
import 'package:platine/ui/screens/convert_screen.dart';
import 'package:provider/provider.dart';

bool _hasFfmpeg() {
  try {
    return Process.runSync('ffmpeg', ['-version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void _ff(List<String> args) {
  final r = Process.runSync('ffmpeg', ['-v', 'error', '-y', ...args]);
  if (r.exitCode != 0) throw Exception(r.stderr);
}

String _info(String path) => '${Process.runSync('ffmpeg', ['-hide_banner', '-i', path], stderrEncoding: const Utf8Codec(allowMalformed: true)).stderr}';

/// Le fichier se décode-t-il en entier sans erreur ?
void _expectDecodes(String path) {
  final r = Process.runSync('ffmpeg', ['-v', 'error', '-xerror', '-i', path, '-map', '0:a', '-f', 'null', '-']);
  expect('${r.stderr}', isEmpty, reason: path);
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late LibraryService lib;
  late ConvertService service;
  late Uint8List cover;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('platine_conv');
    Directory('${dir.path}/support').createSync();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => '${dir.path}/support');
    lib = LibraryService()..autoFillOnImport = false;
    await lib.init();
    lib.autoFillOnImport = false;
    service = ConvertService(lib);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void makeCover() {
    _ff(['-f', 'lavfi', '-i', 'color=red:s=64x64', '-frames:v', '1', '${dir.path}/c.jpg']);
    cover = File('${dir.path}/c.jpg').readAsBytesSync();
  }

  String source(String name, {List<String> args = const [], int seconds = 4}) {
    final p = '${dir.path}/$name';
    File(p).parent.createSync(recursive: true);
    _ff([
      '-f', 'lavfi', '-i', 'sine=440:duration=$seconds:sample_rate=44100', '-ac', '2', //
      '-metadata', 'title=Été = 1; #2', '-metadata', 'artist=Moi', '-metadata', 'album=Disque',
      '-metadata', 'album_artist=Nous', '-metadata', 'track=3', '-metadata', 'date=2001', '-metadata', 'genre=Rock',
      ...args, p,
    ]);
    return p;
  }

  group('PC', () {
    test('chaque format vers chaque format, tags compris', () async {
      makeCover();
      final bad = <String>[];
      for (final from in ['flac', 'mp3', 'm4a', 'ogg', 'opus', 'wav']) {
        final raw = source('raw.$from', args: [if (from == 'ogg') ...['-c:a', 'libvorbis'],]);
        for (final to in ConvertService.formats) {
          final out = '${dir.path}/$from-vers.$to';
          final tags = await AudioTags.of(raw, null);
          await ConvertService.convertFile(raw, out, OutputFormat(to),
              tags: AudioTags(title: tags.title, artist: tags.artist, album: tags.album, albumArtist: tags.albumArtist,
                  genre: tags.genre, trackNumber: tags.trackNumber, year: tags.year, cover: cover));
          _expectDecodes(out);
          final m = readMetadata(File(out), getImage: true);
          if (((m.duration?.inMilliseconds ?? 0) - 4000).abs() > 150) bad.add('$from>$to durée ${m.duration}');
          if (m.title != 'Été = 1; #2') bad.add('$from>$to titre ${m.title}');
          // audio_metadata_reader renvoie l'artiste de l'album pour un MP3, et ne lit pas
          // celui d'un M4A : ces champs sont vérifiés avec ffmpeg plus bas.
          if (to != 'mp3' && m.artist != 'Moi') bad.add('$from>$to artiste ${m.artist}');
          if (m.album != 'Disque') bad.add('$from>$to album ${m.album}');
          if (to != 'wav') {
            final info = _info(out);
            if (!RegExp(r'\bartist +: Moi', caseSensitive: false).hasMatch(info)) bad.add('$from>$to artiste\n$info');
            if (from != 'wav' && !RegExp(r'album_artist +: Nous').hasMatch(info)) bad.add('$from>$to artiste album');
            if (m.trackNumber != 3) bad.add('$from>$to piste ${m.trackNumber}');
            if (m.year?.year != 2001) bad.add('$from>$to année ${m.year}');
            if (!m.genres.contains('Rock')) bad.add('$from>$to genre ${m.genres}');
            if (m.pictures.firstOrNull?.bytes.length != cover.length) bad.add('$from>$to pochette');
          }
        }
      }
      expect(bad, isEmpty);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('débit demandé, 24 bits conservés, MP3 ramené à 16 bits', () async {
      final hi = source('hi.flac', args: ['-sample_fmt', 's32', '-ar', '96000']);
      await ConvertService.convertFile(hi, '${dir.path}/a.wav', const OutputFormat('wav'));
      expect(_info('${dir.path}/a.wav'), contains('pcm_s24le'));
      await ConvertService.convertFile(hi, '${dir.path}/a.mp3', const OutputFormat('mp3', 320));
      expect(_info('${dir.path}/a.mp3'), contains('320 kb/s'));
      await ConvertService.convertFile('${dir.path}/a.mp3', '${dir.path}/b.flac', const OutputFormat('flac'));
      expect(_info('${dir.path}/b.flac'), isNot(contains('24 bit')));
    });

    test('dossier : sous-dossiers reproduits, rien écrasé, relance sans doublon', () async {
      source('in/a.flac');
      source('in/CD 2/b.wav');
      source('in/deja.mp3');
      File('${dir.path}/in/casse.flac').writeAsBytesSync(List.filled(5000, 7));
      File('${dir.path}/in/note.txt').writeAsStringSync('x');
      final r = ConvertRequest(folder: '${dir.path}/in', format: const OutputFormat('mp3', 192), outputDir: '${dir.path}/out');
      await service.run(r);
      expect(File('${dir.path}/out/a.mp3').existsSync(), isTrue);
      expect(File('${dir.path}/out/CD 2/b.mp3').existsSync(), isTrue);
      expect((service.converted, service.skipped, service.errors.length), (2, 1, 1));
      expect(File('${dir.path}/in/casse.flac').existsSync(), isTrue);
      expect(Directory('${dir.path}/out').listSync(recursive: true).whereType<File>().length, 2);
      await service.run(r);
      expect((service.converted, service.skipped), (0, 3));
      // Fichiers choisis un par un : nom libre, l'existant reste.
      await service.run(ConvertRequest(files: ['${dir.path}/in/a.flac'], format: const OutputFormat('mp3', 128), outputDir: '${dir.path}/out'));
      expect(File('${dir.path}/out/a (2).mp3').existsSync(), isTrue);
    });

    test('remplacer les originaux garde les playlists', () async {
      final a = source('a.flac');
      final b = source('b.mp3');
      await lib.importPaths([a, b]);
      final p = await lib.createPlaylist('P');
      await lib.addAllToPlaylist(p, lib.tracks);
      lib.trackByPath(a)!.title = 'Corrigé';
      await service.run(ConvertRequest(files: [a, b], format: const OutputFormat('mp3', 128), deleteOriginals: true, addToLibrary: true));
      expect(service.errors, isEmpty);
      expect(File(a).existsSync(), isFalse);
      expect(lib.tracks.map((t) => t.path).toSet(), {'${dir.path}/a.mp3', b});
      expect(lib.playlistTracks(p).length, 2);
      expect(readMetadata(File('${dir.path}/a.mp3')).title, 'Corrigé');
      expect(_info(b), contains('128 kb/s'));
    });

    test('original abîmé jamais supprimé, arrêt sans reste', () async {
      final a = source('a.flac', seconds: 20);
      final bytes = File(a).readAsBytesSync();
      for (var i = bytes.length ~/ 2; i < bytes.length ~/ 2 + 3000; i++) {
        bytes[i] = 0x55;
      }
      File(a).writeAsBytesSync(bytes);
      await service.run(ConvertRequest(files: [a], format: const OutputFormat('mp3', 128), deleteOriginals: true));
      expect((service.converted, service.notDeleted), (1, 1));
      expect(File(a).existsSync(), isTrue);

      final long = source('long.wav', seconds: 1200);
      final run = service.run(ConvertRequest(files: [long], format: const OutputFormat('mp3', 320), deleteOriginals: true));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      service.cancel();
      await run;
      expect(service.converted, 0);
      expect(File(long).existsSync(), isTrue);
      expect(dir.listSync().where((e) => e.path.endsWith('.part')), isEmpty);
    });

    // Android : MediaMuxer produit des MP4 sans tags, « moov » avant ou après le son.
    for (final fast in [true, false]) {
      test('tags MP4 ajoutés (${fast ? 'moov au début' : 'moov à la fin'})', () {
        makeCover();
        final p = '${dir.path}/x.m4a';
        _ff(['-f', 'lavfi', '-i', 'sine=440:duration=5', '-c:a', 'aac', if (fast) ...['-movflags', '+faststart'], p]);
        final t = AudioTags(title: 'Été', artist: 'Moi', albumArtist: 'Nous', trackNumber: 300, year: 1999, cover: cover, lyrics: 'Là\nla');
        ConvertService.writeTags(File(p), t);
        _expectDecodes(p);
        final m = readMetadata(File(p), getImage: true);
        expect((m.title, m.artist, m.trackNumber, m.year?.year), ('Été', 'Moi', 300, 1999));
        expect(m.lyrics, 'Là\nla');
        expect(m.pictures.single.bytes, cover);
        expect(_info(p), contains('album_artist    : Nous'));
      });
    }

    test('tags et paroles ajoutés à un MP3 et un FLAC nus', () {
      makeCover();
      for (final ext in ['mp3', 'flac']) {
        final p = '${dir.path}/x.$ext';
        _ff(['-f', 'lavfi', '-i', 'sine=440:duration=2', p]);
        ConvertService.writeTags(File(p), AudioTags(title: 'Été', artist: 'Moi', cover: cover, lyrics: 'Là\nla'));
        _expectDecodes(p);
        final m = readMetadata(File(p), getImage: true);
        expect((m.title, m.artist, m.lyrics), ('Été', 'Moi', 'Là\nla'), reason: ext);
        expect(m.pictures.single.bytes, cover);
      }
    });

    test('WAV écrit depuis du PCM', () async {
      var left = 3;
      final out = File('${dir.path}/x.wav');
      final n = await ConvertService.writeWav(() async => Uint8List(left-- > 0 ? 44100 * 4 : 0), out, rate: 44100, channels: 2);
      expect(n, 44100 * 3);
      ConvertService.writeWavTags(out, const AudioTags(title: 'Été', artist: 'Moi'));
      expect(readMetadata(out).title, 'Été');
      _expectDecodes(out.path);
      expect(_info(out.path), contains('Duration: 00:00:03.00'));
    });
  }, skip: _hasFfmpeg() ? false : 'ffmpeg absent');

  testWidgets('écran de conversion', (tester) async {
    final shots = Platform.environment['GOLDEN_DIR'];
    final theme = PlatineTheme.fallback;
    // Aperçu en image : GOLDEN_DIR=… FONT=police.ttf flutter test … --update-goldens
    if (shots != null) {
      final font = File(Platform.environment['FONT']!).readAsBytesSync();
      for (final f in ['Roboto', 'Ahem', 'FlutterTest']) {
        await (FontLoader(f)..addFont(Future.value(ByteData.sublistView(font)))).load();
      }
    }
    for (final size in const [Size(390, 1100), Size(1100, 900)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<PlatineTheme>.value(value: theme),
          ChangeNotifierProvider<LibraryService>.value(value: lib),
          ChangeNotifierProvider<ConvertService>.value(value: service),
        ],
        child: MaterialApp(theme: theme.toMaterial(), debugShowCheckedModeBanner: false, home: const ConvertScreen(paths: ['/m/Artiste - Titre.flac'])),
      ));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      if (shots != null) {
        await expectLater(find.byType(ConvertScreen), matchesGoldenFile('$shots/convert_${size.width.toInt()}.png'));
      }
    }
    await tester.tap(find.text('FLAC'));
    await tester.pump();
    expect(find.text('Débit (kbps)'), findsNothing);
    expect(find.text('Convertir en FLAC'), findsOneWidget);
    addTearDown(tester.view.reset);
  });
}
