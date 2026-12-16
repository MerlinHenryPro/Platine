// ignore_for_file: avoid_print
// Test d'endurance : lance la vraie appli (PC/Linux), importe des morceaux, ouvre et
// ferme l'écran de lecture, enchaîne les morceaux et les modifications, et mesure
// le temps des images et la mémoire pour repérer un ralentissement qui s'installe.
//
//   STRESS_MUSIC=/chemin/vers/mp3 flutter test integration_test/stress_test.dart -d linux
//
// Les durées d'image n'ont de sens que comparées entre deux versions sur la même
// machine (en mode debug et en rendu logiciel, elles sont bien plus longues qu'au
// téléphone). Ce qui compte : la mémoire ne doit pas grimper tour après tour, et en
// pause aucun widget ne doit être reconstruit ni redessiné.
import 'dart:io';
import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';

import 'package:platine/main.dart' as app;
import 'package:platine/services/audio_handler.dart';
import 'package:platine/services/library_service.dart';
import 'package:platine/ui/screens/player_screen.dart';
import 'package:platine/ui/screens/shelf_screen.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // L'appli demande elle-même ses images (comme sur un vrai téléphone) :
  // le nombre d'images compté est celui qu'elle calcule vraiment.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('endurance : lecture, écran de lecture, modifications', (tester) async {
    final dir = Platform.environment['STRESS_MUSIC'] ?? '/tmp/music';
    final files = Directory(dir).listSync().whereType<File>().where((f) => f.path.endsWith('.mp3')).map((f) => f.path).toList()..sort();
    expect(files, isNotEmpty);

    final timings = <FrameTiming>[];
    SchedulerBinding.instance.addTimingsCallback(timings.addAll);
    String rss() => '${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)} Mo';
    // Temps de construction + dessin moyen et pire sur les images d'une phase.
    String frames() {
      if (timings.isEmpty) return 'aucune image (rien ne se redessine)';
      final ms = timings.map((t) => (t.buildDuration + t.rasterDuration).inMicroseconds / 1000).toList()..sort();
      final avg = ms.reduce((a, b) => a + b) / ms.length;
      final p95 = ms[(ms.length * 0.95).floor().clamp(0, ms.length - 1)];
      double mean(Duration Function(FrameTiming) f) =>
          timings.map((t) => f(t).inMicroseconds / 1000).reduce((a, b) => a + b) / timings.length;
      final split = '(construction ${mean((t) => t.buildDuration).toStringAsFixed(1)} / dessin ${mean((t) => t.rasterDuration).toStringAsFixed(1)})';
      final r = '${ms.length} images $split, moy ${avg.toStringAsFixed(1)} ms, p95 ${p95.toStringAsFixed(1)} ms, pire ${ms.last.toStringAsFixed(1)} ms';
      timings.clear();
      return r;
    }

    Future<void> run(Duration d) async {
      await Future<void>.delayed(d);
    }

    app.main();
    await run(const Duration(seconds: 4));
    final ctx = tester.element(find.byType(ShelfScreen));
    final library = ctx.read<LibraryService>();
    final audio = ctx.read<PlatineAudioHandler>();
    final nav = Navigator.of(ctx, rootNavigator: true);
    print('Démarrage : ${rss()} ; ${frames()}');

    await library.setAutoFillOnImport(false); // pas de recherche en ligne pendant la mesure
    final sw = Stopwatch()..start();
    await library.importPaths(files);
    await run(const Duration(seconds: 2));
    print('Import de ${files.length} morceaux : ${sw.elapsedMilliseconds} ms ; ${rss()} ; ${frames()}');
    final tracks = library.tracks.where((t) => files.contains(t.path)).toList();

    // 1. Lancer un morceau, ouvrir l'écran de lecture, le refermer (x40).
    for (var round = 0; round < 4; round++) {
      for (var i = 0; i < 10; i++) {
        await audio.playTracks(tracks, startIndex: (round * 10 + i) % tracks.length);
        nav.push(PlayerScreen.route(cassette: i.isOdd));
        await run(const Duration(milliseconds: 900));
        nav.pop();
        await run(const Duration(milliseconds: 500));
      }
      print('Ouvrir/fermer la lecture, tour ${round + 1}/4 : ${rss()} ; ${frames()}');
    }

    // 2. Morceau suivant en rafale, écran de lecture ouvert.
    nav.push(PlayerScreen.route());
    await run(const Duration(milliseconds: 600));
    for (var i = 0; i < 60; i++) {
      await audio.skipToNext();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await run(const Duration(seconds: 2));
    nav.pop();
    await run(const Duration(milliseconds: 600));
    print('60 × suivant : ${rss()} ; ${frames()} ; position file ${audio.player.currentIndex}/${audio.entries.length}');

    // 3. Modifier les morceaux les uns après les autres (tags écrits dans les fichiers),
    //    sans attendre la fin de chaque écriture, pendant la lecture.
    await audio.playTracks(tracks);
    final rnd = Random(1);
    final cover = File('$dir/cover1.jpg').existsSync() ? File('$dir/cover1.jpg').readAsBytesSync() : null;
    for (var round = 0; round < 3; round++) {
      sw.reset();
      final pending = <Future<String?>>[];
      for (final t in tracks) {
        pending.add(library.editTracks([t],
            title: '${t.title.split(' ·').first} · v$round',
            genre: ['Rock', 'Jazz', 'Pop'][rnd.nextInt(3)],
            coverBytes: round == 1 ? cover : null));
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      final errors = (await Future.wait(pending)).whereType<String>().toList();
      await run(const Duration(seconds: 1));
      print('Modification de ${tracks.length} morceaux, tour ${round + 1}/3 : ${sw.elapsedMilliseconds} ms, '
          '${errors.length} erreurs ; ${rss()} ; ${frames()}');
      if (errors.isNotEmpty) print('  ${errors.first}');
    }

    // 4. Les infos relues dans les fichiers doivent être les dernières.
    final reread = await library.lyricsOf(tracks.first); // force une lecture du fichier sans planter
    print('Relecture OK (${reread == null ? 'pas de paroles' : 'paroles'}) ; titre ${tracks.first.title}');

    // 5. Retour au calme : la mémoire doit redescendre ou rester stable.
    await audio.pause();
    for (var i = 1; i <= 6; i++) {
      await run(const Duration(seconds: 1));
      await SchedulerBinding.instance.endOfFrame;
      print('Au repos, seconde $i : ${rss()} ; ${frames()}');
    }
    var items = 0, states = 0, queues = 0, positions = 0;
    final subs = [
      audio.mediaItem.listen((_) => items++),
      audio.playbackState.listen((_) => states++),
      audio.queue.listen((_) => queues++),
      audio.player.positionStream.listen((_) => positions++),
    ];
    await run(const Duration(seconds: 3));
    for (final s in subs) {
      await s.cancel();
    }
    var rebuilds = 0, paints = 0;
    debugOnRebuildDirtyWidget = (_, _) => rebuilds++;
    debugProfilePaintsEnabled = true;
    debugOnProfilePaint = (_) => paints++;
    await run(const Duration(seconds: 2));
    debugOnRebuildDirtyWidget = null;
    debugProfilePaintsEnabled = false;
    debugOnProfilePaint = null;
    print('En 2 s de pause : $rebuilds widgets reconstruits, $paints objets redessinés');
    print('Rappels d\'animation actifs : ${SchedulerBinding.instance.transientCallbackCount}');
    print('En 3 s de pause : mediaItem $items, playbackState $states, queue $queues, position $positions');
    expect(library.tracks.length, greaterThanOrEqualTo(tracks.length));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
