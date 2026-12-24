import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:platine/services/audio_handler.dart';
import 'package:platine/services/cast/cast_service.dart';
import 'package:platine/services/library_service.dart';
import 'package:platine/services/update_service.dart';
import 'package:platine/theme/platine_theme.dart';
import 'package:platine/ui/screens/shelf_screen.dart';
import 'package:platine/ui/widgets/alpha_index.dart';
import 'package:provider/provider.dart';

/// Bibliothèque de 26 × 12 morceaux, un artiste et un album par morceau.
Future<LibraryService> _library(Directory root, int tab) async {
  final data = Directory('${root.path}/data')..createSync(recursive: true);
  final tracks = [
    for (var l = 0; l < 26; l++)
      for (var i = 0; i < 12; i++)
        {
          'id': '$l-$i',
          'path': '/x/$l-$i.mp3',
          'title': '${String.fromCharCode(65 + l)} titre $i',
          'artist': '${String.fromCharCode(65 + l)} artiste $i',
          'album': '${String.fromCharCode(65 + l)} album $i',
        },
  ];
  File('${data.path}/library.json').writeAsStringSync(
    jsonEncode({
      'tracks': tracks,
      'settings': {
        'prefs': {'tab': tab},
      },
    }),
  );
  final lib = LibraryService();
  await lib.init();
  return lib;
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('platine_alpha');
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '${root.path}/data',
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  for (final (tab, name) in ['Titres', 'Albums', 'Artistes'].indexed) {
    for (final size in const [Size(400, 800), Size(1280, 800)]) {
      testWidgets('$name, largeur ${size.width.toInt()} : la barre A-Z fait défiler dans les deux sens', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final lib = (await tester.runAsync(() => _library(root, tab)))!;
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<PlatineTheme>.value(value: PlatineTheme.fallback),
              Provider<PlatineAudioHandler>.value(value: PlatineAudioHandler()),
              ChangeNotifierProvider<CastService>(create: (c) => CastService(c.read<PlatineAudioHandler>())),
              Provider<UpdateService>(create: (_) => UpdateService()),
              ChangeNotifierProvider<LibraryService>.value(value: lib),
            ],
            child: const MaterialApp(home: ShelfScreen()),
          ),
        );
        await tester.pump();

        tester.takeException(); // polices Google absentes des tests

        // La colonne des lettres : 26 de large à droite, 4 en haut, 96 en bas.
        final area = tester.getRect(find.byType(AlphaScroll));
        final column = Rect.fromLTRB(area.right - 26, area.top + 4, area.right, area.bottom - 96);
        Offset letter(int i) => Offset(column.center.dx, column.top + column.height * (i + 0.5) / 26);
        final scroll = tester
            .stateList<ScrollableState>(
              find.descendant(of: find.byType(AlphaScroll), matching: find.byType(Scrollable)),
            )
            .first
            .position;

        // Glisser jusqu'à une lettre, continuer, puis revenir en arrière.
        final g = await tester.startGesture(letter(0), kind: PointerDeviceKind.touch);
        final seen = <int, double>{};
        for (final i in [for (var i = 1; i <= 20; i++) i, for (var i = 19; i >= 0; i--) i]) {
          await g.moveTo(letter(i));
          await tester.pump();
          final before = seen[i];
          if (before == null) {
            seen[i] = scroll.pixels;
          } else {
            expect(scroll.pixels, before, reason: 'lettre $i');
          }
        }
        await g.up();
        await tester.pump();
        expect(scroll.pixels, 0);
        for (var i = 3; i <= 20; i++) {
          expect(seen[i]!, greaterThan(seen[i - 1]!), reason: 'lettre $i');
        }

        // Toucher deux lettres de suite, la seconde alors que le haut n'est plus affiché.
        await tester.tapAt(letter(15));
        await tester.pump();
        expect(scroll.pixels, seen[15]);
        await tester.tapAt(letter(8));
        await tester.pump();
        expect(scroll.pixels, seen[8]);

        // Un geste de travers reste sur la barre : il ne change pas d'onglet.
        final skewed = await tester.startGesture(letter(8));
        await skewed.moveBy(const Offset(-60, 5));
        await tester.pump();
        await skewed.moveTo(letter(12) - const Offset(90, 0));
        await tester.pump();
        expect(scroll.pixels, seen[12]);
        await skewed.up();
        await tester.pump();
        expect(lib.pref<int>('tab'), tab);

        // Molette au-dessus des lettres (PC).
        final mouse = TestPointer(9, PointerDeviceKind.mouse)..hover(letter(12));
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 50)));
        await tester.pump();
        expect(scroll.pixels, seen[12]! + 50);
        tester.takeException(); // polices Google absentes des tests
      });
    }
  }
}
