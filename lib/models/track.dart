/// Un morceau de la collection. Stocké en JSON dans library.json.
class Track {
  final String id; // hash du chemin
  final String path;
  String title;
  String artist;
  String? album;
  String? albumArtist;
  int? trackNumber;
  int? year;
  String? genre;
  int durationMs;
  String? coverPath; // pochette extraite des tags, en cache local

  Track({
    required this.id,
    required this.path,
    required this.title,
    required this.artist,
    this.album,
    this.albumArtist,
    this.trackNumber,
    this.year,
    this.genre,
    this.durationMs = 0,
    this.coverPath,
  });

  Duration get duration => Duration(milliseconds: durationMs);

  /// Un morceau sans album est rangé comme cassette.
  bool get isLoose => album == null || album!.trim().isEmpty;

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'title': title,
        'artist': artist,
        'album': album,
        'albumArtist': albumArtist,
        'trackNumber': trackNumber,
        'year': year,
        'genre': genre,
        'durationMs': durationMs,
        'coverPath': coverPath,
      };

  factory Track.fromJson(Map<String, dynamic> j) => Track(
        id: j['id'] as String,
        path: j['path'] as String,
        title: j['title'] as String? ?? 'Sans titre',
        artist: j['artist'] as String? ?? 'Artiste inconnu',
        album: j['album'] as String?,
        albumArtist: j['albumArtist'] as String?,
        trackNumber: j['trackNumber'] as int?,
        year: j['year'] as int?,
        genre: j['genre'] as String?,
        durationMs: j['durationMs'] as int? ?? 0,
        coverPath: j['coverPath'] as String?,
      );
}
