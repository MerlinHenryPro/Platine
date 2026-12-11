import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Une proposition d'infos trouvée en ligne pour un morceau.
class MetadataCandidate {
  final String source; // « MusicBrainz » ou « iTunes »
  final String title;
  final String artist;
  final String? album;
  final String? albumArtist;
  final int? year;
  final int? trackNumber;
  String? genre; // complété depuis iTunes si MusicBrainz n'en a pas
  final int? durationMs;
  final String? coverThumbUrl;
  final List<String> coverUrls; // du meilleur au secours
  final bool isSingle; // sortie en single : reste une cassette en remplissage auto
  double score;

  MetadataCandidate({
    required this.source,
    required this.title,
    required this.artist,
    this.album,
    this.albumArtist,
    this.year,
    this.trackNumber,
    this.genre,
    this.durationMs,
    this.coverThumbUrl,
    this.coverUrls = const [],
    this.isSingle = false,
    this.score = 0,
  });
}

/// Ce qu'on peut deviner d'un nom de fichier ou d'un titre de vidéo.
class GuessedInfo {
  final String title;
  final String? artist;
  const GuessedInfo(this.title, this.artist);
}

/// Recherche des métadonnées en ligne (MusicBrainz + iTunes, sans compte ni clé)
/// et téléchargement des pochettes (Cover Art Archive, iTunes).
class MetadataService {
  static const _userAgent = 'Platine/0.1 (lecteur de musique personnel)';
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = _userAgent;

  // MusicBrainz demande au plus une requête par seconde.
  DateTime _lastMusicBrainz = DateTime.fromMillisecondsSinceEpoch(0);

  void dispose() => _http.close(force: true);

  // ---------- Deviner depuis le nom ----------

  static final _noise = RegExp(
    r'\s*[\(\[][^\)\]]*(official|officiel|video|vidéo|clip|audio|lyrics?|paroles|visuali[sz]er|hd|hq|4k|remaster(ed)?|live session)[^\)\]]*[\)\]]',
    caseSensitive: false,
  );

  /// « 03 - Daft Punk - Get Lucky (Official Video) » -> artiste « Daft Punk », titre « Get Lucky ».
  static GuessedInfo guess(String raw) {
    var s = raw.replaceAll('_', ' ').replaceAll(_noise, '').trim();
    s = s.replaceFirst(RegExp(r'^\d{1,3}\s*[-.\s]\s*'), ''); // numéro de piste
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    final parts = s.split(RegExp(r'\s+[-–—]\s+'));
    if (parts.length >= 2) {
      return GuessedInfo(parts.sublist(1).join(' - ').trim(), parts.first.trim());
    }
    return GuessedInfo(s, null);
  }

  // ---------- Recherche ----------

  /// Cherche sur les deux sources en parallèle et trie par pertinence.
  Future<List<MetadataCandidate>> search({
    required String title,
    String? artist,
    String? album,
    int? durationMs,
  }) async {
    final q = title.trim();
    if (q.isEmpty) return [];
    final a = (artist == null || artist == 'Artiste inconnu') ? null : artist.trim();
    final results = await Future.wait([
      _musicBrainz(q, a, album).catchError((_) => <MetadataCandidate>[]),
      _itunes(q, a).catchError((_) => <MetadataCandidate>[]),
    ]);
    final all = [...results[0], ...results[1]];
    _fillGenresFromItunes(results[0], results[1]);
    for (final c in all) {
      c.score = _score(c, q, a, album, durationMs);
    }
    all.sort((x, y) => y.score.compareTo(x.score));
    return all;
  }

  Future<List<MetadataCandidate>> _musicBrainz(String title, String? artist, String? album) async {
    final wait = const Duration(milliseconds: 1100) - DateTime.now().difference(_lastMusicBrainz);
    if (!wait.isNegative) await Future<void>.delayed(wait);
    _lastMusicBrainz = DateTime.now();

    String esc(String s) => s.replaceAll(RegExp(r'([+\-&|!(){}\[\]^"~*?:\\/])'), r'\$1');
    final parts = ['recording:"${esc(title)}"'];
    if (artist != null) parts.add('artist:"${esc(artist)}"');
    if (album != null && album.trim().isNotEmpty) parts.add('release:"${esc(album)}"');
    final uri = Uri.https('musicbrainz.org', '/ws/2/recording', {
      'query': parts.join(' AND '),
      'fmt': 'json',
      'limit': '10',
    });
    final j = await _getJson(uri);
    final out = <MetadataCandidate>[];
    for (final r in (j['recordings'] as List? ?? [])) {
      final rec = r as Map<String, dynamic>;
      final credit = (rec['artist-credit'] as List? ?? [])
          .map((c) => '${(c as Map)['name']}${c['joinphrase'] ?? ''}')
          .join();
      final releases = (rec['releases'] as List? ?? []).cast<Map<String, dynamic>>();
      // On préfère un album officiel à une compilation.
      releases.sort((x, y) => _releaseRank(x).compareTo(_releaseRank(y)));
      final rel = releases.firstOrNull;
      final rg = rel?['release-group'] as Map<String, dynamic>?;
      final media = (rel?['media'] as List?)?.cast<Map<String, dynamic>>().firstOrNull;
      final trackNo = int.tryParse('${((media?['track'] as List?)?.firstOrNull as Map?)?['number'] ?? ''}');
      final date = (rel?['date'] ?? rec['first-release-date']) as String?;
      final relCredit = (rel?['artist-credit'] as List?)
          ?.map((c) => '${(c as Map)['name']}${c['joinphrase'] ?? ''}')
          .join();
      final tags = (rec['tags'] as List? ?? []).cast<Map<String, dynamic>>()
        ..sort((x, y) => ((y['count'] ?? 0) as int).compareTo((x['count'] ?? 0) as int));
      out.add(MetadataCandidate(
        source: 'MusicBrainz',
        title: rec['title'] as String? ?? title,
        artist: credit.isEmpty ? (artist ?? '') : credit,
        album: rel?['title'] as String?,
        albumArtist: (relCredit != null && relCredit.isNotEmpty && relCredit != credit) ? relCredit : null,
        year: date != null && date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null,
        trackNumber: trackNo,
        genre: tags.isEmpty ? null : _capitalize(tags.first['name'] as String),
        durationMs: rec['length'] as int?,
        isSingle: rg?['primary-type'] == 'Single',
        coverThumbUrl: rg != null ? 'https://coverartarchive.org/release-group/${rg['id']}/front-250' : null,
        coverUrls: [
          if (rel != null) 'https://coverartarchive.org/release/${rel['id']}/front-500',
          if (rg != null) 'https://coverartarchive.org/release-group/${rg['id']}/front-500',
        ],
      ));
    }
    return out;
  }

  /// MusicBrainz n'a souvent pas de genre : on prend celui du même morceau sur iTunes,
  /// sinon celui du même artiste sur iTunes.
  static void _fillGenresFromItunes(List<MetadataCandidate> mb, List<MetadataCandidate> itunes) {
    final withGenre = itunes.where((c) => c.genre != null && c.genre!.isNotEmpty).toList();
    if (withGenre.isEmpty) return;
    for (final c in mb) {
      if (c.genre != null && c.genre!.isNotEmpty) continue;
      MetadataCandidate? best;
      var bestScore = 0.0;
      for (final i in withGenre) {
        final artist = _similarity(c.artist, i.artist);
        if (artist < 0.6) continue;
        final score = artist + _similarity(c.title, i.title);
        if (score > bestScore) {
          best = i;
          bestScore = score;
        }
      }
      if (best != null) c.genre = best.genre;
    }
  }

  static int _releaseRank(Map<String, dynamic> rel) {
    final rg = rel['release-group'] as Map<String, dynamic>?;
    var rank = 0;
    if (rel['status'] != 'Official') rank += 4;
    if (rg?['primary-type'] != 'Album') rank += 1;
    if ((rg?['secondary-types'] as List?)?.isNotEmpty ?? false) rank += 2; // compilation, live…
    return rank;
  }

  Future<List<MetadataCandidate>> _itunes(String title, String? artist) async {
    final uri = Uri.https('itunes.apple.com', '/search', {
      'term': [?artist, title].join(' '),
      'media': 'music',
      'entity': 'song',
      'limit': '10',
    });
    final j = await _getJson(uri);
    final out = <MetadataCandidate>[];
    for (final r in (j['results'] as List? ?? [])) {
      final m = r as Map<String, dynamic>;
      final art = m['artworkUrl100'] as String?;
      final date = m['releaseDate'] as String?;
      final rawAlbum = m['collectionName'] as String?;
      // iTunes nomme les singles « Titre - Single » : on garde le titre seul.
      final album = rawAlbum?.replaceFirst(RegExp(r' - (Single|EP)$'), '');
      out.add(MetadataCandidate(
        source: 'iTunes',
        title: m['trackName'] as String? ?? title,
        artist: m['artistName'] as String? ?? (artist ?? ''),
        album: album,
        albumArtist: m['collectionArtistName'] as String?,
        year: date != null && date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null,
        trackNumber: m['trackNumber'] as int?,
        genre: m['primaryGenreName'] as String?,
        durationMs: m['trackTimeMillis'] as int?,
        isSingle: rawAlbum?.endsWith(' - Single') ?? false,
        coverThumbUrl: art,
        coverUrls: [
          if (art != null) art.replaceFirst('100x100bb', '600x600bb'),
          ?art,
        ],
      ));
    }
    return out;
  }

  /// Pertinence entre 0 et 1 : titre, artiste, album et durée.
  static double _score(MetadataCandidate c, String title, String? artist, String? album, int? durationMs) {
    var s = 0.55 * _similarity(c.title, title);
    if (artist != null) {
      s += 0.3 * _similarity(c.artist, artist);
    } else {
      s += 0.12;
    }
    if (durationMs != null && durationMs > 0 && c.durationMs != null) {
      final diff = (c.durationMs! - durationMs).abs();
      s += diff < 3000 ? 0.15 : (diff < 10000 ? 0.07 : -0.1);
    } else {
      s += 0.05;
    }
    if (album != null && album.isNotEmpty && c.album != null) {
      s += 0.05 * _similarity(c.album!, album);
    }
    if (c.coverUrls.isNotEmpty) s += 0.02;
    return s;
  }

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[àâä]'), 'a')
      .replaceAll(RegExp(r'[éèêë]'), 'e')
      .replaceAll(RegExp(r'[îï]'), 'i')
      .replaceAll(RegExp(r'[ôö]'), 'o')
      .replaceAll(RegExp(r'[ùûü]'), 'u')
      .replaceAll('ç', 'c')
      .replaceAll(RegExp(r'\(feat[^)]*\)|feat\..*$|ft\..*$'), '')
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Similarité par mots communs (indice de Dice), tolérante aux « feat. ».
  static double _similarity(String a, String b) {
    final x = _norm(a), y = _norm(b);
    if (x.isEmpty || y.isEmpty) return 0;
    if (x == y) return 1;
    if (x.contains(y) || y.contains(x)) return 0.85;
    final wa = x.split(' ').toSet(), wb = y.split(' ').toSet();
    return 2 * wa.intersection(wb).length / (wa.length + wb.length);
  }

  static String _capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  // ---------- Réseau ----------

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final req = await _http.getUrl(uri);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final res = await req.close().timeout(const Duration(seconds: 12));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) {
      throw HttpException('HTTP ${res.statusCode}', uri: uri);
    }
    return jsonDecode(body) as Map<String, dynamic>;
  }

  /// Télécharge la première pochette disponible parmi [urls].
  Future<Uint8List?> downloadCover(List<String> urls) async {
    for (final u in urls) {
      try {
        final req = await _http.getUrl(Uri.parse(u));
        final res = await req.close().timeout(const Duration(seconds: 15));
        if (res.statusCode != 200) {
          await res.drain<void>();
          continue;
        }
        final b = BytesBuilder(copy: false);
        await for (final chunk in res.timeout(const Duration(seconds: 20))) {
          b.add(chunk);
        }
        final bytes = b.takeBytes();
        if (bytes.length > 1000) return bytes;
      } catch (_) {
        // On essaie l'adresse suivante.
      }
    }
    return null;
  }
}
