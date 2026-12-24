import 'dart:io';
import 'dart:math';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:platine/services/library_service.dart';
import 'package:platine/services/tag_writer.dart';

void main() {
  testWidgets('optimiser toutes les pochettes, puis restaurer', (tester) async {
    await tester.runAsync(() async {
      final root = Directory.systemTemp.createTempSync('platine_masse');
      addTearDown(() => root.deleteSync(recursive: true));
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => '${root.path}/data',
      );
      final rnd = Random(1);
      final large = img.Image(width: 1200, height: 1200);
      for (final p in large) {
        p.setRgb(p.x % 256, rnd.nextInt(256), 90);
      }
      final heavy = img.encodeJpg(large, quality: 95);
      final light = img.encodeJpg(img.Image(width: 50, height: 50));

      File mp3(String name, Uint8List cover) {
        final f = File('${root.path}/$name.mp3');
        final frame = Uint8List(417)..setAll(0, [0xFF, 0xFB, 0x90, 0x64]);
        f.writeAsBytesSync([for (var i = 0; i < 20; i++) ...frame]);
        writeTagsToFile(f, TagEdit({TagField.title, TagField.album, TagField.cover}, title: name, album: 'X', cover: cover));
        return f;
      }

      Uint8List inFile(File f) => readMetadata(f, getImage: true).pictures.single.bytes;
      final a = mp3('a', heavy), b = mp3('b', heavy), c = mp3('c', light);

      final lib = LibraryService();
      await lib.init();
      await lib.setAutoFillOnImport(false);
      await lib.importPaths([a.path, b.path, c.path]);
      await lib.optimizeAllCovers();

      final r = lib.coverBatch!;
      expect((r.running, r.total, r.done, r.covers, r.tracks, r.notWritten), (false, 2, 2, 1, 2, 0));
      expect(r.savedBytes, greaterThan(0));
      for (final f in [a, b]) {
        expect(img.decodeJpg(inFile(f))!.width, 800);
        expect(readMetadata(f).album, 'X');
      }
      expect(inFile(c), light);

      // Relancer ne recompresse rien.
      await lib.optimizeAllCovers();
      expect(lib.coverBatch!.covers, 0);

      expect(await lib.restorePrevious([lib.trackByPath(a.path)!]), isNull);
      expect(inFile(a), heavy);

      // Sans toucher aux fichiers.
      await lib.optimizeAllCovers(writeToFiles: false);
      expect(lib.coverBatch!.covers, 1);
      expect(inFile(a), heavy);
    });
  });
}
