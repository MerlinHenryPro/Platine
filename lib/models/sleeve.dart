import 'track.dart';

enum SleeveKind { album, playlist }

/// Une pochette de vinyle posée sur une étagère : un album ou une playlist.
class Sleeve {
  final String id;
  final SleeveKind kind;
  String title;
  String subtitle;
  final List<Track> tracks;

  Sleeve({
    required this.id,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.tracks,
  });

  /// La pochette : celle du premier morceau qui en a une.
  String? get coverPath {
    for (final t in tracks) {
      if (t.coverPath != null) return t.coverPath;
    }
    return null;
  }
}

/// Playlist créée par l'utilisateur (persistée par ids de morceaux).
class Playlist {
  final String id;
  String name;
  final List<String> trackIds;

  Playlist({required this.id, required this.name, List<String>? trackIds})
      : trackIds = trackIds ?? [];

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'trackIds': trackIds};

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: j['id'] as String,
        name: j['name'] as String,
        trackIds: (j['trackIds'] as List).cast<String>(),
      );
}
