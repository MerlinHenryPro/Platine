import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Windows : pilote « Platine Barre » (barre\PlatineBarre.exe, livré avec Platine),
/// le petit programme d'arrière-plan qui affiche le widget dans la barre des tâches,
/// le panneau de contrôle et le visualiseur, pour toute appli qui joue du son.
///
/// Les réglages sont partagés avec lui dans le registre (HKCU\Software\Platine\Barre),
/// et le lancement au démarrage de Windows passe par HKCU\...\Run\PlatineBarre.
class TaskbarService extends ChangeNotifier {
  static const _key = r'HKCU\Software\Platine\Barre';
  static const _run = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _runName = 'PlatineBarre';

  bool available = false;
  bool running = false;
  bool startWithWindows = false;
  bool widgetEnabled = true;
  bool visualizer = true;
  String position = 'right';

  /// FluentFlyout est-il installé / lancé ? (on ne le touche pas sans accord)
  bool fluentFlyoutInstalled = false;
  bool fluentFlyoutRunning = false;

  String get exePath => '${File(Platform.resolvedExecutable).parent.path}\\barre\\PlatineBarre.exe';

  /// Au lancement de Platine : première fois → on active tout (widget + démarrage avec Windows) ;
  /// ensuite, on relance le widget s'il devait tourner et qu'il a été fermé.
  Future<void> init() async {
    if (!Platform.isWindows) return;
    available = File(exePath).existsSync();
    if (!available) return;
    final configured = await _regGet(_key, 'Configured');
    await refresh();
    if (configured == null) {
      await _regSet(_key, 'Configured', '1', dword: true);
      await setStartWithWindows(true);
      await start();
    } else if (startWithWindows && !running) {
      await start();
    }
    unawaited(detectFluentFlyout());
  }

  Future<void> refresh() async {
    if (!Platform.isWindows || !available) return;
    running = await _isRunning('PlatineBarre.exe');
    startWithWindows = await _regGet(_run, _runName) != null;
    widgetEnabled = (await _regGet(_key, 'WidgetEnabled')) != '0x0';
    visualizer = (await _regGet(_key, 'Visualizer')) != '0x0';
    position = await _regGet(_key, 'Position') ?? 'right';
    notifyListeners();
  }

  Future<void> start() async {
    if (!available) return;
    await Process.start(exePath, ['--background'], mode: ProcessStartMode.detached);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await refresh();
  }

  Future<void> stop() async {
    if (!available) return;
    await Process.run(exePath, ['--quit']);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await refresh();
  }

  /// Ouvre le panneau de lecture du widget (le lance s'il ne tourne pas).
  Future<void> openPanel() async {
    if (!available) return;
    await Process.start(exePath, const [], mode: ProcessStartMode.detached);
  }

  /// Tout activer / tout couper : widget lancé + démarrage avec Windows.
  Future<void> setEnabled(bool on) async {
    await setStartWithWindows(on);
    if (on) {
      await _regSet(_key, 'WidgetEnabled', '1', dword: true);
      await start();
    } else {
      await stop();
    }
  }

  Future<void> setStartWithWindows(bool on) async {
    if (on) {
      await _regSet(_run, _runName, '"$exePath" --background');
    } else {
      await Process.run('reg', ['delete', _run, '/v', _runName, '/f']);
    }
    await refresh();
  }

  Future<void> setWidgetEnabled(bool on) => _setAndRestart('WidgetEnabled', on ? '1' : '0', dword: true);
  Future<void> setVisualizer(bool on) => _setAndRestart('Visualizer', on ? '1' : '0', dword: true);
  Future<void> setPosition(String p) => _setAndRestart('Position', p);

  /// Le widget relit ses réglages toutes les 1,5 s : pas besoin de le relancer.
  Future<void> _setAndRestart(String name, String value, {bool dword = false}) async {
    await _regSet(_key, name, value, dword: dword);
    await refresh();
  }

  // ---------- FluentFlyout ----------

  /// Cherche FluentFlyout (appli du Microsoft Store ou version classique).
  Future<void> detectFluentFlyout() async {
    if (!Platform.isWindows) return;
    try {
      fluentFlyoutRunning = await _isRunning('FluentFlyout');
      final r = await Process.run('powershell.exe', [
        '-NoProfile',
        '-Command',
        r"if (Get-AppxPackage -Name '*FluentFlyout*') { 'yes' } elseif (Get-ChildItem -Path $env:LOCALAPPDATA,$env:ProgramFiles -Filter 'FluentFlyout*.exe' -Recurse -Depth 3 -ErrorAction SilentlyContinue | Select-Object -First 1) { 'yes' } else { 'no' }",
      ]);
      fluentFlyoutInstalled = fluentFlyoutRunning || '${r.stdout}'.trim() == 'yes';
    } catch (_) {}
    notifyListeners();
  }

  /// Ferme FluentFlyout pour cette session seulement (il reviendra au prochain démarrage
  /// tant qu'il n'est pas désactivé dans les applis de démarrage). Rien n'est supprimé.
  Future<void> closeFluentFlyout() async {
    await Process.run('taskkill', ['/IM', 'FluentFlyout.exe', '/F']);
    await Process.run('powershell.exe', [
      '-NoProfile',
      '-Command',
      "Get-Process | Where-Object { \$_.ProcessName -like '*FluentFlyout*' } | Stop-Process -Force",
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await detectFluentFlyout();
  }

  Future<bool> fluentFlyoutAsked() async => await _regGet(_key, 'FluentFlyoutAsked') != null;
  Future<void> setFluentFlyoutAsked() => _regSet(_key, 'FluentFlyoutAsked', '1', dword: true);

  /// Ouvre Paramètres Windows > Applications > Démarrage, où l'on peut désactiver FluentFlyout.
  Future<void> openStartupApps() =>
      Process.start('explorer.exe', ['ms-settings:startupapps'], mode: ProcessStartMode.detached);

  // ---------- Outils ----------

  static Future<bool> _isRunning(String name) async {
    try {
      final r = await Process.run('tasklist', ['/FO', 'CSV', '/NH']);
      return '${r.stdout}'.toLowerCase().contains(name.toLowerCase());
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _regGet(String key, String name) async {
    try {
      final r = await Process.run('reg', ['query', key, '/v', name]);
      if (r.exitCode != 0) return null;
      for (final line in '${r.stdout}'.split('\n')) {
        final m = RegExp(r'^\s*' + RegExp.escape(name) + r'\s+REG_\w+\s+(.*)$').firstMatch(line.trimRight());
        if (m != null) return m.group(1)!.trim();
      }
      return '';
    } catch (_) {
      return null;
    }
  }

  static Future<void> _regSet(String key, String name, String value, {bool dword = false}) async {
    await Process.run('reg', ['add', key, '/v', name, '/t', dword ? 'REG_DWORD' : 'REG_SZ', '/d', value, '/f']);
  }
}
