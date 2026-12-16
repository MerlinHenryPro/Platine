import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

/// Couleur la plus présente de chaque pochette, pour teinter le boîtier des
/// cassettes et leur tranche dans le rack.
///
/// Calculée une fois par pochette (image réduite à 32 px, histogramme de
/// couleurs), gardée en mémoire et dans cover_colors.json.
class CoverColors {
  CoverColors._();

  static final Map<String, Color?> _cache = {};
  static final Map<String, Future<Color?>> _pending = {};
  static final ValueNotifier<int> changed = ValueNotifier(0);
  static File? _file;
  static Timer? _saveTimer;
  static bool _loaded = false;

  /// Couleur déjà connue (null si pas encore calculée ou pochette absente).
  static Color? peek(String? path) => path == null ? null : _cache[path];

  static Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}/cover_colors.json');
      if (await _file!.exists()) {
        final m = jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
        m.forEach((k, v) => _cache.putIfAbsent(k, () => v is int ? Color(v) : null));
      }
    } catch (_) {
      // Fichier illisible : on recalculera.
    }
  }

  /// Couleur dominante de la pochette [path] (calculée si besoin).
  static Future<Color?> of(String? path) async {
    if (path == null) return null;
    if (_cache.containsKey(path)) return _cache[path];
    await _load();
    if (_cache.containsKey(path)) return _cache[path];
    return _pending[path] ??= _compute(path).then((c) {
      _cache[path] = c;
      _pending.remove(path);
      changed.value++;
      _scheduleSave();
      return c;
    });
  }

  static void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), () async {
      final f = _file;
      if (f == null) return;
      try {
        await f.writeAsString(jsonEncode({for (final e in _cache.entries) e.key: e.value?.toARGB32()}));
      } catch (_) {}
    });
  }

  /// Pochettes décodées en même temps : en faisant défiler un long rack,
  /// chaque tranche visible lançait son décodage, tous à la fois.
  static int _running = 0;
  static final List<Completer<void>> _waiting = [];

  static Future<Color?> _compute(String path) async {
    if (_running >= 2) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    _running++;
    try {
      return await _decode(path);
    } finally {
      _running--;
      if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
    }
  }

  static Future<Color?> _decode(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 32, targetHeight: 32);
      final frame = await codec.getNextFrame();
      codec.dispose();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      frame.image.dispose();
      if (data == null) return null;
      return dominant(data.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  /// Couleur la plus présente d'une image RGBA : histogramme sur 4 bits par
  /// canal, puis moyenne des pixels de la case la plus remplie. Les pixels
  /// presque gris comptent un peu moins, pour qu'un fond blanc ou noir
  /// ne l'emporte pas sur une vraie couleur de même importance.
  @visibleForTesting
  static Color? dominant(List<int> rgba) {
    final counts = <int, double>{};
    final sums = <int, List<int>>{};
    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2], a = rgba[i + 3];
      if (a < 128) continue;
      final key = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4);
      final maxC = [r, g, b].reduce((x, y) => x > y ? x : y);
      final minC = [r, g, b].reduce((x, y) => x < y ? x : y);
      final saturated = maxC - minC > 40;
      counts[key] = (counts[key] ?? 0) + (saturated ? 1.0 : 0.8);
      final s = sums.putIfAbsent(key, () => [0, 0, 0, 0]);
      s[0] += r;
      s[1] += g;
      s[2] += b;
      s[3]++;
    }
    if (counts.isEmpty) return null;
    final best = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    final s = sums[best]!;
    return Color.fromARGB(255, s[0] ~/ s[3], s[1] ~/ s[3], s[2] ~/ s[3]);
  }
}

/// Reconstruit [builder] quand la couleur de la pochette [path] est connue.
class CoverColorBuilder extends StatefulWidget {
  final String? path;
  final Widget Function(BuildContext context, Color? color) builder;
  const CoverColorBuilder({super.key, required this.path, required this.builder});

  @override
  State<CoverColorBuilder> createState() => _CoverColorBuilderState();
}

class _CoverColorBuilderState extends State<CoverColorBuilder> {
  Color? _color;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(CoverColorBuilder old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _fetch();
  }

  void _fetch() {
    final path = widget.path;
    _color = CoverColors.peek(path);
    if (_color != null || path == null) return;
    CoverColors.of(path).then((c) {
      if (mounted && widget.path == path && c != _color) setState(() => _color = c);
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _color);
}
