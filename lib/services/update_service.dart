import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Numéro de compilation et dépôt, injectés par GitHub Actions
/// (--dart-define=BUILD_NUMBER=... --dart-define=GITHUB_REPO=owner/repo).
const int kBuildNumber = int.fromEnvironment('BUILD_NUMBER', defaultValue: 0);
const String kGithubRepo = String.fromEnvironment('GITHUB_REPO', defaultValue: 'MerlinHenryPro/Platine');
const String kReleaseTag = 'apk-latest';

class UpdateInfo {
  final int build;
  final int assetId;
  final String assetName;
  final int size;
  const UpdateInfo({required this.build, required this.assetId, required this.assetName, required this.size});
}

/// Mise à jour intégrée : lit la release `apk-latest` du dépôt GitHub,
/// compare le numéro de compilation, télécharge puis lance l'installation.
///
/// Dépôt public : rien à configurer. Dépôt privé : coller un jeton GitHub
/// (fine-grained, accès « Contents: Read-only » au seul dépôt) dans les Réglages.
class UpdateService {
  static const _installer = MethodChannel('platine/installer');

  /// Mise à jour trouvée par la dernière vérification (null = à jour / inconnu).
  /// Sert au badge des Réglages et au bandeau de notification.
  final ValueNotifier<UpdateInfo?> available = ValueNotifier(null);

  Future<File> _tokenFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}github_token');
  }

  Future<String?> readToken() async {
    final f = await _tokenFile();
    if (!await f.exists()) return null;
    final t = (await f.readAsString()).trim();
    return t.isEmpty ? null : t;
  }

  Future<void> saveToken(String? token) async {
    final f = await _tokenFile();
    if (token == null || token.trim().isEmpty) {
      if (await f.exists()) await f.delete();
    } else {
      await f.writeAsString(token.trim());
    }
  }

  Future<Map<String, String>> _headers({bool binary = false}) async {
    final token = await readToken();
    return {
      'Accept': binary ? 'application/octet-stream' : 'application/vnd.github+json',
      'User-Agent': 'Platine-app',
      'Authorization': ?(token != null ? 'Bearer $token' : null),
    };
  }

  /// Le nom du fichier à installer selon la plateforme.
  String get _assetName => Platform.isWindows ? 'platine-windows.zip' : 'platine.apk';

  /// Renvoie la mise à jour disponible, ou null si l'appli est à jour.
  Future<UpdateInfo?> check() async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse('https://api.github.com/repos/$kGithubRepo/releases/tags/$kReleaseTag'));
      (await _headers()).forEach(req.headers.set);
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 404) {
        throw Exception(await readToken() == null
            ? 'Dépôt privé ou release introuvable : ajoute un jeton GitHub dans les Réglages.'
            : 'Release introuvable (vérifie le jeton et le nom du dépôt $kGithubRepo).');
      }
      if (res.statusCode == 401) throw Exception('Jeton GitHub refusé.');
      if (res.statusCode != 200) throw Exception('GitHub a répondu ${res.statusCode}.');

      final json = jsonDecode(body) as Map<String, dynamic>;
      final assets = (json['assets'] as List).cast<Map<String, dynamic>>();

      // Le numéro de compilation est dans version.json, publié avec l'APK.
      final versionAsset = assets.where((a) => a['name'] == 'version.json').firstOrNull;
      if (versionAsset == null) throw Exception('version.json absent de la release.');
      final versionJson = jsonDecode(utf8.decode(await _downloadAsset(client, versionAsset['id'] as int)));
      final remoteBuild = (versionJson['build'] as num).toInt();

      final asset = assets.where((a) => a['name'] == _assetName).firstOrNull;
      if (asset == null) throw Exception('$_assetName absent de la release.');
      if (remoteBuild <= kBuildNumber) {
        available.value = null;
        return null;
      }
      return available.value = UpdateInfo(
        build: remoteBuild,
        assetId: asset['id'] as int,
        assetName: asset['name'] as String,
        size: asset['size'] as int,
      );
    } finally {
      client.close();
    }
  }

  /// Télécharge un fichier de release. GitHub redirige vers un stockage signé :
  /// on suit la redirection à la main, sans renvoyer le jeton.
  Future<List<int>> _downloadAsset(HttpClient client, int id, {void Function(double)? onProgress, int total = 0}) async {
    final req = await client.getUrl(Uri.parse('https://api.github.com/repos/$kGithubRepo/releases/assets/$id'));
    req.followRedirects = false;
    (await _headers(binary: true)).forEach(req.headers.set);
    var res = await req.close();
    if (res.isRedirect || res.statusCode == 302 || res.statusCode == 301) {
      final location = res.headers.value(HttpHeaders.locationHeader)!;
      await res.drain<void>();
      final req2 = await client.getUrl(Uri.parse(location));
      req2.headers.set('User-Agent', 'Platine-app');
      res = await req2.close();
    }
    if (res.statusCode != 200) throw Exception('Téléchargement refusé (${res.statusCode}).');
    final bytes = <int>[];
    final expected = res.contentLength > 0 ? res.contentLength : total;
    await for (final chunk in res) {
      bytes.addAll(chunk);
      if (expected > 0) onProgress?.call(bytes.length / expected);
    }
    return bytes;
  }

  /// Télécharge la mise à jour puis ouvre l'installeur (Android) ou le zip (Windows).
  Future<void> downloadAndInstall(UpdateInfo info, {void Function(double)? onProgress}) async {
    final client = HttpClient();
    try {
      final bytes = await _downloadAsset(client, info.assetId, onProgress: onProgress, total: info.size);
      final dir = Platform.isWindows
          ? Directory('${Platform.environment['USERPROFILE']}\\Downloads')
          : await getTemporaryDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}${info.assetName}');
      await file.writeAsBytes(bytes, flush: true);
      if (Platform.isAndroid) {
        // Installeur natif (MainActivity.kt, canal platine/installer).
        try {
          await _installer.invokeMethod<bool>('installApk', {'path': file.path});
        } on PlatformException catch (e) {
          throw Exception(e.message ?? e.code);
        }
      } else if (Platform.isWindows) {
        // Ouvre l'Explorateur sur le zip : il suffit de l'extraire à la place de l'ancienne version.
        await Process.run('explorer', ['/select,', file.path]);
      }
    } finally {
      client.close();
    }
  }
}
