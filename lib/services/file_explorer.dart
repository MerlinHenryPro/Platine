import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

/// Montre un fichier ou un dossier dans l'explorateur de fichiers de l'appareil.
class FileExplorer {
  static const _channel = MethodChannel('platine/files');

  /// Nom de l'explorateur, pour les menus.
  static String get label => Platform.isAndroid ? 'Ouvrir son dossier dans Fichiers' : 'Afficher dans l\'explorateur';

  /// Ce chemin peut-il être montré ? Pas les morceaux d'un autre appareil, ni
  /// l'espace privé de Platine sur Android (les explorateurs n'y ont pas accès).
  static bool canShow(String path) {
    if (path.startsWith('http') || Platform.isIOS) return false;
    if (Platform.isAndroid) return path.startsWith('/storage/') && !path.contains('/Android/data/');
    return true;
  }

  /// Ouvre le dossier de [path] ; sur PC, le fichier y est sélectionné.
  /// Renvoie un message en cas d'échec.
  static Future<String?> showFile(String path) async {
    if (!await File(path).exists()) return 'Fichier introuvable : il a été déplacé ou supprimé.';
    final parent = File(path).parent.path;
    return _guard(parent, () async {
      if (Platform.isWindows) {
        _windowsExplorer(selectParameters(path));
      } else if (Platform.isMacOS) {
        await _run('open', ['-R', path]);
      } else {
        await _openFolder(parent);
      }
    });
  }

  static Future<String?> showFolder(String dir) async {
    if (!await Directory(dir).exists()) return 'Dossier introuvable : il a été déplacé, supprimé ou débranché.';
    return _guard(dir, () => _openFolder(dir));
  }

  static Future<String?> _guard(String dir, Future<void> Function() open) async {
    try {
      await open();
      return null;
    } catch (_) {
      return 'Impossible d\'ouvrir l\'explorateur de fichiers. Dossier : $dir';
    }
  }

  static Future<void> _openFolder(String dir) async {
    if (Platform.isWindows) {
      _windowsExplorer('"${_backslashes(dir)}"');
    } else if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('openFolder', {'path': dir});
    } else {
      await _run(Platform.isMacOS ? 'open' : 'xdg-open', [dir]);
    }
  }

  static Future<void> _run(String exe, List<String> args) async {
    final r = await Process.run(exe, args);
    if (r.exitCode != 0) throw ProcessException(exe, args, '${r.stderr}', r.exitCode);
  }

  static String _backslashes(String p) => p.replaceAll('/', '\\');

  static String selectParameters(String path) => '/select,"${_backslashes(path)}"';

  /// explorer.exe a sa propre façon de lire ses paramètres : les guillemets doivent
  /// entourer le chemin seul, sinon un nom avec une virgule ouvre « Documents ».
  /// Process.run place les guillemets autrement, d'où l'appel direct à Windows.
  static void _windowsExplorer(String parameters) {
    final shellExecute = DynamicLibrary.open('shell32.dll').lookupFunction<
      IntPtr Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Int32),
      int Function(int, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, int)
    >('ShellExecuteW');
    final code = using((arena) => shellExecute(
      0,
      'open'.toNativeUtf16(allocator: arena),
      'explorer.exe'.toNativeUtf16(allocator: arena),
      parameters.toNativeUtf16(allocator: arena),
      nullptr,
      1, // SW_SHOWNORMAL
    ));
    if (code <= 32) throw Exception('ShellExecute $code'); // 32 et moins : échec
  }
}
