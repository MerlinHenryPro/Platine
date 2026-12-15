import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:platine/models/track.dart';
import 'package:platine/services/cover_colors.dart';
import 'package:platine/theme/platine_theme.dart';
import 'package:platine/ui/widgets/alpha_index.dart';
import 'package:platine/ui/widgets/cassette.dart';
import 'package:platine/ui/widgets/cassette_rack.dart';
import 'package:provider/provider.dart';

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  test('couleur dominante : la couleur qui occupe le plus de pixels', () {
    final px = <int>[];
    for (var i = 0; i < 70; i++) {
      px.addAll([200, 30, 30, 255]); // rouge
    }
    for (var i = 0; i < 30; i++) {
      px.addAll([250, 250, 250, 255]); // blanc
    }
    final c = CoverColors.dominant(px)!;
    expect((c.r * 255).round(), 200);
    expect((c.g * 255).round(), 30);
  });

  test('lettres de l\'index', () {
    expect(alphaLetter('Été indien'), 'E');
    expect(alphaLetter('  zebra'), 'Z');
    expect(alphaLetter('2 Be 3'), '#');
    expect(alphaLetter(null), '#');
    expect(alphaPositions<String>(['abba', 'Alors', 'bob', 'Ça', 'zz'], (s) => s), {'A': 0, 'B': 2, 'C': 3, 'Z': 4});
  });

  // Rendu des cassettes et de l'animation, enregistré en images (GOLDEN_DIR=…).
  final goldens = Platform.environment['GOLDEN_DIR'];
  testWidgets('rack et animation de sortie', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    const theme = PlatineTheme.fallback;
    final covers = ['red', 'blue', 'green', null];
    final tracks = [
      for (var i = 0; i < 12; i++)
        Track(
          id: '$i',
          path: '/x/$i.mp3',
          title: '${['Alors on danse', 'Bohemian Rhapsody', 'Creep', 'Dancing Queen'][i % 4]} $i',
          artist: 'Artiste $i',
          coverPath: covers[i % 4] == null ? null : '$goldens/../covers/${covers[i % 4]}.png',
        ),
    ];
    if (goldens == null) return;
    await tester.runAsync(() async {
      for (final t in tracks) {
        await CoverColors.of(t.coverPath);
      }
    });
    final anim = AnimationController(vsync: const TestVSync());
    await tester.pumpWidget(
      Provider<PlatineTheme>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF7C4432),
            body: Stack(
              children: [
                AlphaListView(
                  itemCount: tracks.length,
                  itemExtent: 46,
                  positions: alphaPositions<Track>(tracks, (t) => t.title),
                  itemBuilder: (context, i) => Padding(
                    padding: const EdgeInsets.all(3),
                    child: CassetteSpine(
                      title: tracks[i].title,
                      artist: tracks[i].artist,
                      coverPath: tracks[i].coverPath,
                      theme: theme,
                    ),
                  ),
                ),
                CassettePullOut(
                  animation: anim,
                  track: tracks[0],
                  from: const Rect.fromLTWH(7, 3, 360, 40),
                  theme: theme,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    for (final t in [0.0, 0.15, 0.4, 0.6, 0.85]) {
      anim.value = t;
      await tester.pump();
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('$goldens/rack_$t.png'));
    }
  });
}
