import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:platine/models/track.dart';
import 'package:platine/services/audio_handler.dart';
import 'package:platine/theme/platine_theme.dart';
import 'package:platine/ui/screens/queue_sheet.dart';
import 'package:provider/provider.dart';

import 'fake_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  List<Track> tracks(int n) =>
      [for (var i = 0; i < n; i++) Track(id: 't$i', path: '/m/$i.mp3', title: 'Titre $i', artist: 'A')];

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.ryanheise.audio_session'), (_) async => null);
    JustAudioPlatform.instance = FakeAudio();
  });

  for (final shuffle in [false, true]) {
    test('loin dans une grande liste, aucun titre passé ne disparaît (aléatoire : $shuffle)', () async {
      final a = PlatineAudioHandler();
      await a.playTracks(tracks(2000), shuffle: shuffle);
      await pumpEventQueue();
      final order = a.tracks.map((t) => t.id).toList();
      await a.skipToQueueItem(1500);
      await pumpEventQueue();
      expect(a.player.currentIndex, 1500);
      expect(a.tracks.map((t) => t.id), order);
      expect(a.currentTrack!.id, order[1500]);
    });
  }

  testWidgets('la file s\'ouvre sur le titre en cours et on remonte voir les précédents', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final goldens = Platform.environment['GOLDEN_DIR'];
    late PlatineAudioHandler a;
    await tester.runAsync(() async {
      // Aperçu en image : GOLDEN_DIR=… FONT=police.ttf flutter test … --update-goldens
      final font = Platform.environment['FONT'];
      if (font != null) {
        final data = ByteData.sublistView(File(font).readAsBytesSync());
        for (final f in ['DMSans_regular', 'DMSans_500', 'DMSans_700', 'Fraunces_600', 'Fraunces_700', 'Roboto']) {
          await (FontLoader(f)..addFont(Future.value(data))).load();
        }
      }
      a = PlatineAudioHandler();
      await a.playTracks(tracks(60), startIndex: 28, label: 'Ma playlist');
      await a.skipToNext();
      await a.skipToNext();
      await pumpEventQueue();
    });
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<PlatineTheme>.value(value: PlatineTheme.fallback),
        Provider<PlatineAudioHandler>.value(value: a),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: Builder(
          builder: (c) => Scaffold(
            body: Center(child: TextButton(onPressed: () => showQueueSheet(c), child: const Text('ouvrir'))),
          ),
        ),
      ),
    ));
    // La pochette de secours répète le titre : on prend le texte de la ligne.
    Finder titre(String t) => find.text(t).last;
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      while (tester.takeException() != null) {} // polices Google absentes des tests
    }

    await tester.tap(find.text('ouvrir'));
    await settle();
    expect(find.text('EN COURS').hitTestable(), findsOneWidget);
    expect(titre('Titre 30').hitTestable(), findsOneWidget);
    expect(find.text('Titre 29').hitTestable(), findsNothing);
    if (goldens != null) {
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('$goldens/file_ouverte.png'));
    }

    await tester.tap(find.text('30 avant'));
    await settle();
    expect(titre('Titre 29').hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(titre('Titre 28')).dy, lessThan(tester.getTopLeft(titre('Titre 29')).dy));
    if (goldens != null) {
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('$goldens/file_remontee.png'));
    }

    // Le titre suivant démarre pendant qu'on regarde : le précédent rejoint « Avant ».
    await tester.runAsync(() async {
      await a.skipToNext();
      await pumpEventQueue();
    });
    await settle();
    expect(find.text('31 avant'), findsOneWidget);
    expect(titre('Titre 30').hitTestable(), findsOneWidget);

    // Jusqu'en haut, puis on relance un ancien titre : la file reste entière.
    await tester.dragUntilVisible(
        find.text('AVANT · 31').hitTestable(), find.byType(CustomScrollView), const Offset(0, 300));
    await settle();
    await tester.tap(titre('Titre 1'));
    // Le changement alterne entre l'horloge du test et la vraie.
    for (var i = 0; i < 20 && a.currentTrack!.id != 't1'; i++) {
      await tester.runAsync(() => pumpEventQueue());
      await tester.pump();
    }
    await settle();
    expect(a.currentTrack!.id, 't1');
    expect(a.tracks.length, 60);
    expect(find.text('EN COURS'), findsNothing);
  });
}
