import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:platine/services/cover_optimizer.dart';
import 'package:platine/services/tag_writer.dart';

final _hasFfmpeg = () {
  try {
    return Process.runSync('ffmpeg', ['-version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}();

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('platine_tags'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// Deux secondes de son, encodées par ffmpeg.
  File make(String name, List<String> args) {
    final path = '${dir.path}/$name';
    final r = Process.runSync('ffmpeg', [
      '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'sine=d=2:r=48000', '-fflags', '+bitexact', ...args, path, //
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return File(path);
  }

  Map<String, String> tags(File f) {
    final r = Process.runSync(
        'ffprobe', ['-v', 'error', '-show_entries', 'format_tags', '-of', 'json', f.path], stdoutEncoding: utf8);
    final t = ((jsonDecode(r.stdout as String) as Map)['format'] as Map?)?['tags'] as Map? ?? {};
    return {for (final e in t.entries) '${e.key}'.toLowerCase(): '${e.value}'};
  }

  /// Empreinte du son décodé : elle ne doit jamais bouger.
  String sound(File f) {
    final r = Process.runSync('ffmpeg', ['-v', 'error', '-i', f.path, '-map', '0:a', '-f', 'md5', '-']);
    expect('${r.stderr}', isEmpty);
    return '${r.stdout}';
  }

  final cover = img.encodeJpg(img.Image(width: 20, height: 20));
  final all = TagEdit(
    TagField.values.toSet(),
    title: 'Été 夏',
    artist: 'Stromaé',
    album: 'Neuf',
    albumArtist: 'Divers',
    trackNumber: 3,
    year: 2001,
    genre: 'Électro',
    cover: cover,
  );

  final cases = <String, List<String>>{
    'sans_tag.mp3': ['-id3v2_version', '0'],
    'v23.mp3': ['-id3v2_version', '3', '-metadata', 'title=vieux'],
    'v24.mp3': ['-metadata', 'title=vieux'],
    'fin.m4a': ['-metadata', 'title=vieux'],
    'debut.m4a': ['-movflags', '+faststart', '-metadata', 'title=vieux'],
    'fragments.m4a': ['-movflags', '+frag_keyframe+empty_moov', '-frag_duration', '500000'],
    'son.flac': ['-metadata', 'title=vieux'],
  };
  cases.forEach((name, args) {
    test('écrit tout dans $name sans toucher au son', () {
      final f = make(name, args);
      final before = sound(f);
      writeTagsToFile(f, all);
      expect(sound(f), before);
      final t = tags(f);
      expect(t['title'], 'Été 夏');
      expect(t['artist'], 'Stromaé');
      expect(t['album'], 'Neuf');
      expect(t['album_artist'] ?? t['albumartist'], 'Divers');
      expect(t['track'] ?? t['tracknumber'], startsWith('3'));
      expect(t['date'], startsWith('2001'));
      expect(t['genre'], 'Électro');
      final m = readMetadata(f, getImage: true);
      expect(m.title, 'Été 夏');
      expect(m.album, 'Neuf');
      expect(m.year?.year, 2001);
      expect(m.trackNumber, 3);
      expect(m.pictures.single.bytes, cover);
      // Une deuxième écriture ne laisse rien traîner.
      writeTagsToFile(f, TagEdit({TagField.cover, TagField.genre}));
      expect(readMetadata(f, getImage: true).pictures, isEmpty);
      expect(tags(f).containsKey('genre'), isFalse);
      expect(tags(f)['title'], 'Été 夏');
      expect(sound(f), before);
    }, skip: !_hasFfmpeg);
  });

  for (final name in ['a.mp3', 'a.m4a', 'a.flac']) {
    test('$name : seuls les champs choisis changent', () {
      final f = make(name, [
        '-metadata', 'title=Vieux titre', '-metadata', 'artist=Vieux', '-metadata', 'album_artist=Groupe', //
        '-metadata', 'track=2/12', '-metadata', 'composer=Bach', '-metadata', 'lyrics=la la la',
      ]);
      final before = tags(f);
      writeTagsToFile(f, const TagEdit({TagField.album, TagField.year}, title: 'NON', album: 'Oui', year: 1999));
      final after = tags(f);
      expect(after['album'], 'Oui');
      expect(after['title'], 'Vieux titre');
      expect(after['artist'], 'Vieux');
      expect(after['album_artist'], before['album_artist']);
      expect(after['composer'], 'Bach');
      expect(after['track'], '2/12');
      expect({for (final e in after.entries) if (e.key.startsWith('lyrics')) e.value}, {'la la la'});
    }, skip: !_hasFfmpeg);
  }

  test('un vieux tag ID3v1 est repris', () {
    final f = make('v1.mp3', ['-id3v2_version', '0']);
    final v1 = Uint8List(128)
      ..setAll(0, latin1.encode('TAGVieux'))
      ..setAll(33, latin1.encode('Moi'));
    f.writeAsBytesSync(v1, mode: FileMode.append);
    writeTagsToFile(f, const TagEdit({TagField.title}, title: 'Neuf'));
    final m = readMetadata(f);
    expect((m.title, m.artist), ('Neuf', 'Moi'));
  }, skip: !_hasFfmpeg);

  for (final name in ['a.opus', 'a.ogg', 'a.aac', 'a.wav']) {
    test('$name : refus clair, fichier intact', () {
      final f = make(name, name == 'a.ogg' ? ['-c:a', 'libvorbis'] : ['-map_metadata', '-1']);
      final before = f.readAsBytesSync();
      expect(() => writeTagsToFile(f, const TagEdit({TagField.title}, title: 'Neuf')),
          throwsA(isA<UnsupportedTagFormat>()));
      expect(f.readAsBytesSync(), before);
    }, skip: !_hasFfmpeg);
  }

  testWidgets('une grande pochette est réduite, une petite laissée telle quelle', (tester) async {
    await tester.runAsync(() async {
      final big = img.Image(width: 1600, height: 1200);
      final rnd = Random(1);
      for (final p in big) {
        p.setRgb(p.x % 256, p.y % 256, rnd.nextInt(256));
      }
      final src = Uint8List.fromList(img.encodePng(big));
      final o = (await CoverOptimizer.optimize(src))!;
      expect((o.before.width, o.before.height), (1600, 1200));
      expect((o.after.width, o.after.height), (800, 600));
      final back = img.decodeJpg(o.bytes)!;
      expect((back.width, back.height), (800, 600));
      expect(o.bytes.length, lessThan(src.length));

      // Photo de téléphone prise debout : rotation EXIF respectée.
      final photo = img.Image(width: 1600, height: 1200)..exif.imageIfd.orientation = 6;
      for (final p in photo) {
        p.setRgb(p.x < 800 ? 255 : 0, 0, p.y * 7 % 256);
      }
      final r = (await CoverOptimizer.optimize(img.encodeJpg(photo, quality: 100)))!;
      final rb = img.decodeJpg(r.bytes)!;
      expect((rb.width, rb.height), (600, 800));
      expect(rb.getPixel(300, 100).r, greaterThan(200)); // la moitié gauche passe en haut
      expect(rb.getPixel(300, 700).r, lessThan(60));

      expect(await CoverOptimizer.optimize(cover), isNull);
      expect(await CoverOptimizer.optimize(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });
}
