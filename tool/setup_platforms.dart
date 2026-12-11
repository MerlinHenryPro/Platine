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

  // MainActivity doit étendre AudioServiceActivity.
  final kt = Directory('android/app/src/main/kotlin')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('MainActivity.kt'))
      .firstOrNull;
  if (kt != null) {
    var src = kt.readAsStringSync();
    if (!src.contains('AudioServiceActivity')) {
      src = src
          .replaceAll('import io.flutter.embedding.android.FlutterActivity',
              'import com.ryanheise.audioservice.AudioServiceActivity')
          .replaceAll(': FlutterActivity()', ': AudioServiceActivity()');
      kt.writeAsStringSync(src);
      stdout.writeln('MainActivity.kt modifié.');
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
