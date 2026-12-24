import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platine/services/file_explorer.dart';
import 'package:platine/services/folder_scan.dart';
import 'package:platine/services/library_service.dart';

/// MP3 minimal (silence MPEG) de [frames] trames de 26 ms.
File _mp3(String path, {int frames = 200}) {
  final frame = Uint8List(417)..setAll(0, [0xFF, 0xFB, 0x90, 0x64]);
  final b = BytesBuilder()..add([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 0]);
  for (var i = 0; i < frames; i++) {
    b.add(frame);
  }
  return File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(b.toBytes());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late String music;

  setUp(() {
    root = Directory.systemTemp.createTempSync('platine_scan');
    music = '${root.path}/zik';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '${root.path}/data',
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<LibraryService> open() async {
    final lib = LibraryService();
    await lib.init();
    await lib.setAutoFillOnImport(false);
    return lib;
  }

  List<String> names(LibraryService lib) => lib.tracks.map((t) => t.title).toList()..sort();

  test('chemins Windows : casse et barres ignorées', () {
    expect(isInside(r'C:\Musique\Rock\a.mp3', 'c:/musique/', windows: true), isTrue);
    expect(isInside(r'C:\Musique2\a.mp3', r'C:\Musique', windows: true), isFalse);
    expect(isInside(r'D:\a.mp3', r'D:\', windows: true), isTrue);
    expect(FileExplorer.selectParameters(r'C:\Zik/Moi, toi.mp3'), r'/select,"C:\Zik\Moi, toi.mp3"');
  });

  test('dossiers déduits d\'une collection existante', () {
    expect(
      guessFolders(['/home/moi/Music/A', '/home/moi/Music/B/C', '/data/Rap', '/data/Rap/x', '/data/Musical']),
      ['/data/Musical', '/data/Rap', '/home/moi/Music'],
    );
  });

  test('rescan : nouveaux morceaux, sans doublon', () async {
    _mp3('$music/a.mp3');
    final lib = await open();
    expect((await lib.followFolder(music)).added, 1);
    _mp3('$music/sous/b.mp3');
    File('$music/notes.txt').writeAsStringSync('x');
    expect((await lib.rescan()).added, 1);
    final again = await lib.rescan();
    expect(again.added, 0);
    expect(again.missing, isEmpty);
    expect(names(lib), ['a', 'b']);
  });

  test('dossier ignoré : masqué, relancé, puis repris avec infos et playlist', () async {
    _mp3('$music/a.mp3');
    final b = _mp3('$music/podcasts/b.mp3');
    var lib = await open();
    await lib.followFolder(music);
    final tb = lib.trackByPath(b.path)!;
    final p = await lib.createPlaylist('P');
    await lib.addAllToPlaylist(p, [tb, lib.tracks.firstWhere((t) => t.title == 'a')]);
    await lib.editTracks([tb], title: 'Corrigé', writeToFile: false);

    expect((await lib.ignoreFolder('$music/podcasts')).hidden, 1);
    _mp3('$music/podcasts/c.mp3');
    expect((await lib.rescan()).added, 0);
    expect(names(lib), ['a']);
    await lib.movePlaylistTrack(p, 0, 0);

    lib = await open(); // redémarrage
    await lib.tidyStorage();
    expect(names(lib), ['a']);
    expect(lib.hiddenIn('$music/podcasts'), 1);
    expect((await lib.followFolder('$music/podcasts')).added, 1);
    expect(names(lib), ['Corrigé', 'a', 'c']);
    expect(lib.playlistTracks(lib.playlists.single).map((t) => t.title), containsAll(['a', 'Corrigé']));
    expect(lib.canRestore(lib.trackByPath(b.path)!), isTrue);
    expect(lib.followedFolders, [music]);
    expect(lib.ignoredFolders, isEmpty);
  });

  test('ignorer un dossier suivi l\'arrête, un sous-dossier peut être suivi à part', () async {
    _mp3('$music/a.mp3');
    _mp3('$music/bien/b.mp3');
    final lib = await open();
    await lib.followFolder(music);
    await lib.ignoreFolder(music);
    expect(lib.tracks, isEmpty);
    expect(lib.followedFolders, isEmpty);
    await lib.followFolder('$music/bien');
    await lib.rescan();
    expect(names(lib), ['b']);
  });

  test('annuler remet les dossiers exactement comme avant', () async {
    _mp3('$music/a.mp3');
    _mp3('$music/podcasts/b.mp3');
    final lib = await open();
    await lib.followFolder(music);
    await lib.ignoreFolder('$music/podcasts');
    final r = await lib.ignoreFolder(music);
    expect(lib.tracks, isEmpty);
    await r.undo();
    expect(names(lib), ['a']);
    expect(lib.followedFolders, [music]);
    expect(lib.ignoredFolders, ['$music/podcasts']);
  });

  test('morceau déplacé : même entrée ; même nom mais autre durée : nouveau morceau', () async {
    final a = _mp3('$music/a.mp3');
    final z = _mp3('$music/z.mp3');
    final lib = await open();
    await lib.followFolder(music);
    final id = lib.trackByPath(a.path)!.id;
    Directory('$music/range').createSync();
    a.renameSync('$music/range/a.mp3');
    z.deleteSync();
    _mp3('$music/range/z.mp3', frames: 900);
    final r = await lib.rescan();
    expect((r.added, r.moved, r.missing.length), (1, 1, 1));
    expect(lib.byId(id)!.path, '$music/range/a.mp3');
    await lib.removeMissing(r.missing);
    expect(names(lib), ['a', 'z']);

    // Un nouveau fichier à l'ancienne place ne remplace pas le morceau déplacé.
    _mp3('$music/a.mp3', frames: 900);
    expect((await lib.rescan()).added, 1);
    expect(lib.byId(id)!.path, '$music/range/a.mp3');
    expect(names(lib), ['a', 'a', 'z']);
  });

  test('disque débranché : rien n\'est signalé comme disparu', () async {
    _mp3('$music/a.mp3');
    final lib = await open();
    await lib.followFolder(music);
    Directory(music).renameSync('${root.path}/ailleurs');
    final r = await lib.rescan();
    expect(r.unreachable, [music]);
    expect(r.missing, isEmpty);
    expect(names(lib), ['a']);
  });

  test('retiré à la main : le rescan ne le remet pas, sauf demande', () async {
    final a = _mp3('$music/a.mp3');
    final lib = await open();
    await lib.followFolder(music);
    await lib.removeTrack(lib.trackByPath(a.path)!);
    expect((await lib.rescan()).added, 0);
    expect(lib.removedCount, 1);
    await lib.forgetRemoved();
    expect((await lib.rescan()).added, 1);
  });
}
