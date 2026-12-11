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
                        val clients = listOf<String?>(null, "android_vr", "tv_simply", "web_safari", "ios", "mweb")
                        var lastError: Throwable? = null
                        var file: File? = null
                        for (client in clients) {
                            try {
                                val request = YoutubeDLRequest(url)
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
