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

  // Synchro en arrière-plan : service de premier plan (flutter_foreground_task)
  // qui garde Platine joignable quand l'appli est réduite.
  if (!m.contains('com.pravera.flutter_foreground_task.service.ForegroundService')) {
    m = m.replaceFirstMapped(RegExp(r'<manifest[^>]*>'),
        (x) => '${x[0]}\n    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE"/>');
    m = m.replaceFirst('</application>', '''        <service
            android:name="com.pravera.flutter_foreground_task.service.ForegroundService"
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
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                File(filesDir, "crash.txt").writeText(
                    java.util.Date().toString() + " [" + thread.name + "]\\n" + android.util.Log.getStackTraceString(error))
            } catch (_: Throwable) {}
            previous?.uncaughtException(thread, error)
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

    private var ytdlpReady = false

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
    packaging { jniLibs { useLegacyPackaging = true } }
}
''');
    }
  }
}

/// Windows : audio_service_win compile avec /await (coroutines « experimental ») que
/// les derniers Visual Studio refusent sans cette définition.
void _windows() {
  final cmake = File('windows/CMakeLists.txt');
  if (!cmake.existsSync()) return;
  var s = cmake.readAsStringSync();
  if (s.contains('_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS')) return;
  s = s.replaceFirstMapped(RegExp(r'project\([^)]*\)'),
      (m) => '${m[0]}\nadd_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)');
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
    android:minResizeHeight="70dp"
    android:targetCellWidth="4"
    android:targetCellHeight="2"
    android:updatePeriodMillis="0"
    android:initialLayout="@layout/platine_widget"
    android:previewLayout="@layout/platine_widget"
    android:resizeMode="horizontal|vertical"
    android:widgetCategory="home_screen|keyguard" />
''');

  write('layout/platine_widget.xml', '''<?xml version="1.0" encoding="utf-8"?>
<LinearLayout xmlns:android="http://schemas.android.com/apk/res/android"
    android:id="@+id/platine_widget_root"
    android:layout_width="match_parent"
    android:layout_height="match_parent"
    android:background="@drawable/platine_widget_bg"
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

        <TextView
            android:id="@+id/platine_widget_title"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:ellipsize="end"
            android:fontFamily="sans-serif-medium"
            android:singleLine="true"
            android:text="Platine"
            android:textColor="#F3E9DC"
            android:textSize="15sp" />

        <TextView
            android:id="@+id/platine_widget_artist"
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:ellipsize="end"
            android:singleLine="true"
            android:text="Rien en lecture"
            android:textColor="#D8C3A0"
            android:textSize="13sp" />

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

            <ImageButton
                android:id="@+id/platine_widget_prev"
                android:layout_width="40dp"
                android:layout_height="40dp"
                android:background="@android:color/transparent"
                android:contentDescription="Précédent"
                android:src="@drawable/platine_ic_prev" />

            <ImageButton
                android:id="@+id/platine_widget_play"
                android:layout_width="44dp"
                android:layout_height="44dp"
                android:layout_marginStart="14dp"
                android:layout_marginEnd="14dp"
                android:background="@drawable/platine_widget_play_bg"
                android:contentDescription="Lecture"
                android:src="@drawable/platine_ic_play" />

            <ImageButton
                android:id="@+id/platine_widget_next"
                android:layout_width="40dp"
                android:layout_height="40dp"
                android:background="@android:color/transparent"
                android:contentDescription="Suivant"
                android:src="@drawable/platine_ic_next" />
        </LinearLayout>
    </LinearLayout>
</LinearLayout>
''');

  write('drawable/platine_widget_bg.xml', '''<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">
    <gradient android:angle="270" android:startColor="#F22A201B" android:endColor="#F21C1512" />
    <corners android:radius="24dp" />
    <stroke android:width="1dp" android:color="#664A3B32" />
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
            val views = build(context)
            for (id in ids) manager.updateAppWidget(id, views)
        }

        private fun build(context: Context): RemoteViews {
            val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val alive = channel != null
            val hasItem = p.getBoolean("hasItem", false)
            val playing = alive && p.getBoolean("playing", false)
            val views = RemoteViews(context.packageName, R.layout.platine_widget)

            val title = p.getString("title", "") ?: ""
            val artist = p.getString("artist", "") ?: ""
            views.setTextViewText(R.id.platine_widget_title, if (hasItem && title.isNotEmpty()) title else "Platine")
            views.setTextViewText(R.id.platine_widget_artist,
                if (hasItem) artist.ifEmpty { "Artiste inconnu" } else "Touchez pour choisir un disque")

            val cover = loadCover(p.getString("cover", null))
            if (cover != null) views.setImageViewBitmap(R.id.platine_widget_cover, cover)
            else views.setImageViewResource(R.id.platine_widget_cover, R.drawable.platine_widget_cover)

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
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = build(context)
        for (id in ids) manager.updateAppWidget(id, views)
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
