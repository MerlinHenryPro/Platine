import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platine/services/library_service.dart';
import 'package:platine/services/tag_writer.dart';
import 'package:platine/theme/platine_theme.dart';
import 'package:platine/ui/screens/metadata_choice_sheet.dart';

void main() {
  testWidgets('choisir les infos d\'une proposition', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = (await tester.runAsync(PlatineTheme.load))!;
    MetadataChoice? got;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => got = await showModalBottomSheet<MetadataChoice>(
              context: context,
              isScrollControlled: true,
              backgroundColor: const Color(0xFF221A16),
              builder: (_) => MetadataChoiceSheet(
                theme: theme,
                current: const {TagField.title: 'get lucky', TagField.year: '', TagField.genre: 'Funk'},
                proposed: const {TagField.title: 'Get Lucky', TagField.year: '2013', TagField.genre: 'Funk'},
                coverUrl: 'http://localhost/x.jpg',
                hasCover: true,
                trackCount: 1,
                canWrite: true,
              ),
            ),
            child: const Text('ouvrir'),
          ),
        ),
      ),
    ));
    Future<void> open() async {
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
    }

    // Par défaut : tout, sauf la pochette déjà en place.
    await open();
    await tester.tap(find.text('Remplir le formulaire'));
    await tester.pumpAndSettle();
    expect(got!.write, isFalse);
    expect(got!.fields, {TagField.title, TagField.year, TagField.genre});

    // Un seul champ.
    await open();
    await tester.tap(find.text('Tout cocher'));
    await tester.pump();
    await tester.tap(find.text('Tout décocher'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey(TagField.year)));
    await tester.pump();
    await tester.tap(find.text('Écrire dans le fichier'));
    await tester.pumpAndSettle();
    expect(got!.write, isTrue);
    expect(got!.fields, {TagField.year});
  });

  test('champs du remplissage automatique : tous par défaut, puis ceux choisis', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final root = Directory.systemTemp.createTempSync('platine_champs');
    addTearDown(() => root.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => root.path,
    );
    final lib = LibraryService();
    await lib.init();
    expect(lib.autoFillFields, TagField.values.toSet());
    await lib.setAutoFillFields({TagField.year});
    final again = LibraryService();
    await again.init();
    expect(again.autoFillFields, {TagField.year});
  });
}
