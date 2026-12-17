import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platine/services/library_service.dart';

/// MP3 minimal (silence MPEG) avec ou sans pochette, écrit par la même
/// bibliothèque que l'appli.
File _mp3(Directory dir, String name, {required String album, Uint8List? cover}) {
  final f = File('${dir.path}/$name.mp3');
  // Trame MPEG-1 Layer III 128 kb/s 44,1 kHz (417 octets), répétée.
  final frame = Uint8List(417)..setAll(0, [0xFF, 0xFB, 0x90, 0x64]);
  final b = BytesBuilder();
  // En-tête ID3v2.3 vide : la bibliothèque n'écrit que dans un tag existant.
  b.add([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 0]);
  for (var i = 0; i < 20; i++) {
    b.add(frame);
  }
  f.writeAsBytesSync(b.toBytes());
  final m = Mp3Metadata()
    ..songName = name
    ..album = album;
  if (cover != null) m.pictures.add(Picture(cover, 'image/png', PictureType.coverFront));
  writeMetadata(f, m);
  return f;
}

Uint8List _png(int seed) =>
    Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, for (var i = 0; i < 64; i++) (i * seed) & 0xFF]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('platine_restore');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '${root.path}/data',
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('changer l\'album garde la pochette, restaurer remet la pochette rare', () async {
    final music = Directory('${root.path}/music')..createSync();
    final rare = _png(7);
    final a = _mp3(music, 'a', album: 'Vieux', cover: rare);
    final b = _mp3(music, 'b', album: 'Vieux');

    final lib = LibraryService();
    await lib.init();
    await lib.setAutoFillOnImport(false);
    await lib.importPaths([a.path, b.path]);
    final ta = lib.tracks.firstWhere((t) => t.path == a.path);
    final tb = lib.tracks.firstWhere((t) => t.path == b.path);
    expect(ta.coverPath, isNotNull);
    expect(tb.coverPath, isNull);
    final rarePath = ta.coverPath!;

    // B (sans pochette à lui) change d'album : il garde celle de son album.
    expect(await lib.editTracks([tb], album: 'Nouveau'), isNull);
    expect(tb.coverPath, rarePath);
    expect(readMetadata(b, getImage: true).pictures.first.bytes, rare);

    // A change d'album et reçoit une autre pochette : la rare n'est plus utilisée.
    expect(await lib.editTracks([ta], album: 'Autre', coverBytes: _png(3)), isNull);
    expect(ta.coverPath, isNot(rarePath));
    expect(lib.canRestore(ta), isTrue);

    // Restaurer : album et pochette d'avant, dans Platine et dans le fichier.
    expect(await lib.restorePrevious([ta]), isNull);
    expect(ta.album, 'Vieux');
    expect(ta.coverPath, rarePath);
    final m = readMetadata(a, getImage: true);
    expect(m.album, 'Vieux');
    expect(m.pictures.first.bytes, rare);
    expect(lib.canRestore(ta), isFalse);
  });

  test('une pochette qui ne sert plus est rangée de côté, pas effacée', () async {
    final music = Directory('${root.path}/music')..createSync();
    final a = _mp3(music, 'a', album: 'Vieux', cover: _png(5));
    final lib = LibraryService();
    await lib.init();
    await lib.setAutoFillOnImport(false);
    await lib.importPaths([a.path]);
    final t = lib.tracks.single;
    final old = File(t.coverPath!);
    final name = old.uri.pathSegments.last;
    await lib.removeTrack(t);
    await old.setLastModified(DateTime.now().subtract(const Duration(days: 2)));
    await lib.tidyStorage();
    expect(old.existsSync(), isFalse);
    final kept = await lib.storedCovers();
    expect(kept.map((f) => f.uri.pathSegments.last), contains(name));
    expect(kept.firstWhere((f) => f.uri.pathSegments.last == name).readAsBytesSync(), _png(5));
  });
}
