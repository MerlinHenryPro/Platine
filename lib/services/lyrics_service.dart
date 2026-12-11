import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/track.dart';

/// Recherche de paroles en ligne sur LRCLIB (gratuit, sans compte ni clé).
/// On garde le texte simple : les paroles ne défilent pas avec la musique.
class LyricsService {
  static const _userAgent = 'Platine/0.1 (lecteur de musique personnel)';
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = _userAgent;

  void dispose() => _http.close(force: true);

  /// Renvoie les paroles trouvées, ou null.
  Future<String?> find(Track t) async {
    final artist = t.artist == 'Artiste inconnu' ? '' : t.artist;
    // 1. Correspondance exacte (titre + artiste + album + durée).
    if (artist.isNotEmpty) {
      final exact = await _get(
        Uri.https('lrclib.net', '/api/get', {
          'track_name': t.title,
          'artist_name': artist,
          if (t.album != null && t.album!.isNotEmpty) 'album_name': t.album!,
          if (t.durationMs > 0) 'duration': '${(t.durationMs / 1000).round()}',
        }),
      );
      final text = exact is Map<String, dynamic> ? _text(exact) : null;
      if (text != null) return text;
    }
    // 2. Recherche plus large : on prend le résultat le plus proche en durée.
    final found = await _get(
      Uri.https('lrclib.net', '/api/search', {'track_name': t.title, if (artist.isNotEmpty) 'artist_name': artist}),
    );
    if (found is! List) return null;
    final results = found.whereType<Map<String, dynamic>>().where((r) => _text(r) != null).toList();
    if (results.isEmpty) return null;
    if (t.durationMs > 0) {
      final d = t.durationMs / 1000;
      results.sort(
        (a, b) => ((a['duration'] as num? ?? 0) - d).abs().compareTo(((b['duration'] as num? ?? 0) - d).abs()),
      );
      final best = results.first;
      // Plus de 15 s d'écart : probablement pas le bon morceau.
      if (((best['duration'] as num? ?? d) - d).abs() > 15) return null;
    }
    return _text(results.first);
  }

  String? _text(Map<String, dynamic> j) {
    if (j['instrumental'] == true) return '♪ Morceau instrumental';
    final plain = j['plainLyrics'];
    if (plain is String && plain.trim().isNotEmpty) return plain.trim();
    final synced = j['syncedLyrics'];
    if (synced is String && synced.trim().isNotEmpty) {
      // Paroles synchronisées : on retire les repères de temps [mm:ss.xx].
      return synced
          .split('\n')
          .map((l) => l.replaceAll(RegExp(r'\[\d+:\d+(?:[.:]\d+)?\]'), '').trim())
          .join('\n')
          .trim();
    }
    return null;
  }

  Future<Object?> _get(Uri uri) async {
    try {
      final req = await _http.getUrl(uri).timeout(const Duration(seconds: 10));
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      return jsonDecode(await res.transform(utf8.decoder).join());
    } catch (_) {
      return null;
    }
  }
}
