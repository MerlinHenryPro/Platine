// Applique la configuration native nécessaire après `flutter create`.
// Usage (à la racine du projet) :
//   flutter create --platforms=android,ios,windows --org fr.platine --project-name platine .
//   dart run tool/setup_platforms.dart
//
// Android : lecture en arrière-plan, notification, écran verrouillé, boutons casque,
//           permission de lire la musique.
// iOS     : mode audio en arrière-plan.
import 'dart:io';

void main() {
  _android();
  _ios();
  _windows();
  stdout.writeln('Configuration native appliquée.');
}

void _android() {
  final manifest = File('android/app/src/main/AndroidManifest.xml');
  if (!manifest.existsSync()) {
    stdout.writeln('Android absent : lance d\'abord flutter create.');
    return;
  }
  var xml = manifest.readAsStringSync();
  if (xml.contains('com.ryanheise.audioservice.AudioService')) {
    stdout.writeln('Android déjà configuré.');
  } else {
    if (!xml.contains('xmlns:tools')) {
      xml = xml.replaceFirst('<manifest ', '<manifest xmlns:tools="http://schemas.android.com/tools" ');
    }
    const perms = '''
    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>
    <uses-permission android:name="android.permission.WAKE_LOCK"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.READ_MEDIA_AUDIO"/>
    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>
''';
    xml = xml.replaceFirstMapped(RegExp(r'<manifest[^>]*>'), (m) => '${m[0]}\n$perms');
    const service = '''
        <service android:name="com.ryanheise.audioservice.AudioService"
            android:foregroundServiceType="mediaPlayback"
            android:exported="true" tools:ignore="Instantiatable">
            <intent-filter>
                <action android:name="android.media.browse.MediaBrowserService" />
            </intent-filter>
        </service>
        <receiver android:name="com.ryanheise.audioservice.MediaButtonReceiver"
            android:exported="true" tools:ignore="Instantiatable">
            <intent-filter>
                <action android:name="android.intent.action.MEDIA_BUTTON" />
            </intent-filter>
        </receiver>
''';
    xml = xml.replaceFirst('</application>', '$service    </application>');
    manifest.writeAsStringSync(xml);
    stdout.writeln('AndroidManifest.xml modifié.');
  }

  // Synchro locale : streaming HTTP entre appareils du même Wi-Fi (pas de HTTPS en local).
  var m = manifest.readAsStringSync();
  if (!m.contains('usesCleartextTraffic')) {
    m = m.replaceFirst('<application', '<application android:usesCleartextTraffic="true"');
    manifest.writeAsStringSync(m);
    stdout.writeln('AndroidManifest.xml : trafic HTTP local autorisé.');
  }
  if (!m.contains('ACCESS_WIFI_STATE')) {
    m = m.replaceFirstMapped(RegExp(r'<manifest[^>]*>'),
        (x) => '${x[0]}\n    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>\n    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>');
    manifest.writeAsStringSync(m);
  }

  // Recherche des enceintes (Google Cast, DLNA) : recevoir les réponses multicast.
  if (!m.contains('CHANGE_WIFI_MULTICAST_STATE')) {
    m = m.replaceFirstMapped(RegExp(r'<manifest[^>]*>'),
        (x) => '${x[0]}\n    <uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE"/>');
    manifest.writeAsStringSync(m);
  }

  // Synchro en arrière-plan : petit service natif de premier plan (PlatineKeepAlive.kt)
  // qui garde Platine joignable quand l'appli est réduite. Il ne lance pas de second
  // moteur Flutter (contrairement à flutter_foreground_task, qui doublait la mémoire
  // et cassait la notification de lecture d'audio_service).
  if (!m.contains('PlatineKeepAlive')) {
    m = m.replaceFirstMapped(RegExp(r'<manifest[^>]*>'),
        (x) => '${x[0]}\n    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE"/>'
            '\n    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>');
    m = m.replaceFirst('</application>', '''        <service
            android:name=".PlatineKeepAlive"
            android:foregroundServiceType="specialUse"
            android:exported="false"
            android:stopWithTask="true">
            <property
                android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
                android:value="Synchronisation de la musique avec les autres appareils de l'utilisateur sur le Wi-Fi local"/>
        </service>
    </application>''');
    manifest.writeAsStringSync(m);
    stdout.writeln('AndroidManifest.xml : service de synchro en arrière-plan.');
  }

  // Écriture des métadonnées dans les MP3/MP4 du téléphone :
  // « Accès à tous les fichiers » (Android 11+), stockage classique avant.
  if (!m.contains('MANAGE_EXTERNAL_STORAGE')) {
    m = m.replaceFirstMapped(RegExp(r'<manifest[^>]*>'),
        (x) => '${x[0]}\n    <uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE" tools:ignore="ScopedStorage"/>'
            '\n    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="29"/>');
    if (!m.contains('requestLegacyExternalStorage')) {
      m = m.replaceFirst('<application', '<application android:requestLegacyExternalStorage="true"');
    }
    manifest.writeAsStringSync(m);
    stdout.writeln('AndroidManifest.xml : modification des fichiers audio.');
  }

  // compileSdk 37 : exigé par permission_handler_android.
  final gradle = File('android/app/build.gradle.kts');
  if (gradle.existsSync()) {
    final g = gradle.readAsStringSync();
    if (g.contains('compileSdk = flutter.compileSdkVersion')) {
      gradle.writeAsStringSync(
          g.replaceFirst('compileSdk = flutter.compileSdkVersion', 'compileSdk = 37'));
      stdout.writeln('build.gradle.kts : compileSdk = 37.');
    }
  }

  // MainActivity : étend AudioServiceActivity (lecture en arrière-plan) et expose
  // le canal « platine/installer » qui ouvre l'installeur Android pour la mise à jour.
  final kt = Directory('android/app/src/main/kotlin')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('MainActivity.kt'))
      .firstOrNull;
  if (kt != null) {
    final pkg = RegExp(r'^package\s+([\w.]+)', multiLine: true).firstMatch(kt.readAsStringSync())!.group(1)!;
    kt.writeAsStringSync('''package $pkg

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import android.provider.Settings
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Widget d'écran d'accueil : Platine lui envoie ce qui joue, il renvoie ses boutons.
        val widget = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "platine/widget")
        PlatineWidget.channel = widget
        widget.setMethodCallHandler { call, result ->
            if (call.method == "update") {
                @Suppress("UNCHECKED_CAST")
                PlatineWidget.save(applicationContext, call.arguments as Map<String, Any?>)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        // Journal du dernier plantage, affiché dans Réglages pour pouvoir l'envoyer.
        // Installé une seule fois : le moteur (partagé avec le service audio) est
        // reconfiguré à chaque réouverture de l'écran, les gestionnaires s'empileraient.
        if (!crashHandlerInstalled) {
            crashHandlerInstalled = true
            val files = applicationContext.filesDir
            val previous = Thread.getDefaultUncaughtExceptionHandler()
            Thread.setDefaultUncaughtExceptionHandler { thread, error ->
                try {
                    File(files, "crash.txt").writeText(
                        java.util.Date().toString() + " [" + thread.name + "]\\n" + android.util.Log.getStackTraceString(error))
                } catch (_: Throwable) {}
                previous?.uncaughtException(thread, error)
            }
        }
        // Ouvrir un dossier dans l'explorateur de fichiers du téléphone.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "platine/files")
            .setMethodCallHandler { call, result ->
                if (call.method != "openFolder") {
                    result.notImplemented()
                } else if (openFolder(call.argument<String>("path")!!)) {
                    result.success(null)
                } else {
                    result.error("FILES", "Aucun explorateur de fichiers", null)
                }
            }
        // Synchro en arrière-plan : service natif léger (PlatineKeepAlive).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "platine/keepalive")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> result.success(PlatineKeepAlive.start(applicationContext))
                    "stop" -> {
                        PlatineKeepAlive.stop(applicationContext)
                        result.success(null)
                    }
                    // Enceintes du réseau : recherche, puis diffusion écran éteint.
                    "holdDiscovery" -> {
                        PlatineCastLocks.discovery(applicationContext, call.arguments == true)
                        result.success(null)
                    }
                    "holdCast" -> {
                        PlatineCastLocks.cast(applicationContext, call.arguments == true)
                        result.success(null)
                    }
                    "batteryOptimized" -> {
                        val pm = getSystemService(android.os.PowerManager::class.java)
                        result.success(!pm.isIgnoringBatteryOptimizations(packageName))
                    }
                    "openBatterySettings" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                Uri.parse("package:\$packageName")))
                        } catch (_: Throwable) {
                            try { startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)) } catch (_: Throwable) {}
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "platine/installer")
            .setMethodCallHandler { call, result ->
                if (call.method != "installApk") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !packageManager.canRequestPackageInstalls()) {
                        // Autorisation « sources inconnues » à donner une fois pour Platine.
                        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:\$packageName")))
                        result.error("PERMISSION",
                            "Autorise Platine à installer des applis, puis relance l'installation.", null)
                        return@setMethodCallHandler
                    }
                    val file = File(call.argument<String>("path")!!)
                    val uri = FileProvider.getUriForFile(this, "\$packageName.platine.fileprovider", file)
                    val intent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(intent)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("INSTALL", e.message, null)
                }
            }

        // Décodage audio par le téléphone, pour convertir les téléchargements en MP3.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "platine/pcm")
            .setMethodCallHandler { call, result -> PlatinePcm.handle(call, result) }

        // yt-dlp embarqué (youtubedl-android) : téléchargement YouTube fiable sur Android.
        val ytdlp = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "platine/ytdlp")
        ytdlp.setMethodCallHandler { call, result ->
            val main = Handler(Looper.getMainLooper())
            when (call.method) {
                "download" -> Thread {
                    try {
                        ensureYtDlp()
                        ensureFreshYtDlp()
                        val id = call.argument<String>("id")!!
                        val url = call.argument<String>("url")!!
                        val cookies = call.argument<String>("cookies")
                        val dir = File(call.argument<String>("dir")!!).apply { mkdirs() }
                        // YouTube refuse régulièrement certains « clients » (403, contrôle anti-robot) :
                        // on essaie le choix par défaut de yt-dlp puis plusieurs clients alternatifs.
                        // Avec un compte (Premium), YouTube Music peut fournir l'audio 256 kbps : essayé en premier.
                        val attempts = mutableListOf<Pair<String, String?>>()
                        if (cookies != null) attempts.add(Pair("https://music.youtube.com/watch?v=" + id, null))
                        for (c in listOf<String?>(null, "android_vr", "tv_simply", "web_safari", "ios", "mweb")) attempts.add(Pair(url, c))
                        var lastError: Throwable? = null
                        var file: File? = null
                        for ((target, client) in attempts) {
                            try {
                                val request = YoutubeDLRequest(target)
                                request.addOption("-f", "bestaudio[ext=m4a]/bestaudio/best")
                                request.addOption("--no-playlist")
                                request.addOption("--no-part")
                                request.addOption("-o", dir.absolutePath + "/%(id)s.%(ext)s")
                                if (cookies != null) request.addOption("--cookies", cookies)
                                if (client != null) request.addOption("--extractor-args", "youtube:player_client=" + client)
                                YoutubeDL.execute(request, "platine-\$id-" + (client ?: "default")) { progress, _, _ ->
                                    main.post {
                                        ytdlp.invokeMethod("progress", mapOf("id" to id, "progress" to progress.toDouble()))
                                    }
                                }
                                file = dir.listFiles()
                                    ?.filter { it.name.startsWith("\$id.") && !it.name.endsWith(".part") && it.length() > 0 }
                                    ?.maxByOrNull { it.lastModified() }
                                if (file != null) break
                            } catch (e: Throwable) {
                                lastError = e
                            }
                        }
                        val found = file
                        val err = lastError
                        main.post {
                            if (found != null) result.success(found.absolutePath)
                            else result.error("YTDLP",
                                err?.message?.lines()?.lastOrNull { it.startsWith("ERROR") } ?: err?.message
                                    ?: "Fichier introuvable après le téléchargement.", null)
                        }
                    } catch (e: Throwable) {
                        val msg = e.message?.lines()?.lastOrNull { it.startsWith("ERROR") } ?: e.message
                        main.post { result.error("YTDLP", msg, null) }
                    }
                }.start()
                // Liste d'une playlist ou des playlists du compte (yt-dlp --flat-playlist -J).
                "flat" -> Thread {
                    try {
                        ensureYtDlp()
                        ensureFreshYtDlp()
                        val request = YoutubeDLRequest(call.argument<String>("url")!!)
                        request.addOption("--flat-playlist")
                        request.addOption("-J")
                        request.addOption("--no-warnings")
                        call.argument<String>("cookies")?.let { request.addOption("--cookies", it) }
                        val response = YoutubeDL.execute(request, "platine-flat-" + System.nanoTime()) { _, _, _ -> }
                        val out = response.out
                        main.post { result.success(out) }
                    } catch (e: Throwable) {
                        val msg = e.message?.lines()?.lastOrNull { it.startsWith("ERROR") } ?: e.message
                        main.post { result.error("YTDLP", msg, null) }
                    }
                }.start()
                "cookies" -> {
                    val cm = android.webkit.CookieManager.getInstance()
                    cm.flush()
                    result.success(cm.getCookie("https://www.youtube.com"))
                }
                "clearCookies" -> {
                    android.webkit.CookieManager.getInstance().removeAllCookies { result.success(null) }
                }
                "update" -> Thread {
                    try {
                        ensureYtDlp()
                        val status = YoutubeDL.updateYoutubeDL(applicationContext, YoutubeDL.UpdateChannel.NIGHTLY)
                        getSharedPreferences("platine", MODE_PRIVATE).edit().putLong("ytdlpUpdated", System.currentTimeMillis()).apply()
                        main.post {
                            result.success(
                                if (status == YoutubeDL.UpdateStatus.DONE) "yt-dlp mis à jour."
                                else "yt-dlp est déjà à jour."
                            )
                        }
                    } catch (e: Throwable) {
                        main.post { result.error("YTDLP", e.message, null) }
                    }
                }.start()
                else -> result.notImplemented()
            }
        }
    }

    // « Mes fichiers » de Samsung a sa propre commande ; ailleurs, c'est l'appli
    // Fichiers d'Android qui sait ouvrir un dossier du stockage partagé.
    private fun openFolder(path: String): Boolean {
        val attempts = mutableListOf(
            Intent("samsung.myfiles.intent.action.LAUNCH_MY_FILES")
                .putExtra("samsung.myfiles.intent.extra.START_PATH", path))
        // /storage/emulated/0/Music -> primary:Music ; /storage/1234-ABCD/Music -> 1234-ABCD:Music
        val parts = path.removePrefix("/storage/").split("/")
        val primary = parts[0] == "emulated"
        val volume = if (primary) "primary" else parts[0]
        val inside = parts.drop(if (primary) 2 else 1).joinToString("/")
        val uri = android.provider.DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents", volume + ":" + inside)
        attempts.add(Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, android.provider.DocumentsContract.Document.MIME_TYPE_DIR)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        for (intent in attempts) {
            try {
                startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Exception) {
                // Pas d'appli pour cette commande : on essaie la suivante.
            }
        }
        return false
    }

    private var ytdlpReady = false

    companion object {
        private var crashHandlerInstalled = false
    }

    // yt-dlp embarqué vieillit vite face à YouTube : mise à jour (nightly) au plus une fois par jour.
    private fun ensureFreshYtDlp() {
        val prefs = getSharedPreferences("platine", MODE_PRIVATE)
        val last = prefs.getLong("ytdlpUpdated", 0)
        if (System.currentTimeMillis() - last < 24L * 3600 * 1000) return
        try {
            YoutubeDL.updateYoutubeDL(applicationContext, YoutubeDL.UpdateChannel.NIGHTLY)
            prefs.edit().putLong("ytdlpUpdated", System.currentTimeMillis()).apply()
        } catch (_: Throwable) {
            // Pas de réseau vers GitHub : on garde la version actuelle.
        }
    }

    @Synchronized
    private fun ensureYtDlp() {
        if (!ytdlpReady) {
            YoutubeDL.init(applicationContext)
            ytdlpReady = true
        }
    }
}
''');
    stdout.writeln('MainActivity.kt écrit.');
    File('${kt.parent.path}/PlatineWidget.kt').writeAsStringSync(_widgetKotlin.replaceAll('__PKG__', pkg));
    File('${kt.parent.path}/PlatineKeepAlive.kt').writeAsStringSync(_keepAliveKotlin.replaceAll('__PKG__', pkg));
    File('${kt.parent.path}/PlatinePcm.kt').writeAsStringSync(_pcmKotlin.replaceAll('__PKG__', pkg));
    _androidWidget(manifest, pkg);
  }

  // FileProvider pour partager l'APK téléchargé avec l'installeur.
  final xmlDir = Directory('android/app/src/main/res/xml')..createSync(recursive: true);
  File('${xmlDir.path}/platine_paths.xml').writeAsStringSync(
      '<?xml version="1.0" encoding="utf-8"?>\n<paths>\n    <cache-path name="cache" path="." />\n</paths>\n');
  var mf = manifest.readAsStringSync();
  if (!mf.contains('extractNativeLibs')) {
    mf = mf.replaceFirst('<application', '<application android:extractNativeLibs="true"');
  }
  if (!mf.contains('platine.fileprovider')) {
    mf = mf.replaceFirst('</application>', '''        <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="\${applicationId}.platine.fileprovider"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/platine_paths" />
        </provider>
    </application>''');
    manifest.writeAsStringSync(mf);
    stdout.writeln('AndroidManifest.xml : FileProvider ajouté.');
  }

  // R8 ne doit pas toucher à youtubedl-android (réflexion, extraction de Python).
  File('android/app/proguard-rules.pro').writeAsStringSync('''
-keep class com.yausername.** { *; }
-keep class org.apache.commons.compress.archivers.zip.** { *; }
-keep class com.fasterxml.jackson.** { *; }
-dontwarn com.fasterxml.jackson.**
-dontwarn org.apache.commons.**
''');

  // androidx.core pour FileProvider.
  if (gradle.existsSync()) {
    final g = gradle.readAsStringSync();
    if (!g.contains('androidx.core:core')) {
      gradle.writeAsStringSync('''$g
dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    // yt-dlp + Python embarqués (même bibliothèque que l'appli Seal)
    implementation("io.github.junkfood02.youtubedl-android:library:0.18.1")
}

android {
    // On ne livre que l'ARM 64 bits (tous les téléphones récents) : APK bien plus léger.
    defaultConfig { ndk { abiFilters += listOf("arm64-v8a") } }
    // youtubedl-android exécute Python depuis les bibliothèques natives extraites.
    // abiFilters ne suffit pas pour les bibliothèques des dépendances : sans ces
    // exclusions, l'APK embarquait aussi Python pour x86_64 et ARM 32 bits (~27 Mo inutiles).
    packaging {
        jniLibs {
            useLegacyPackaging = true
            excludes += listOf("lib/x86_64/**", "lib/x86/**", "lib/armeabi-v7a/**", "lib/armeabi/**")
        }
    }
}
''');
    }
  }
  _trimPythonHook(gradle);
}

/// Python de yt-dlp allégé (tool/trim_python.py) juste après la fusion des bibliothèques
/// natives : ~2 Mo de moins à télécharger, ~9 Mo de moins une fois installé.
/// Sans python3 sur la machine de build, l'archive reste telle quelle.
void _trimPythonHook(File gradle) {
  if (!gradle.existsSync()) return;
  final g = gradle.readAsStringSync();
  if (g.contains('trim_python.py')) return;
  gradle.writeAsStringSync('''$g
val platineTrimScript = rootProject.projectDir.parentFile.resolve("tool/trim_python.py").absolutePath
tasks.matching { it.name.startsWith("merge") && it.name.endsWith("NativeLibs") }.configureEach {
    doLast {
        outputs.files.asFileTree.matching { include("**/libpython.zip.so") }.files.forEach { lib ->
            try {
                val p = ProcessBuilder("python3", platineTrimScript, lib.absolutePath).inheritIO().start()
                if (p.waitFor() != 0) logger.warn("trim_python.py a échoué : Python non allégé.")
            } catch (e: Exception) {
                logger.warn("python3 introuvable : Python non allégé (" + e.message + ")")
            }
        }
    }
}
''');
  stdout.writeln('build.gradle.kts : Python de yt-dlp allégé au build.');
}

/// Windows : audio_service_win compile avec /await (coroutines « experimental ») que
/// les derniers Visual Studio refusent sans cette définition. L'encodeur MP3 (flutter_lame)
/// demande une version de CMake que CMake 4 n'accepte plus sans CMAKE_POLICY_VERSION_MINIMUM.
void _windows() {
  final cmake = File('windows/CMakeLists.txt');
  if (!cmake.existsSync()) return;
  var s = cmake.readAsStringSync();
  if (s.contains('_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS')) return;
  s = s.replaceFirstMapped(RegExp(r'project\([^)]*\)'),
      (m) => '${m[0]}\nset(CMAKE_POLICY_VERSION_MINIMUM 3.5)'
          '\nadd_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)');
  cmake.writeAsStringSync(s);
  stdout.writeln('windows/CMakeLists.txt : coroutines expérimentales autorisées.');
}

void _ios() {
  final plist = File('ios/Runner/Info.plist');
  if (!plist.existsSync()) return;
  var s = plist.readAsStringSync();
  if (s.contains('UIBackgroundModes')) return;
  s = s.replaceFirst(RegExp(r'<dict>'), '''<dict>
	<key>UIBackgroundModes</key>
	<array>
		<string>audio</string>
	</array>
	<key>NSLocalNetworkUsageDescription</key>
	<string>Platine échange ta musique avec tes autres appareils sur le Wi-Fi.</string>
	<key>NSAppleMusicUsageDescription</key>
	<string>Platine lit ta musique locale.</string>''');
  plist.writeAsStringSync(s);
  stdout.writeln('Info.plist modifié.');
}

/// Widget d'écran d'accueil Android : mise en page, dessins, déclaration dans le manifeste.
void _androidWidget(File manifest, String pkg) {
  const res = 'android/app/src/main/res';
  void write(String path, String content) {
    final f = File('$res/$path');
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(content);
  }

  write('xml/platine_widget_info.xml', '''<?xml version="1.0" encoding="utf-8"?>
<appwidget-provider xmlns:android="http://schemas.android.com/apk/res/android"
    android:minWidth="250dp"
    android:minHeight="100dp"
    android:minResizeWidth="180dp"
    android:minResizeHeight="40dp"
    android:targetCellWidth="4"
    android:targetCellHeight="2"
    android:updatePeriodMillis="0"
    android:initialLayout="@layout/platine_widget"
    android:previewLayout="@layout/platine_widget"
    android:resizeMode="horizontal|vertical"
    android:widgetCategory="home_screen|keyguard" />
''');

  // Grand format : pochette à gauche, titre, progression et boutons en dessous.
  // La pochette floutée sert de fond (les deux formats partagent les mêmes identifiants).
  write('layout/platine_widget.xml', '''<?xml version="1.0" encoding="utf-8"?>
<FrameLayout xmlns:android="http://schemas.android.com/apk/res/android"
    android:id="@+id/platine_widget_root"
    android:layout_width="match_parent"
    android:layout_height="match_parent"
    android:background="@drawable/platine_widget_bg">
$_widgetBackdrop
    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="match_parent"
        android:gravity="center_vertical"
        android:orientation="horizontal"
        android:padding="12dp">

        <ImageView
            android:id="@+id/platine_widget_cover"
            android:layout_width="76dp"
            android:layout_height="76dp"
            android:scaleType="centerCrop"
            android:src="@drawable/platine_widget_cover" />

        <LinearLayout
            android:layout_width="0dp"
            android:layout_height="wrap_content"
            android:layout_marginStart="14dp"
            android:layout_weight="1"
            android:orientation="vertical">
$_widgetTexts
            <ProgressBar
                android:id="@+id/platine_widget_progress"
                style="?android:attr/progressBarStyleHorizontal"
                android:layout_width="match_parent"
                android:layout_height="4dp"
                android:layout_marginTop="8dp"
                android:max="1000"
                android:progress="0"
                android:progressDrawable="@drawable/platine_widget_progress" />

            <LinearLayout
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:layout_marginTop="6dp"
                android:gravity="center"
                android:orientation="horizontal">
${_widgetButtons(40, 44, 14)}
            </LinearLayout>
        </LinearLayout>
    </LinearLayout>
</FrameLayout>
''');

  // Format fin (une rangée) : les boutons passent à droite, la progression
  // devient un liseré tout en bas du widget.
  write('layout/platine_widget_slim.xml', '''<?xml version="1.0" encoding="utf-8"?>
<FrameLayout xmlns:android="http://schemas.android.com/apk/res/android"
    android:id="@+id/platine_widget_root"
    android:layout_width="match_parent"
    android:layout_height="match_parent"
    android:background="@drawable/platine_widget_bg">
$_widgetBackdrop
    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="match_parent"
        android:gravity="center_vertical"
        android:orientation="horizontal"
        android:paddingStart="8dp"
        android:paddingEnd="6dp"
        android:paddingTop="6dp"
        android:paddingBottom="8dp">

        <ImageView
            android:id="@+id/platine_widget_cover"
            android:layout_width="44dp"
            android:layout_height="44dp"
            android:scaleType="centerCrop"
            android:src="@drawable/platine_widget_cover" />

        <LinearLayout
            android:layout_width="0dp"
            android:layout_height="wrap_content"
            android:layout_marginStart="10dp"
            android:layout_marginEnd="4dp"
            android:layout_weight="1"
            android:orientation="vertical">
$_widgetTexts
        </LinearLayout>
${_widgetButtons(36, 40, 2)}
    </LinearLayout>

    <ProgressBar
        android:id="@+id/platine_widget_progress"
        style="?android:attr/progressBarStyleHorizontal"
        android:layout_width="match_parent"
        android:layout_height="3dp"
        android:layout_gravity="bottom"
        android:layout_marginStart="14dp"
        android:layout_marginEnd="14dp"
        android:layout_marginBottom="3dp"
        android:max="1000"
        android:progress="0"
        android:progressDrawable="@drawable/platine_widget_progress" />
</FrameLayout>
''');

  write('drawable/platine_widget_bg.xml', '''<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">
    <gradient android:angle="270" android:startColor="#F22A201B" android:endColor="#F21C1512" />
    <corners android:radius="24dp" />
    <stroke android:width="1dp" android:color="#664A3B32" />
</shape>
''');
  // Forme arrondie qui découpe la pochette floutée du fond (Android 12+).
  write('drawable/platine_widget_mask.xml', '''<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">
    <solid android:color="#00000000" />
    <corners android:radius="24dp" />
</shape>
''');
  write('drawable/platine_widget_play_bg.xml', '''<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="oval">
    <solid android:color="#E8A85C" />
</shape>
''');
  write('drawable/platine_widget_progress.xml', '''<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:id="@android:id/background">
        <shape><corners android:radius="2dp" /><solid android:color="#4A3B32" /></shape>
    </item>
    <item android:id="@android:id/progress">
        <clip><shape><corners android:radius="2dp" /><solid android:color="#E8A85C" /></shape></clip>
    </item>
</layer-list>
''');
  // Pas de pochette : un petit vinyle à étiquette ambrée.
  write('drawable/platine_widget_cover.xml', '''<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item><shape android:shape="rectangle"><corners android:radius="12dp" /><solid android:color="#3A2A20" /></shape></item>
    <item android:bottom="8dp" android:left="8dp" android:right="8dp" android:top="8dp">
        <shape android:shape="oval"><solid android:color="#121012" /><stroke android:width="1dp" android:color="#2E2622" /></shape>
    </item>
    <item android:bottom="20dp" android:left="20dp" android:right="20dp" android:top="20dp">
        <shape android:shape="oval"><stroke android:width="1dp" android:color="#2E2622" /></shape>
    </item>
    <item android:bottom="30dp" android:left="30dp" android:right="30dp" android:top="30dp">
        <shape android:shape="oval"><solid android:color="#E8A85C" /></shape>
    </item>
</layer-list>
''');
  String icon(String path, String color) => '''<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24">
    <path android:fillColor="$color" android:pathData="$path" />
</vector>
''';
  write('drawable/platine_ic_prev.xml', icon('M6,6h2v12H6zM9.5,12l8.5,6V6z', '#F3E9DC'));
  write('drawable/platine_ic_next.xml', icon('M6,18l8.5,-6L6,6v12zM16,6v12h2V6h-2z', '#F3E9DC'));
  write('drawable/platine_ic_play.xml', icon('M8,5v14l11,-7z', '#1C1512'));
  write('drawable/platine_ic_pause.xml', icon('M6,19h4V5H6v14zM14,5v14h4V5h-4z', '#1C1512'));

  var m = manifest.readAsStringSync();
  if (!m.contains('PlatineWidget')) {
    m = m.replaceFirst('</application>', '''        <receiver android:name="$pkg.PlatineWidget" android:exported="false" android:label="Platine">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />
            </intent-filter>
            <meta-data android:name="android.appwidget.provider" android:resource="@xml/platine_widget_info" />
        </receiver>
    </application>''');
    manifest.writeAsStringSync(m);
    stdout.writeln("AndroidManifest.xml : widget d'écran d'accueil.");
  }
}

/// Fond du widget : la pochette floutée (couleurs seulement) sous un voile sombre.
const _widgetBackdrop = '''
    <ImageView
        android:id="@+id/platine_widget_bg"
        android:layout_width="match_parent"
        android:layout_height="match_parent"
        android:background="@drawable/platine_widget_mask"
        android:clipToOutline="true"
        android:importantForAccessibility="no"
        android:scaleType="centerCrop" />
''';

const _widgetTexts = '''
            <TextView
                android:id="@+id/platine_widget_title"
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:ellipsize="end"
                android:fontFamily="sans-serif-medium"
                android:shadowColor="#99000000"
                android:shadowRadius="3"
                android:singleLine="true"
                android:text="Platine"
                android:textColor="#F3E9DC"
                android:textSize="15sp" />

            <TextView
                android:id="@+id/platine_widget_artist"
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:ellipsize="end"
                android:shadowColor="#99000000"
                android:shadowRadius="3"
                android:singleLine="true"
                android:text="Rien en lecture"
                android:textColor="#E6D5BC"
                android:textSize="13sp" />
''';

String _widgetButtons(int small, int big, int gap) => '''
            <ImageButton
                android:id="@+id/platine_widget_prev"
                android:layout_width="${small}dp"
                android:layout_height="${small}dp"
                android:background="@android:color/transparent"
                android:contentDescription="Précédent"
                android:src="@drawable/platine_ic_prev" />

            <ImageButton
                android:id="@+id/platine_widget_play"
                android:layout_width="${big}dp"
                android:layout_height="${big}dp"
                android:layout_marginStart="${gap}dp"
                android:layout_marginEnd="${gap}dp"
                android:background="@drawable/platine_widget_play_bg"
                android:contentDescription="Lecture"
                android:src="@drawable/platine_ic_play" />

            <ImageButton
                android:id="@+id/platine_widget_next"
                android:layout_width="${small}dp"
                android:layout_height="${small}dp"
                android:background="@android:color/transparent"
                android:contentDescription="Suivant"
                android:src="@drawable/platine_ic_next" />
''';

/// Le widget natif (AppWidgetProvider). Les boutons passent par le canal « platine/widget »
/// tant que Platine tourne ; sinon, un appui ouvre l'appli.
const _widgetKotlin = r'''package __PKG__

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.widget.RemoteViews
import io.flutter.plugin.common.MethodChannel
import java.io.File

class PlatineWidget : AppWidgetProvider() {
    companion object {
        /** Canal vers Platine ; null si l'appli ne tourne pas. */
        var channel: MethodChannel? = null

        private const val PREFS = "platine_widget"
        private const val ACTION_PLAY = "fr.platine.widget.PLAY_PAUSE"
        private const val ACTION_NEXT = "fr.platine.widget.NEXT"
        private const val ACTION_PREV = "fr.platine.widget.PREVIOUS"

        private var coverPath: String? = null
        private var coverBitmap: Bitmap? = null
        private var backdropPath: String? = null
        private var backdropBitmap: Bitmap? = null

        /** En dessous de cette hauteur (dp), le format fin : boutons à droite. */
        private const val SLIM_MAX_HEIGHT = 100

        fun save(context: Context, data: Map<String, Any?>) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString("title", data["title"] as? String ?: "")
                .putString("artist", data["artist"] as? String ?: "")
                .putString("cover", data["cover"] as? String)
                .putBoolean("playing", data["playing"] as? Boolean ?: false)
                .putBoolean("hasItem", data["hasItem"] as? Boolean ?: false)
                .putLong("position", (data["position"] as? Number)?.toLong() ?: 0L)
                .putLong("duration", (data["duration"] as? Number)?.toLong() ?: 0L)
                .putLong("at", System.currentTimeMillis())
                .apply()
            refresh(context)
        }

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, PlatineWidget::class.java))
            if (ids.isEmpty()) return
            for (id in ids) manager.updateAppWidget(id, views(context, manager, id))
        }

        /**
         * Android 12+ : les deux formats, le lanceur choisit selon la taille réelle.
         * Avant : on lit la hauteur actuelle du widget.
         */
        fun views(context: Context, manager: AppWidgetManager, id: Int): RemoteViews {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                return RemoteViews(mapOf(
                    SizeF(110f, 40f) to build(context, R.layout.platine_widget_slim),
                    SizeF(110f, SLIM_MAX_HEIGHT.toFloat()) to build(context, R.layout.platine_widget),
                ))
            }
            val options: Bundle = manager.getAppWidgetOptions(id)
            val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 110)
            return build(context, if (height in 1 until SLIM_MAX_HEIGHT) R.layout.platine_widget_slim else R.layout.platine_widget)
        }

        private fun build(context: Context, layout: Int): RemoteViews {
            val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val alive = channel != null
            val hasItem = p.getBoolean("hasItem", false)
            val playing = alive && p.getBoolean("playing", false)
            val views = RemoteViews(context.packageName, layout)

            val title = p.getString("title", "") ?: ""
            val artist = p.getString("artist", "") ?: ""
            views.setTextViewText(R.id.platine_widget_title, if (hasItem && title.isNotEmpty()) title else "Platine")
            views.setTextViewText(R.id.platine_widget_artist,
                if (hasItem) artist.ifEmpty { "Artiste inconnu" } else "Touchez pour choisir un disque")

            val coverFile = p.getString("cover", null)
            val cover = loadCover(coverFile)
            if (cover != null) views.setImageViewBitmap(R.id.platine_widget_cover, cover)
            else views.setImageViewResource(R.id.platine_widget_cover, R.drawable.platine_widget_cover)
            val backdrop = if (cover != null) loadBackdrop(coverFile) else null
            if (backdrop != null) views.setImageViewBitmap(R.id.platine_widget_bg, backdrop)
            else views.setImageViewResource(R.id.platine_widget_bg, android.R.color.transparent)

            val duration = p.getLong("duration", 0L)
            var position = p.getLong("position", 0L)
            if (playing) position += System.currentTimeMillis() - p.getLong("at", System.currentTimeMillis())
            val progress = if (duration > 0) ((position.coerceIn(0L, duration) * 1000L) / duration).toInt() else 0
            views.setProgressBar(R.id.platine_widget_progress, 1000, progress, false)

            views.setImageViewResource(R.id.platine_widget_play,
                if (playing) R.drawable.platine_ic_pause else R.drawable.platine_ic_play)
            views.setContentDescription(R.id.platine_widget_play, if (playing) "Pause" else "Lecture")

            val open = openApp(context)
            if (alive || open == null) {
                views.setOnClickPendingIntent(R.id.platine_widget_play, action(context, ACTION_PLAY, 1))
                views.setOnClickPendingIntent(R.id.platine_widget_next, action(context, ACTION_NEXT, 2))
                views.setOnClickPendingIntent(R.id.platine_widget_prev, action(context, ACTION_PREV, 3))
            } else {
                // Platine fermé : les boutons ouvrent l'appli.
                views.setOnClickPendingIntent(R.id.platine_widget_play, open)
                views.setOnClickPendingIntent(R.id.platine_widget_next, open)
                views.setOnClickPendingIntent(R.id.platine_widget_prev, open)
            }
            open?.let { views.setOnClickPendingIntent(R.id.platine_widget_root, it) }
            return views
        }

        private fun action(context: Context, action: String, code: Int): PendingIntent {
            val intent = Intent(context, PlatineWidget::class.java).setAction(action)
            return PendingIntent.getBroadcast(context, code, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }

        private fun launchIntent(context: Context): Intent? =
            context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
            }

        private fun openApp(context: Context): PendingIntent? {
            val intent = launchIntent(context) ?: return null
            return PendingIntent.getActivity(context, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }

        /** Pochette réduite (le widget a une limite de mémoire) et arrondie. */
        private fun loadCover(path: String?): Bitmap? {
            if (path == null) return null
            if (path == coverPath && coverBitmap != null) return coverBitmap
            return try {
                val file = File(path)
                if (!file.exists()) return null
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, bounds)
                var sample = 1
                while (bounds.outWidth / (sample * 2) >= 240 && bounds.outHeight / (sample * 2) >= 240) sample *= 2
                val raw = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
                    ?: return null
                val size = minOf(raw.width, raw.height, 240)
                val square = Bitmap.createScaledBitmap(
                    Bitmap.createBitmap(raw, (raw.width - minOf(raw.width, raw.height)) / 2,
                        (raw.height - minOf(raw.width, raw.height)) / 2,
                        minOf(raw.width, raw.height), minOf(raw.width, raw.height)),
                    size, size, true)
                val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = BitmapShader(square, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
                }
                val radius = size * 0.12f
                Canvas(out).drawRoundRect(RectF(0f, 0f, size.toFloat(), size.toFloat()), radius, radius, paint)
                coverPath = path
                coverBitmap = out
                out
            } catch (_: Throwable) {
                null
            }
        }

        /**
         * Fond : le centre de la pochette, réduit à quelques pixels puis agrandi
         * (flou, il n'en reste que les couleurs) et assombri pour lire le texte.
         */
        private fun loadBackdrop(path: String?): Bitmap? {
            if (path == null) return null
            if (path == backdropPath && backdropBitmap != null) return backdropBitmap
            return try {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, bounds)
                var sample = 1
                while (bounds.outWidth / (sample * 2) >= 64 && bounds.outHeight / (sample * 2) >= 64) sample *= 2
                val raw = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
                    ?: return null
                // Zoom : on ne garde que le centre (60 %).
                val side = (minOf(raw.width, raw.height) * 0.6f).toInt().coerceAtLeast(1)
                val center = Bitmap.createBitmap(raw, (raw.width - side) / 2, (raw.height - side) / 2, side, side)
                val tiny = Bitmap.createScaledBitmap(center, 6, 6, true)
                val soft = Bitmap.createScaledBitmap(Bitmap.createScaledBitmap(tiny, 24, 24, true), 160, 160, true)
                val out = soft.copy(Bitmap.Config.ARGB_8888, true)
                Canvas(out).drawColor(0x8C140E0B.toInt())
                backdropPath = path
                backdropBitmap = out
                out
            } catch (_: Throwable) {
                null
            }
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, views(context, manager, id))
    }

    /** Widget redimensionné : on change de format si besoin. */
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        manager.updateAppWidget(id, views(context, manager, id))
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        val method = when (intent.action) {
            ACTION_PLAY -> "playPause"
            ACTION_NEXT -> "next"
            ACTION_PREV -> "previous"
            else -> return
        }
        val ch = channel
        if (ch != null) {
            ch.invokeMethod(method, null)
        } else {
            // Platine a été fermé depuis le dernier affichage : on l'ouvre (si Android le permet)
            // et les boutons ouvriront désormais l'appli directement.
            refresh(context)
            try {
                launchIntent(context)?.let { context.startActivity(it) }
            } catch (_: Throwable) {}
        }
    }
}
''';

/// Service de premier plan de la synchro : une notification discrète qui garde le
/// processus (et donc le serveur de synchro de l'isolate principal) en vie.
const _keepAliveKotlin = r'''package __PKG__

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/** Garde le Wi-Fi utilisable pendant la recherche d'enceintes et pendant une diffusion. */
object PlatineCastLocks {
    private var multicast: WifiManager.MulticastLock? = null
    private var wifi: WifiManager.WifiLock? = null
    private var cpu: PowerManager.WakeLock? = null

    private fun manager(context: Context) = context.getSystemService(Context.WIFI_SERVICE) as WifiManager

    /** Sans ce verrou, Android jette les réponses envoyées à tout le réseau. */
    fun discovery(context: Context, on: Boolean) {
        try {
            val lock = multicast ?: manager(context).createMulticastLock("platine:cast").also {
                it.setReferenceCounted(false)
                multicast = it
            }
            if (on) lock.acquire() else lock.release()
        } catch (_: Throwable) {}
    }

    /** L'enceinte lit le fichier sur le téléphone : le Wi-Fi ne doit pas s'endormir. */
    fun cast(context: Context, on: Boolean) {
        try {
            @Suppress("DEPRECATION")
            val w = wifi ?: manager(context).createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "platine:cast").also {
                it.setReferenceCounted(false)
                wifi = it
            }
            if (on) w.acquire() else w.release()
        } catch (_: Throwable) {}
        try {
            val c = cpu ?: context.getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "platine:cast").also {
                    it.setReferenceCounted(false)
                    cpu = it
                }
            if (on) c.acquire() else c.release()
        } catch (_: Throwable) {}
    }
}

class PlatineKeepAlive : Service() {
    companion object {
        private const val CHANNEL = "fr.platine.sync"
        private const val ID = 4732

        /** Démarre le service ; false si Android le refuse (appli pas au premier plan…). */
        fun start(context: Context): Boolean = try {
            ContextCompat.startForegroundService(context, Intent(context, PlatineKeepAlive::class.java))
            true
        } catch (_: Throwable) {
            false
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, PlatineKeepAlive::class.java))
        }
    }

    private var wifiLock: WifiManager.WifiLock? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val nm = getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                nm.createNotificationChannel(
                    NotificationChannel(CHANNEL, "Synchro Platine", NotificationManager.IMPORTANCE_MIN).apply {
                        description = "Garde Platine joignable par tes autres appareils."
                        setShowBadge(false)
                    })
            }
            val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
                PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            }
            val notification = NotificationCompat.Builder(this, CHANNEL)
                .setSmallIcon(applicationInfo.icon)
                .setContentTitle("Platine : synchro active")
                .setContentText("Tes autres appareils peuvent t'envoyer ou écouter ta musique.")
                .setPriority(NotificationCompat.PRIORITY_MIN)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setOngoing(true)
                .setContentIntent(open)
                .build()
            ServiceCompat.startForeground(this, ID, notification,
                if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0)
            if (wifiLock == null) {
                @Suppress("DEPRECATION")
                wifiLock = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                    .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "platine:sync").apply {
                        setReferenceCounted(false)
                        acquire()
                    }
            }
            if (wakeLock == null) {
                wakeLock = getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "platine:sync").apply {
                        setReferenceCounted(false)
                        acquire()
                    }
            }
        } catch (_: Throwable) {
            // Android refuse le service (lancé depuis l'arrière-plan…) : on n'insiste pas.
            stopSelf()
        }
        // Pas de redémarrage automatique si Android tue le processus :
        // c'est l'appli qui relance le service quand on la rouvre.
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
    }

    override fun onDestroy() {
        try { wifiLock?.release() } catch (_: Throwable) {}
        try { wakeLock?.release() } catch (_: Throwable) {}
        wifiLock = null
        wakeLock = null
        super.onDestroy()
    }
}
''';

/// Décodage d'un fichier audio en PCM 16 bits, lu par blocs depuis Dart (Mp3Service).
const _pcmKotlin = r'''package __PKG__

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.RandomAccessFile
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/** Canal « platine/pcm » : open(path) -> infos, read(id) -> bloc PCM (vide = fin), close(id). */
object PlatinePcm {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val open = ConcurrentHashMap<Int, PcmDecoder>()
    private val encoders = ConcurrentHashMap<Int, PcmEncoder>()
    private val ids = AtomicInteger()

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        worker.execute {
            try {
                val value: Any? = when (call.method) {
                    "open" -> {
                        val d = PcmDecoder(call.argument<String>("path")!!)
                        val id = ids.incrementAndGet()
                        open[id] = d
                        mapOf("id" to id, "rate" to d.rate, "channels" to d.channels, "durationUs" to d.durationUs)
                    }
                    "read" -> open[call.argument<Int>("id")!!]!!.read()
                    "close" -> {
                        open.remove(call.argument<Int>("id")!!)?.close()
                        null
                    }
                    // Convertisseur : encodeur M4A ou FLAC du téléphone, alimenté par un décodeur ouvert.
                    "encoder" -> {
                        val d = open[call.argument<Int>("id")!!]!!
                        val id = ids.incrementAndGet()
                        encoders[id] = PcmEncoder(call.argument<String>("path")!!, call.argument<String>("mime")!!,
                            d.rate, d.channels, call.argument<Int>("bitrate"))
                        id
                    }
                    // Fait passer un bloc du décodeur à l'encodeur ; 0 = morceau terminé.
                    "pump" -> {
                        val d = open[call.argument<Int>("id")!!]!!
                        val e = encoders[call.argument<Int>("encoder")!!]!!
                        val pcm = d.read()
                        if (pcm.isEmpty()) e.finish() else e.write(pcm)
                        pcm.size / (2 * d.channels)
                    }
                    "closeEncoder" -> {
                        encoders.remove(call.argument<Int>("encoder")!!)?.close()
                        null
                    }
                    else -> throw IllegalArgumentException(call.method)
                }
                main.post { result.success(value) }
            } catch (e: Throwable) {
                main.post { result.error("PCM", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }
}

class PcmDecoder(path: String) {
    private val extractor = MediaExtractor()
    private var codec: MediaCodec? = null
    private val info = MediaCodec.BufferInfo()
    private var inputDone = false
    private var outputDone = false
    private var first: ByteArray? = null

    // Lus sur le décodeur et non sur le fichier : le HE-AAC annonce la moitié du taux réel.
    var rate = 0
        private set
    var channels = 0
        private set
    var durationUs = 0L
        private set

    init {
        try {
            extractor.setDataSource(path)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw IllegalStateException("Aucune piste audio")
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            if (format.containsKey(MediaFormat.KEY_DURATION)) durationUs = format.getLong(MediaFormat.KEY_DURATION)
            val c = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec = c
            c.configure(format, null, null, 0)
            c.start()
            first = read()
            if (rate == 0) throw IllegalStateException("Décodage impossible")
        } catch (e: Throwable) {
            close()
            throw e
        }
    }

    /** Prochain bloc PCM 16 bits entrelacé, vide à la fin du morceau. */
    fun read(): ByteArray {
        first?.let { first = null; return it }
        val c = codec!!
        val out = ByteArrayOutputStream(BLOCK + 16384)
        var idle = 0
        while (!outputDone && out.size() < BLOCK) {
            if (!inputDone) {
                val i = c.dequeueInputBuffer(0)
                if (i >= 0) {
                    val size = extractor.readSampleData(c.getInputBuffer(i)!!, 0)
                    if (size < 0) {
                        c.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        c.queueInputBuffer(i, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val o = c.dequeueOutputBuffer(info, 10_000)
            if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                setFormat(c.outputFormat)
            } else if (o >= 0) {
                if (info.size > 0) {
                    if (rate == 0) setFormat(c.outputFormat)
                    val b = c.getOutputBuffer(o)!!
                    b.position(info.offset)
                    b.limit(info.offset + info.size)
                    val chunk = ByteArray(info.size)
                    b.get(chunk)
                    out.write(chunk)
                }
                c.releaseOutputBuffer(o, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                idle = 0
            } else if (++idle > 1000) {
                throw IllegalStateException("Le décodeur ne répond plus")
            }
        }
        return out.toByteArray()
    }

    private fun setFormat(f: MediaFormat) {
        val r = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        val n = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        if (rate != 0 && (r != rate || n != channels)) throw IllegalStateException("Format audio variable")
        if (f.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
            f.getInteger(MediaFormat.KEY_PCM_ENCODING) != AudioFormat.ENCODING_PCM_16BIT) {
            throw IllegalStateException("Son décodé dans un format inattendu")
        }
        rate = r
        channels = n
    }

    fun close() {
        try { codec?.stop() } catch (_: Throwable) {}
        codec?.release()
        codec = null
        extractor.release()
    }

    private companion object {
        const val BLOCK = 256 * 1024
    }
}

/** Encode du PCM 16 bits en AAC (fichier M4A) ou en FLAC avec les encodeurs d'Android. */
class PcmEncoder(path: String, mime: String, private val rate: Int, private val channels: Int, bitrate: Int?) {
    private val codec = MediaCodec.createEncoderByType(mime)
    private val info = MediaCodec.BufferInfo()
    private var muxer: MediaMuxer? = null
    private var muxerStarted = false
    private var track = 0
    private var flac: RandomAccessFile? = null
    private var frames = 0L

    init {
        try {
            val f = MediaFormat.createAudioFormat(mime, rate, channels)
            f.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384)
            if (mime == MediaFormat.MIMETYPE_AUDIO_FLAC) {
                f.setInteger(MediaFormat.KEY_FLAC_COMPRESSION_LEVEL, 5)
                flac = RandomAccessFile(path, "rw").apply { setLength(0) }
            } else {
                f.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                f.setInteger(MediaFormat.KEY_BIT_RATE, bitrate!!)
                muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            }
            codec.configure(f, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
        } catch (e: Throwable) {
            close()
            throw e
        }
    }

    fun write(pcm: ByteArray) {
        val frame = 2 * channels
        var pos = 0
        while (pos < pcm.size) {
            val i = nextInput()
            val buffer = codec.getInputBuffer(i)!!
            buffer.clear()
            val n = minOf(pcm.size - pos, buffer.remaining() / frame * frame)
            buffer.put(pcm, pos, n)
            codec.queueInputBuffer(i, 0, n, frames * 1_000_000 / rate, 0)
            frames += n / frame
            pos += n
            drain(0)
        }
    }

    fun finish() {
        codec.queueInputBuffer(nextInput(), 0, 0, frames * 1_000_000 / rate, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
        var idle = 0
        while (!drain(10_000)) if (++idle > 1000) throw IllegalStateException("L'encodeur ne répond plus")
        muxer?.stop()
        muxerStarted = false
        // L'en-tête FLAC est écrit avant de connaître la durée : on y met le nombre d'échantillons
        // (36 bits à partir du milieu de l'octet 21), sinon les lecteurs affichent 0:00.
        flac?.let {
            it.seek(21)
            val high = it.read()
            it.seek(21)
            it.write((high and 0xF0) or ((frames shr 32).toInt() and 0x0F))
            it.writeInt(frames.toInt())
        }
    }

    private fun nextInput(): Int {
        repeat(1000) {
            val i = codec.dequeueInputBuffer(10_000)
            if (i >= 0) return i
            drain(0)
        }
        throw IllegalStateException("L'encodeur ne répond plus")
    }

    /** Écrit ce que l'encodeur a produit. Vrai quand il a tout rendu. */
    private fun drain(timeoutUs: Long): Boolean {
        while (true) {
            val o = codec.dequeueOutputBuffer(info, timeoutUs)
            if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val f = codec.outputFormat
                muxer?.let {
                    track = it.addTrack(f)
                    it.start()
                    muxerStarted = true
                }
                flac?.let {
                    val csd = f.getByteBuffer("csd-0") ?: throw IllegalStateException("En-tête FLAC absent")
                    val bytes = ByteArray(csd.remaining())
                    csd.get(bytes)
                    it.write(bytes)
                }
            } else if (o >= 0) {
                val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                if (info.size > 0 && !config) {
                    val b = codec.getOutputBuffer(o)!!
                    b.position(info.offset)
                    b.limit(info.offset + info.size)
                    muxer?.writeSampleData(track, b, info)
                    flac?.let {
                        val bytes = ByteArray(info.size)
                        b.get(bytes)
                        it.write(bytes)
                    }
                }
                val end = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                codec.releaseOutputBuffer(o, false)
                if (end) return true
            } else {
                return false
            }
        }
    }

    fun close() {
        try { codec.stop() } catch (_: Throwable) {}
        codec.release()
        try { if (muxerStarted) muxer?.stop() } catch (_: Throwable) {}
        try { muxer?.release() } catch (_: Throwable) {}
        flac?.close()
    }
}
''';
