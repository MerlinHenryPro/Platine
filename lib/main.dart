import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:provider/provider.dart';

import 'services/audio_handler.dart';
import 'services/crash_log.dart';
import 'services/library_service.dart';
import 'services/sync_service.dart';
import 'services/update_service.dart';
import 'services/youtube_service.dart';
import 'theme/platine_theme.dart';
import 'ui/screens/settings_screen.dart';
import 'ui/screens/shelf_screen.dart';
import 'ui/screens/sync_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PlatformDispatcher.instance.onError = (error, stack) {
    CrashLog.write(error, stack);
    return false;
  };

  // Sur Windows/Linux, just_audio passe par libmpv (media_kit).
  if (Platform.isWindows || Platform.isLinux) {
    JustAudioMediaKit.ensureInitialized(windows: true, linux: true);
  }

  final theme = await PlatineTheme.load();
  final audio = await initAudio();
  final library = LibraryService();
  await library.init();
  // Synchro PC/mobile : serveur local + découverte des autres appareils.
  final sync = SyncService(library: library, audio: audio);
  await sync.init();

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  runApp(MultiProvider(
    providers: [
      Provider<PlatineTheme>.value(value: theme),
      Provider<PlatineAudioHandler>.value(value: audio),
      ChangeNotifierProvider<LibraryService>.value(value: library),
      ChangeNotifierProvider<SyncService>.value(value: sync),
      Provider<UpdateService>(create: (_) => UpdateService()),
      Provider<YoutubeService>(create: (_) => YoutubeService(), dispose: (_, yt) => yt.dispose()),
    ],
    child: PlatineApp(theme: theme),
  ));
}

class PlatineApp extends StatelessWidget {
  final PlatineTheme theme;
  const PlatineApp({super.key, required this.theme});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Platine',
      debugShowCheckedModeBanner: false,
      theme: theme.toMaterial(),
      home: const SyncNotices(child: UpdateChecker(child: ShelfScreen())),
    );
  }
}
