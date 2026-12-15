import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/sleeve.dart';
import '../../models/track.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import 'alpha_index.dart';

String normSort(String? s) => (s ?? '').toLowerCase().trim();

/// Tri d'un onglet : clé choisie + sens, mémorisés dans les préférences.
class SortSpec {
  final String key;
  final bool desc;
  const SortSpec(this.key, this.desc);

  static SortSpec of(LibraryService lib, String tab, String def) =>
      SortSpec(lib.pref<String>('sort.$tab') ?? def, lib.pref<bool>('desc.$tab') ?? false);

  List<T> apply<T>(List<T> list, Map<String, Comparable<Object?> Function(T)> keys) {
    final k = keys[key] ?? keys.values.first;
    list.sort((a, b) {
      final r = k(a).compareTo(k(b));
      return desc ? -r : r;
    });
    return list;
  }
}

/// Barre au-dessus d'une liste : nombre d'éléments, action, menu de tri.
class SortBar extends StatelessWidget {
  final String tab;
  final String count;
  final Map<String, String> options; // clé → libellé
  final String def;
  final Widget? action;

  /// Proposer d'afficher / masquer l'index alphabétique.
  final bool alpha;
  const SortBar({
    required this.tab,
    required this.count,
    required this.options,
    required this.def,
    this.action,
    this.alpha = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.read<LibraryService>();
    final sort = SortSpec.of(lib, tab, def);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
      child: Row(
        children: [
          ?action,
          if (action != null) const SizedBox(width: 10),
          Expanded(
            child: Text(
              count,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.body(14, color: theme.paper.withValues(alpha: 0.6)),
            ),
          ),
          PopupMenuButton<String>(
            color: const Color(0xFF2A201B),
            tooltip: 'Trier',
            onSelected: (k) async {
              if (k == '_desc') {
                await lib.setPref('desc.$tab', !sort.desc);
              } else if (k == '_alpha') {
                await lib.setPref('alphaIndex', !alphaIndexEnabled(lib));
              } else {
                await lib.setPref('sort.$tab', k);
              }
            },
            itemBuilder: (_) => [
              for (final e in options.entries)
                CheckedPopupMenuItem(value: e.key, checked: sort.key == e.key, child: Text(e.value)),
              const PopupMenuDivider(),
              CheckedPopupMenuItem(value: '_desc', checked: sort.desc, child: const Text('Ordre décroissant')),
              if (alpha)
                CheckedPopupMenuItem(
                  value: '_alpha',
                  checked: alphaIndexEnabled(lib),
                  child: const Text('Défilement alphabétique (A-Z)'),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(options[sort.key] ?? options.values.first, style: theme.body(14, weight: FontWeight.w600)),
                  const SizedBox(width: 4),
                  Icon(
                    sort.desc ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                    size: 16,
                    color: theme.paper,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tris proposés pour une liste de titres.
const trackSortLabels = {
  'title': 'Titre',
  'artist': 'Artiste',
  'album': 'Nom de l\'album',
  'albumArtist': 'Artiste de l\'album',
  'trackNumber': 'Numéro de piste',
  'added': 'Date d\'ajout',
  'year': 'Année',
  'duration': 'Durée',
  'genre': 'Genre',
  'file': 'Nom du fichier',
};

String _n4(int? n) => (n ?? 9999).toString().padLeft(4, '0');

final Map<String, Comparable<Object?> Function(Track)> trackSortKeys = {
  'title': (t) => normSort(t.title),
  'artist': (t) => '${normSort(t.artist)}\u0000${normSort(t.album)}\u0000${_n4(t.trackNumber)}',
  'album': (t) => '${normSort(t.album)}\u0000${_n4(t.trackNumber)}\u0000${normSort(t.title)}',
  'albumArtist': (t) => '${normSort(t.albumArtist ?? t.artist)}\u0000${normSort(t.album)}\u0000${_n4(t.trackNumber)}',
  'trackNumber': (t) => '${_n4(t.trackNumber)}\u0000${normSort(t.title)}',
  'added': (t) => t.addedAt,
  'year': (t) => t.year ?? 0,
  'duration': (t) => t.durationMs,
  'genre': (t) => '${normSort(t.genre)}\u0000${normSort(t.artist)}\u0000${normSort(t.title)}',
  'file': (t) => normSort(t.path.split(RegExp(r'[/\\]')).last),
};

/// Trie une liste de titres selon le tri mémorisé pour [tab].
List<Track> sortTracks(LibraryService lib, String tab, List<Track> tracks, {String def = 'title'}) {
  final spec = SortSpec.of(lib, tab, def);
  if (spec.key == 'custom') return spec.desc ? tracks.reversed.toList() : List.of(tracks);
  return spec.apply<Track>(List.of(tracks), trackSortKeys);
}

/// Tris proposés pour les albums.
const albumSortLabels = {
  'title': 'Nom de l\'album',
  'artist': 'Artiste',
  'year': 'Année',
  'added': 'Date d\'ajout',
  'count': 'Nombre de titres',
  'duration': 'Durée',
  'genre': 'Genre',
};

String _albumGenre(Sleeve s) => s.tracks.map((t) => t.genre).whereType<String>().firstOrNull ?? '';

final Map<String, Comparable<Object?> Function(Sleeve)> albumSortKeys = {
  'title': (s) => normSort(s.title),
  'artist': (s) => '${normSort(s.subtitle)}\u0000${_n4(s.year)}\u0000${normSort(s.title)}',
  'year': (s) => '${_n4(s.year)}\u0000${normSort(s.title)}',
  'added': (s) => s.addedAt,
  'count': (s) => s.tracks.length,
  'duration': (s) => s.duration.inMilliseconds,
  'genre': (s) => '${normSort(_albumGenre(s))}\u0000${normSort(s.subtitle)}',
};

/// Nom servant à l'index alphabétique pour le tri [key] (null : tri non alphabétique).
String? Function(Track)? trackAlphaName(String key) => switch (key) {
  'title' => (t) => t.title,
  'artist' => (t) => t.artist,
  'album' => (t) => t.album,
  'albumArtist' => (t) => t.albumArtistOrArtist,
  'genre' => (t) => t.genre,
  'file' => (t) => t.path.split(RegExp(r'[/\\]')).last,
  _ => null,
};
