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

/// Numéro de version affiché (+1 à chaque publication), injecté par GitHub Actions.
/// [kBuildNumber] reste le numéro interne qui sert aux comparaisons.
const int kDisplayVersion = int.fromEnvironment('DISPLAY_VERSION', defaultValue: 0);

/// Version installée telle qu'on la montre.
String get installedVersionLabel =>
    kBuildNumber == 0 ? 'développement' : '${kDisplayVersion > 0 ? kDisplayVersion : kBuildNumber}';

class UpdateInfo {
  final int build;

  /// Numéro affiché (version.json « version », sinon le numéro interne).
  final int version;
  final String assetName;
  const UpdateInfo({required this.build, required this.version, required this.assetName});
}

/// Mise à jour intégrée : lit la release `apk-latest` du dépôt GitHub (public),
/// compare le numéro de compilation, télécharge puis lance l'installation.
///
/// Aucune clé ni jeton : les fichiers de la release sont lus par leurs liens
/// publics (github.com/…/releases/download/…), qui ne passent pas par l'API
/// GitHub et ne sont donc pas limités en nombre de requêtes.
class UpdateService {
  static const _installer = MethodChannel('platine/installer');

  /// Appelé juste avant que l'installation ferme l'appli.
  final Future<void> Function()? beforeInstall;
  UpdateService({this.beforeInstall});

  /// Mise à jour trouvée par la dernière vérification (null = à jour / inconnu).
  /// Sert au badge des Réglages et au bandeau de notification.
  final ValueNotifier<UpdateInfo?> available = ValueNotifier(null);

  /// Le nom du fichier à installer selon la plateforme.
  String get _assetName => Platform.isWindows ? 'platine-windows.zip' : 'platine.apk';

  Uri _assetUrl(String name) => Uri.parse('https://github.com/$kGithubRepo/releases/download/$kReleaseTag/$name');

  /// Renvoie la mise à jour disponible, ou null si l'appli est à jour.
  Future<UpdateInfo?> check() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      // Le numéro de compilation est dans version.json, publié avec l'APK.
      final List<int> raw;
      try {
        raw = await _download(client, _assetUrl('version.json'));
      } on _NotFound {
        throw Exception('Release $kReleaseTag introuvable sur le dépôt $kGithubRepo.');
      }
      final versionJson = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
      final remoteBuild = (versionJson['build'] as num).toInt();
      if (remoteBuild <= kBuildNumber) {
        available.value = null;
        return null;
      }
      return available.value = UpdateInfo(
        build: remoteBuild,
        version: (versionJson['version'] as num?)?.toInt() ?? remoteBuild,
        assetName: _assetName,
      );
    } finally {
      client.close();
    }
  }

  /// Télécharge un fichier public (GitHub redirige vers son stockage, la
  /// redirection est suivie automatiquement).
  Future<List<int>> _download(HttpClient client, Uri url, {void Function(double)? onProgress}) async {
    final req = await client.getUrl(url);
    req.headers.set('User-Agent', 'Platine-app');
    final res = await req.close();
    if (res.statusCode == 404) {
      await res.drain<void>();
      throw _NotFound();
    }
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw Exception('GitHub a répondu ${res.statusCode}.');
    }
    final bytes = <int>[];
    final expected = res.contentLength;
    await for (final chunk in res) {
      bytes.addAll(chunk);
      if (expected > 0) onProgress?.call(bytes.length / expected);
    }
    return bytes;
  }

  /// Télécharge la mise à jour puis l'installe.
  /// - Android : ouvre l'installeur système.
  /// - Windows : remplace l'appli par la nouvelle version et la relance
  ///   (l'appli se ferme d'elle-même, voir [_installWindows]).
  Future<void> downloadAndInstall(UpdateInfo info, {void Function(double)? onProgress}) async {
    final client = HttpClient();
    try {
      final List<int> bytes;
      try {
        bytes = await _download(client, _assetUrl(info.assetName), onProgress: onProgress);
      } on _NotFound {
        throw Exception('${info.assetName} absent de la release.');
      }
      if (Platform.isWindows) {
        await _installWindows(bytes);
        return;
      }
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}${info.assetName}');
      await file.writeAsBytes(bytes, flush: true);
      if (Platform.isAndroid) {
        await beforeInstall?.call();
        // Installeur natif (MainActivity.kt, canal platine/installer).
        try {
          await _installer.invokeMethod<bool>('installApk', {'path': file.path});
        } on PlatformException catch (e) {
          throw Exception(e.message ?? e.code);
        }
      }
    } finally {
      client.close();
    }
  }

  /// Windows : un programme ne peut pas écraser ses propres fichiers pendant
  /// qu'il tourne. On écrit donc un petit script PowerShell qui attend la
  /// fermeture de Platine, extrait le zip par-dessus le dossier de l'appli
  /// (les réglages et la bibliothèque sont ailleurs, dans AppData), puis relance
  /// Platine. L'appli se ferme ensuite toute seule.
  Future<void> _installWindows(List<int> zipBytes) async {
    final appDir = File(Platform.resolvedExecutable).parent;
    // Dossier de l'appli en lecture seule (ex. Program Files) : impossible de
    // la remplacer sans droits administrateur.
    try {
      final probe = File('${appDir.path}\\.platine-update-test');
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
    } on FileSystemException {
      throw Exception("Le dossier de Platine (${appDir.path}) n'est pas modifiable. "
          'Déplace le dossier de Platine dans tes Documents, par exemple, puis réessaie.');
    }

    final work = Directory('${(await getTemporaryDirectory()).path}\\platine-update');
    if (await work.exists()) await work.delete(recursive: true);
    await work.create(recursive: true);
    final zip = File('${work.path}\\platine-windows.zip');
    await zip.writeAsBytes(zipBytes, flush: true);
    final script = File('${work.path}\\update.ps1');
    // BOM UTF-8 : sinon Windows PowerShell 5 lit mal les accents.
    await script.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(_windowsScript)], flush: true);

    // Le widget de barre des tâches (barre\PlatineBarre.exe) verrouille ses fichiers :
    // on le ferme pendant la copie, le script le relance ensuite.
    final barre = File('${appDir.path}\\barre\\PlatineBarre.exe');
    var restartBarre = false;
    if (await barre.exists()) {
      final r = await Process.run('tasklist', ['/FO', 'CSV', '/NH']);
      restartBarre = '${r.stdout}'.toLowerCase().contains('platinebarre.exe');
      if (restartBarre) await Process.run(barre.path, ['--quit']);
    }

    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-WindowStyle', 'Hidden',
        '-File', script.path,
        '-AppPid', '$pid',
        '-Zip', zip.path,
        '-Stage', '${work.path}\\new',
        '-Target', appDir.path,
        '-Exe', Platform.resolvedExecutable,
        '-Log', '${work.path}\\update.log',
        '-Barre', restartBarre ? '1' : '0',
      ],
      mode: ProcessStartMode.detached,
    );
    // Laisse le temps à l'écran d'afficher « Redémarrage… », puis on ferme.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await beforeInstall?.call();
    exit(0);
  }

  /// Erreur de la dernière mise à jour Windows, s'il y en a eu une (sinon null).
  Future<String?> lastWindowsUpdateError() async {
    if (!Platform.isWindows) return null;
    final log = File('${(await getTemporaryDirectory()).path}\\platine-update\\update.log');
    if (!await log.exists()) return null;
    final text = (await log.readAsString()).replaceFirst('\uFEFF', '').trim();
    await log.delete();
    return text.startsWith('ok') ? null : text;
  }
}

class _NotFound implements Exception {}

/// Script de mise à jour Windows (voir [UpdateService._installWindows]).
const _windowsScript = r'''
param([int]$AppPid, [string]$Zip, [string]$Stage, [string]$Target, [string]$Exe, [string]$Log, [string]$Barre = '0')
$ErrorActionPreference = 'Stop'
try {
  # 1. Attendre que Platine soit fermé (ses fichiers sont verrouillés tant qu'il tourne).
  Wait-Process -Id $AppPid -Timeout 60 -ErrorAction SilentlyContinue
  Get-Process -Name 'PlatineBarre' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 700
  # 2. Extraire la nouvelle version à côté.
  if (Test-Path -LiteralPath $Stage) { Remove-Item -LiteralPath $Stage -Recurse -Force }
  Expand-Archive -LiteralPath $Zip -DestinationPath $Stage -Force
  # 3. La copier par-dessus l'ancienne (réessaie si un fichier est encore verrouillé).
  & robocopy.exe $Stage $Target /E /R:20 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "robocopy a échoué (code $LASTEXITCODE)" }
  'ok' | Out-File -LiteralPath $Log -Encoding utf8
  Remove-Item -LiteralPath $Stage -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $Zip -Force -ErrorAction SilentlyContinue
} catch {
  "Mise à jour impossible : $($_.Exception.Message)" | Out-File -LiteralPath $Log -Encoding utf8
}
# 4. Relancer Platine (nouvelle version, ou l'ancienne si la copie a échoué)
#    et le widget de barre des tâches s'il tournait.
$barreExe = Join-Path $Target 'barre\PlatineBarre.exe'
if ($Barre -eq '1' -and (Test-Path -LiteralPath $barreExe)) {
  Start-Process -FilePath $barreExe -ArgumentList '--background' -WorkingDirectory (Split-Path $barreExe)
}
Start-Process -FilePath $Exe -WorkingDirectory $Target
''';
