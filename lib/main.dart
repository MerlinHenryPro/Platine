import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'services/audio_handler.dart';
import 'services/cast/cast_service.dart';
import 'services/convert_service.dart';
import 'services/crash_log.dart';
import 'services/library_service.dart';
import 'services/playback_store.dart';
import 'services/storage_service.dart';
import 'services/sync_service.dart';
import 'services/taskbar_service.dart';
import 'services/home_widget_service.dart';
import 'services/import_service.dart';
import 'services/update_service.dart';
import 'services/youtube_service.dart';
import 'theme/platine_theme.dart';
import 'ui/screens/cast_sheet.dart';
import 'ui/screens/metadata_screen.dart';
import 'ui/screens/settings_screen.dart';
import 'ui/screens/shelf_screen.dart';
import 'ui/screens/sync_screen.dart';
import 'ui/screens/taskbar_settings.dart';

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
  // Reprend la file et le titre en cours là où ils en étaient (mise à jour, appli
  // fermée par le système…). Pas attendu : l'appli s'affiche sans délai.
  unawaited(getApplicationSupportDirectory().then((dir) => audio.restore(PlaybackStore(dir, library.trackById))));
  AppLifecycleListener(onHide: audio.saveNow, onDetach: audio.saveNow);
  // Copies du sélecteur et pochettes inutiles : rangées en arrière-plan.
  unawaited(library.tidyStorage());
  // APK de mise à jour resté dans le cache après l'installation.
  unawaited(StorageService.removeLeftoverUpdate());
  // Synchro PC/mobile : serveur local + découverte des autres appareils.
  // Une erreur ici ne doit jamais empêcher l'appli de s'afficher (écran noir).
  final sync = SyncService(library: library, audio: audio);
  try {
    await sync.init();
  } catch (e, st) {
    unawaited(CrashLog.write(e, st));
  }
  // Windows : widget de barre des tâches (programme d'arrière-plan « Platine Barre »).
  final taskbar = TaskbarService();
  unawaited(taskbar.init());
  // Android : widget d'écran d'accueil.
  HomeWidgetService(audio).start();
  // Connexion YouTube/Spotify et import de playlists (continue en arrière-plan).
  final youtube = YoutubeService();
  final importer = ImportService(youtube: youtube, library: library);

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
      // Enceintes Google Cast et DLNA.
      ChangeNotifierProvider<CastService>(create: (_) => CastService(audio)),
      ChangeNotifierProvider<TaskbarService>.value(value: taskbar),
      Provider<UpdateService>(create: (_) => UpdateService(beforeInstall: audio.saveNow)),
      Provider<YoutubeService>.value(value: youtube),
      ChangeNotifierProvider<ImportService>.value(value: importer),
      // Continue en arrière-plan quand on quitte l'écran de conversion.
      ChangeNotifierProvider<ConvertService>(create: (_) => ConvertService(library)),
    ],
    child: PlatineApp(theme: theme),
  ));
}

final _navigatorKey = GlobalKey<NavigatorState>();

class PlatineApp extends StatelessWidget {
  final PlatineTheme theme;
  const PlatineApp({super.key, required this.theme});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      // PC : Échap ou le bouton « précédent » de la souris reviennent en arrière,
      // puisqu'il n'y a ni geste de retour ni bouton système comme sur Android.
      builder: (context, child) => Listener(
        onPointerDown: (e) {
          if (e.kind == PointerDeviceKind.mouse && e.buttons & kBackMouseButton != 0) {
            _navigatorKey.currentState?.maybePop();
          }
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () => _navigatorKey.currentState?.maybePop(),
          },
          child: Focus(autofocus: true, child: child!),
        ),
      ),
      title: 'Platine',
      debugShowCheckedModeBanner: false,
      theme: theme.toMaterial(),
      home: const SyncNotices(
          child: CastNotices(child: UpdateChecker(child: FluentFlyoutPrompt(child: FileAccessPrompt(child: ShelfScreen()))))),
    );
  }
}
