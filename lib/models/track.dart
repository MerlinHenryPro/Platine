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
  int addedAt; // date d'ajout (ms depuis 1970), pour le tri « Date d'ajout »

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
    int? addedAt,
  }) : addedAt = addedAt ?? DateTime.now().millisecondsSinceEpoch;

  Duration get duration => Duration(milliseconds: durationMs);

  /// Un morceau sans album est rangé comme cassette.
  /// Les « albums » que le téléphone met par défaut (nom du dossier Download…)
  /// ne sont pas de vrais albums : ces morceaux restent des cassettes.
  bool get isLoose => album == null || album!.trim().isEmpty || isPlaceholderAlbum(album!);

  static const _placeholderAlbums = {
    'download', 'downloads', 'téléchargement', 'téléchargements', 'telechargement', 'telechargements',
    'music', 'musique', 'musiques', 'audio', 'audios', 'media', 'sounds', 'sons',
    'unknown', 'unknown album', '<unknown>', 'album inconnu', 'sans album', 'no album',
    'recordings', 'enregistrements', 'whatsapp audio', 'telegram audio', 'bluetooth', 'snaptube', 'ytmp3',
    'documents', 'sdcard', 'internal storage', 'stockage interne', '0',
  };

  static bool isPlaceholderAlbum(String album) =>
      _placeholderAlbums.contains(album.trim().toLowerCase().replaceAll(RegExp(r'^\[|\]$'), ''));

  /// Identifiant de la pochette d'album qui contient ce morceau (null si cassette).
  String? get albumSleeveId => isLoose ? null : 'album:$albumGroupKey';

  /// Artiste de l'album s'il est renseigné, sinon artiste du morceau.
  String get albumArtistOrArtist => (albumArtist?.trim().isNotEmpty ?? false) ? albumArtist!.trim() : artist.trim();

  /// Regroupement en album : nom de l'album + artiste de l'album (jamais la pochette).
  String? get albumGroupKey => isLoose ? null : '${albumKey(album!)}\u0000${albumKey(albumArtistOrArtist)}';

  /// Forme normalisée d'un nom : sans casse ni espaces superflus.
  static String albumKey(String album) => album.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Dossier du fichier (« Réseau local » pour un morceau d'un autre appareil).
  String get folder {
    if (path.startsWith('http')) return 'Réseau local';
    final i = path.lastIndexOf(RegExp(r'[/\\]'));
    return i <= 0 ? path : path.substring(0, i);
  }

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
    'addedAt': addedAt,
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
    addedAt: j['addedAt'] as int? ?? 0,
  );
}
