import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/track.dart';

/// La lecture telle qu'on la retrouve au lancement suivant.
class SavedPlayback {
  /// Les places de la file, dans l'ordre de lecture ([upNext] : « à suivre »).
  final List<({Track track, bool upNext})> entries;
  final List<Track> pending;

  /// La liste d'origine (album, playlist…), dans son ordre normal.
  final List<Track> context;
  final String label;
  final bool shuffle;
  final String repeat;

  /// Place du titre en cours dans [entries].
  final int index;
  final Duration position;

  const SavedPlayback({
    required this.entries,
    this.pending = const [],
    this.context = const [],
    this.label = '',
    this.shuffle = false,
    this.repeat = 'none',
    this.index = 0,
    this.position = Duration.zero,
  });
}

/// Garde la file de lecture et l'avancée du titre en cours sur le disque : une mise
/// à jour (ou Android) ferme l'appli sans prévenir, et tout était perdu.
///
/// Deux fichiers : la file (grosse, écrite quand elle change) et la position
/// (minuscule, écrite toutes les quelques secondes pendant la lecture).
class PlaybackStore {
  final Directory dir;

  /// Morceau de la bibliothèque portant cet identifiant.
  final Track? Function(String id) lookup;
  PlaybackStore(this.dir, this.lookup);

  File get _queueFile => File('${dir.path}/lecture.json');
  File get _positionFile => File('${dir.path}/lecture_position.json');
  String? _lastPosition;

  /// Une écriture à la fois.
  Future<void> _writes = Future.value();

  Future<void> _write(File f, String text) => _writes = _writes.then((_) async {
        try {
          // Fichier temporaire puis renommage : jamais de fichier à moitié écrit.
          final tmp = File('${f.path}.tmp');
          await tmp.writeAsString(text, flush: true);
          await tmp.rename(f.path);
        } catch (e) {
          debugPrint('Lecture non enregistrée : $e');
        }
      });

  Future<void> saveQueue(SavedPlayback s) {
    // Chaque morceau est écrit une seule fois, les listes ne contiennent que son numéro.
    final table = <Object>[];
    final numbers = <String, int>{};
    int number(Track t) => numbers.putIfAbsent(t.path, () {
          // Un morceau lu depuis un autre appareil n'est pas dans la bibliothèque.
          table.add(t.path.startsWith('http') ? t.toJson() : t.id);
          return table.length - 1;
        });
    final json = {
      'entries': [for (final e in s.entries) number(e.track)],
      'upNext': [for (final (i, e) in s.entries.indexed) if (e.upNext) i],
      'pending': s.pending.map(number).toList(),
      'context': s.context.map(number).toList(),
      'tracks': table,
      'label': s.label,
      'shuffle': s.shuffle,
      'repeat': s.repeat,
    };
    return _write(_queueFile, jsonEncode(json));
  }

  Future<void> savePosition(int index, Track track, Duration position) {
    final text = jsonEncode({'index': index, 'id': track.id, 'ms': position.inMilliseconds});
    if (text == _lastPosition) return _writes;
    _lastPosition = text;
    return _write(_positionFile, text);
  }

  static Future<Map<String, dynamic>?> _read(File f) async {
    try {
      return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null; // absent ou illisible
    }
  }

  /// null s'il n'y a rien à reprendre.
  Future<SavedPlayback?> load() async {
    final q = await _read(_queueFile);
    if (q == null) return null;
    final p = await _read(_positionFile) ?? const {};
    try {
      final table = [
        for (final t in q['tracks'] as List)
          t is String ? lookup(t) : Track.fromJson((t as Map).cast<String, dynamic>()),
      ];
      List<Track> list(String key) => [for (final n in q[key] as List) ?table[n as int]];

      final saved = (q['entries'] as List).cast<int>();
      final upNext = (q['upNext'] as List).toSet();
      final id = p['id'] as String?;
      var current = p['index'] as int? ?? 0;
      var position = Duration(milliseconds: p['ms'] as int? ?? 0);
      // Appli fermée entre l'écriture des deux fichiers : la file a pu se décaler,
      // on prend la place du même titre la plus proche.
      bool same(int i) => i >= 0 && i < saved.length && table[saved[i]]?.id == id;
      if (!same(current)) {
        final places = [for (var i = 0; i < saved.length; i++) if (same(i)) i]
          ..sort((a, b) => (a - current).abs().compareTo((b - current).abs()));
        if (places.isEmpty) {
          position = Duration.zero; // titre supprimé : on reprend au suivant
        } else {
          current = places.first;
        }
      }

      final entries = <({Track track, bool upNext})>[];
      var index = 0;
      for (final (i, n) in saved.indexed) {
        if (i == current) index = entries.length;
        final t = table[n];
        if (t != null) entries.add((track: t, upNext: upNext.contains(i)));
      }
      if (entries.isEmpty) return null;
      return SavedPlayback(
        entries: entries,
        pending: list('pending'),
        context: list('context'),
        label: q['label'] as String? ?? '',
        shuffle: q['shuffle'] as bool? ?? false,
        repeat: q['repeat'] as String? ?? 'none',
        index: index.clamp(0, entries.length - 1),
        position: position,
      );
    } catch (e) {
      debugPrint('Lecture précédente illisible : $e');
      return null;
    }
  }
}
