import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Dernier plantage : écrit par MainActivity (erreurs natives) et par main.dart
/// (erreurs Dart non rattrapées), affiché dans Réglages.
class CrashLog {
  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}crash.txt');
  }

  static Future<String?> read() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      final t = (await f.readAsString()).trim();
      return t.isEmpty ? null : t;
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(Object error, StackTrace? stack) async {
    try {
      final f = await _file();
      await f.writeAsString('${DateTime.now()} [Dart]\n$error\n${stack ?? ''}');
    } catch (_) {}
  }

  static Future<void> clear() async {
    final f = await _file();
    if (await f.exists()) await f.delete();
  }
}
