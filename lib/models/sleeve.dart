import 'track.dart';

enum SleeveKind { album, playlist }

/// Une pochette de vinyle posée sur une étagère : un album ou une playlist.
class Sleeve {
  final String id;
  final SleeveKind kind;
  String title;
  String subtitle;
  final List<Track> tracks;
  /// Emoji d'une playlist (sert de pochette quand il n'y a pas d'image).
  final String? emoji;

  Sleeve({
    this.emoji,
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

  int? get year => tracks.map((t) => t.year).whereType<int>().fold<int?>(null, (a, b) => a == null || b < a ? b : a);
  int get addedAt => tracks.fold(0, (a, t) => t.addedAt > a ? t.addedAt : a);
  Duration get duration => tracks.fold(Duration.zero, (a, t) => a + t.duration);
}

/// Playlist créée par l'utilisateur (persistée par ids de morceaux).
class Playlist {
  final String id;
  String name;
  String? emoji;
  final int createdAt;
  final List<String> trackIds;

  Playlist({required this.id, required this.name, this.emoji, int? createdAt, List<String>? trackIds})
      : trackIds = trackIds ?? [],
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'emoji': emoji, 'createdAt': createdAt, 'trackIds': trackIds};

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: j['id'] as String,
        name: j['name'] as String,
        emoji: j['emoji'] as String?,
        createdAt: j['createdAt'] as int? ?? (int.tryParse(j['id'] as String? ?? '') ?? 0) ~/ 1000,
        trackIds: (j['trackIds'] as List).cast<String>(),
      );
}
