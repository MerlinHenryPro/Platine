import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:platine/services/mp3_service.dart';
import 'package:platine/theme/platine_theme.dart';
import 'package:platine/ui/widgets/format_sheet.dart';
import 'package:provider/provider.dart';

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('choix du format et du débit', (tester) async {
    tester.view.physicalSize = const Size(720, 1440);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    // Aperçu en image : GOLDEN_DIR=… FONT=police.ttf flutter test … --update-goldens
    final goldens = Platform.environment['GOLDEN_DIR'];
    if (goldens != null) {
      final font = File(Platform.environment['FONT']!).readAsBytesSync();
      for (final f in ['Roboto', 'Ahem', 'FlutterTest']) {
        await (FontLoader(f)..addFont(Future.value(ByteData.sublistView(font)))).load();
      }
    }

    OutputFormat? picked;
    await tester.pumpWidget(Provider<PlatineTheme>.value(
      value: PlatineTheme.fallback,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: goldens == null ? null : PlatineTheme.fallback.toMaterial(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showModalBottomSheet<OutputFormat>(
              context: context,
              backgroundColor: const Color(0xFF2A201B),
              isScrollControlled: true,
              builder: (_) => const FormatSheet(title: 'Titre de la vidéo', initial: OutputFormat('mp3', 192)),
            ),
            child: const Text('ouvrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    tester.takeException(); // polices Google absentes des tests
    expect(find.text('Titre de la vidéo'), findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '192')).selected, isTrue);

    if (goldens != null) await expectLater(find.byType(MaterialApp), matchesGoldenFile('$goldens/format.png'));

    // FLAC n'a pas de débit ; revenir au MP3 repart en automatique.
    await tester.tap(find.text('FLAC'));
    await tester.pumpAndSettle();
    expect(find.text('Débit (kbps)'), findsNothing);
    await tester.tap(find.text('MP3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('320'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Télécharger'));
    await tester.pumpAndSettle();
    expect('$picked', 'mp3:320');
  });
}
