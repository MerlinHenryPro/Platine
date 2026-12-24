import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';

/// Une info d'un morceau qu'on peut écrire (ou non) dans son fichier.
enum TagField {
  title('Titre'),
  artist('Artiste'),
  album('Album'),
  albumArtist('Artiste de l\'album'),
  trackNumber('N° de piste'),
  year('Année'),
  genre('Genre'),
  cover('Pochette');

  final String label;
  const TagField(this.label);
}

/// Ce qu'on écrit dans un fichier : seuls les champs de [fields] sont touchés,
/// tout le reste du fichier (autres infos, paroles…) est gardé tel quel.
/// Un champ présent dans [fields] mais sans valeur est effacé du fichier.
class TagEdit {
  final Set<TagField> fields;
  final String? title, artist, album, albumArtist, genre;
  final int? trackNumber, year;
  final Uint8List? cover;

  /// Paroles à ajouter (fichier tout juste converti) ; null = celles du fichier sont gardées.
  final String? lyrics;

  const TagEdit(
    this.fields, {
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.trackNumber,
    this.year,
    this.genre,
    this.cover,
    this.lyrics,
  });

  bool has(TagField f) => fields.contains(f);
}

/// Format dans lequel Platine ne sait pas écrire (OGG, Opus, AAC brut…).
class UnsupportedTagFormat implements Exception {
  final String message;
  const UnsupportedTagFormat(this.message);
  @override
  String toString() => message;
}

bool _isPng(Uint8List b) => b.length > 4 && b[0] == 0x89 && b[1] == 0x50;

/// Écrit les tags dans [file]. À appeler hors du fil de l'interface.
/// Le fichier d'origine n'est remplacé qu'une fois le nouveau écrit en entier.
void writeTagsToFile(File file, TagEdit edit) {
  if (!file.existsSync()) throw const FileSystemException('fichier introuvable');
  if (edit.fields.isEmpty) return;
  final raf = file.openSync();
  final Uint8List head;
  try {
    head = raf.readSync(12);
  } finally {
    raf.closeSync();
  }
  String at(int from, int to) => head.length < to ? '' : latin1.decode(head.sublist(from, to));

  if (at(4, 8) == 'ftyp') return _writeMp4(file, edit);
  if (at(0, 4) == 'OggS') {
    throw const UnsupportedTagFormat('écrire dans un fichier OGG ou Opus n\'est pas possible');
  }
  final id3 = at(0, 3) == 'ID3';
  // Trame MPEG « Layer » I, II ou III ; Layer 0 = AAC brut, qui n'a pas de tags.
  final mpeg = head.length > 1 && head[0] == 0xFF && head[1] & 0xE0 == 0xE0 && head[1] & 0x06 != 0;
  if (at(0, 4) == 'RIFF') {
    // audio_metadata_reader 1.8.1 abîme le son des WAV en y écrivant : on n'y touche pas.
    throw const UnsupportedTagFormat('écrire dans un fichier WAV n\'est pas possible');
  }
  if (at(0, 4) == 'fLaC') return _writeFlac(file, edit);
  if (id3 || mpeg || file.path.toLowerCase().endsWith('.mp3')) return _writeMp3(file, edit);
  throw const UnsupportedTagFormat('ce format n\'accepte pas l\'écriture des infos');
}

/// Remplace [file] par ce que [write] produit, d'un seul coup.
void _replace(File file, void Function(RandomAccessFile out) write) {
  final tmp = File('${file.path}.tmp');
  try {
    final out = tmp.openSync(mode: FileMode.write);
    try {
      write(out);
      out.flushSync();
    } finally {
      out.closeSync();
    }
    tmp.renameSync(file.path);
  } finally {
    if (tmp.existsSync()) tmp.deleteSync();
  }
}

void _copyRange(RandomAccessFile src, RandomAccessFile out, int start, int end) {
  src.setPositionSync(start);
  var left = end - start;
  while (left > 0) {
    final chunk = src.readSync(left < 1 << 20 ? left : 1 << 20);
    if (chunk.isEmpty) throw const FileSystemException('lecture incomplète');
    out.writeFromSync(chunk);
    left -= chunk.length;
  }
}

// ---------- Tags ID3 inhabituels : audio_metadata_reader ----------

void _writeWithPackage(File file, TagEdit e) {
  updateMetadata(file, (m) {
    if (e.has(TagField.title)) m.setTitle(e.title);
    if (e.has(TagField.artist)) m.setArtist(e.artist);
    if (e.has(TagField.album)) m.setAlbum(e.album);
    if (e.has(TagField.albumArtist) && m is Mp3Metadata) m.bandOrOrchestra = e.albumArtist;
    if (e.has(TagField.trackNumber)) m.setTrackNumber(e.trackNumber);
    if (e.has(TagField.year)) m.setYear(e.year == null ? null : DateTime(e.year!));
    if (e.has(TagField.genre)) m.setGenres([?e.genre]);
    if (e.has(TagField.cover)) {
      final c = e.cover;
      m.setPictures([
        if (c != null) Picture(c, _isPng(c) ? 'image/png' : 'image/jpeg', PictureType.coverFront),
      ]);
    }
  });
}

/// La bibliothèque ne dit rien quand elle n'a pas pu écrire : on relit
/// le fichier pour en être sûr.
void _verify(File file, TagEdit e) {
  final m = readMetadata(file, getImage: e.has(TagField.cover));
  final missing = [
    if (e.has(TagField.title) && e.title != null && m.title != e.title) TagField.title,
    if (e.has(TagField.artist) && e.artist != null && m.artist == null) TagField.artist,
    if (e.has(TagField.album) && e.album != null && m.album != e.album) TagField.album,
    if (e.has(TagField.trackNumber) && e.trackNumber != null && m.trackNumber != e.trackNumber) TagField.trackNumber,
    if (e.has(TagField.year) && e.year != null && m.year?.year != e.year) TagField.year,
    if (e.has(TagField.genre) && e.genre != null && m.genres.isEmpty) TagField.genre,
    if (e.has(TagField.cover) && e.cover != null && m.pictures.isEmpty) TagField.cover,
  ];
  if (missing.isNotEmpty) {
    throw UnsupportedTagFormat(
        'ce fichier n\'accepte pas : ${missing.map((f) => f.label.toLowerCase()).join(', ')}');
  }
}

// ---------- MP3 (ID3v2.3 et 2.4) ----------

class _Frame {
  final String id;
  final Uint8List flags; // 2 octets, gardés tels quels
  final Uint8List body;
  _Frame(this.id, this.flags, this.body);
}

int _syncsafe(Uint8List b, int o) => b[o] << 21 | b[o + 1] << 14 | b[o + 2] << 7 | b[o + 3];
Uint8List _toSyncsafe(int v) =>
    Uint8List.fromList([v >> 21 & 0x7F, v >> 14 & 0x7F, v >> 7 & 0x7F, v & 0x7F]);
Uint8List _u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v);

/// Cadres d'un tag ID3v2.3/2.4 (sans son en-tête), ou null s'il est mal formé.
List<_Frame>? _parseFrames(Uint8List tag, int version) {
  final out = <_Frame>[];
  final data = ByteData.sublistView(tag);
  var o = 0;
  while (o + 10 <= tag.length && tag[o] != 0) {
    final id = latin1.decode(tag.sublist(o, o + 4));
    if (!RegExp(r'^[A-Z0-9 ]{4}$').hasMatch(id)) return null;
    if (version == 4 && tag.sublist(o + 4, o + 8).any((b) => b > 0x7F)) return null;
    final size = version == 4 ? _syncsafe(tag, o + 4) : data.getUint32(o + 4);
    if (o + 10 + size > tag.length) return null;
    out.add(_Frame(id, tag.sublist(o + 8, o + 10), tag.sublist(o + 10, o + 10 + size)));
    o += 10 + size;
  }
  return out;
}

void _writeMp3(File file, TagEdit e) {
  final src = file.openSync();
  try {
    final length = src.lengthSync();
    var audioStart = 0;
    var version = 3; // sans tag existant : ID3v2.3, lu partout (Explorateur Windows compris)
    var frames = <_Frame>[];
    var edit = e;

    final h = src.readSync(10);
    if (h.length == 10 && h[0] == 0x49 && h[1] == 0x44 && h[2] == 0x33) {
      final size = _syncsafe(h, 6);
      // Désynchronisation, en-tête étendu, ID3v2.2… : cas rares laissés à la bibliothèque.
      final simple = (h[3] == 3 || h[3] == 4) && h[5] == 0 && 10 + size <= length;
      final parsed = simple ? _parseFrames(src.readSync(size), h[3]) : null;
      if (parsed == null) {
        src.closeSync();
        _writeWithPackage(file, e);
        _verify(file, e);
        return;
      }
      version = h[3];
      frames = parsed;
      audioStart = 10 + size;
    } else {
      edit = _withId3v1(src, length, e);
    }

    final tag = _buildId3(frames, version, edit);
    _replace(file, (out) {
      out.writeFromSync(tag);
      _copyRange(src, out, audioStart, length);
      // Windows refuse de remplacer un fichier encore ouvert.
      src.closeSync();
    });
  } finally {
    try {
      src.closeSync();
    } on FileSystemException {
      // Déjà fermé.
    }
  }
}

/// Un vieux tag ID3v1 (fin du fichier) serait masqué par le nouveau tag :
/// on y reporte les infos qu'on ne modifie pas.
TagEdit _withId3v1(RandomAccessFile src, int length, TagEdit e) {
  if (length < 128) return e;
  src.setPositionSync(length - 128);
  final b = src.readSync(128);
  if (latin1.decode(b.sublist(0, 3)) != 'TAG') return e;
  String? text(int from, int len) {
    final raw = b.sublist(from, from + len);
    final end = raw.indexOf(0);
    final s = latin1.decode(end < 0 ? raw : raw.sublist(0, end)).trim();
    return s.isEmpty ? null : s;
  }

  final old = {
    TagField.title: text(3, 30),
    TagField.artist: text(33, 30),
    TagField.album: text(63, 30),
    TagField.year: int.tryParse(text(93, 4) ?? ''),
    TagField.trackNumber: b[125] == 0 && b[126] != 0 ? b[126] : null,
  };
  T? pick<T>(TagField f, T? value) => e.has(f) ? value : old[f] as T?;
  return TagEdit(
    {...e.fields, for (final o in old.entries) if (o.value != null) o.key},
    title: pick(TagField.title, e.title),
    artist: pick(TagField.artist, e.artist),
    album: pick(TagField.album, e.album),
    year: pick(TagField.year, e.year),
    trackNumber: pick(TagField.trackNumber, e.trackNumber),
    albumArtist: e.albumArtist,
    genre: e.genre,
    cover: e.cover,
  );
}

Uint8List _buildId3(List<_Frame> old, int version, TagEdit e) {
  final replaced = <String>{
    if (e.has(TagField.title)) 'TIT2',
    if (e.has(TagField.artist)) 'TPE1',
    if (e.has(TagField.album)) 'TALB',
    if (e.has(TagField.albumArtist)) 'TPE2',
    if (e.has(TagField.trackNumber)) 'TRCK',
    if (e.has(TagField.year)) ...['TYER', 'TDRC', 'TDAT', 'TIME'],
    if (e.has(TagField.genre)) 'TCON',
    if (e.lyrics != null) 'USLT',
  };
  bool dropped(_Frame f) {
    if (replaced.contains(f.id)) return true;
    if (f.id != 'APIC' || !e.has(TagField.cover)) return false;
    if (e.cover == null) return true;
    // On remplace la pochette avant ; un dos ou un livret restent en place.
    final mimeEnd = f.body.indexOf(0, 1);
    final type = mimeEnd < 0 || mimeEnd + 1 >= f.body.length ? 3 : f.body[mimeEnd + 1];
    return type == 3 || type == 0;
  }

  Uint8List text(String s) {
    if (version == 4) return Uint8List.fromList([3, ...utf8.encode(s)]);
    if (s.codeUnits.every((c) => c < 256)) return Uint8List.fromList([0, ...latin1.encode(s)]);
    return Uint8List.fromList([1, 0xFF, 0xFE, for (final c in s.codeUnits) ...[c & 0xFF, c >> 8]]);
  }

  final out = <_Frame>[];
  void add(String id, String? value) {
    if (value != null) out.add(_Frame(id, Uint8List(2), text(value)));
  }

  if (e.has(TagField.title)) add('TIT2', e.title);
  if (e.has(TagField.artist)) add('TPE1', e.artist);
  if (e.has(TagField.album)) add('TALB', e.album);
  if (e.has(TagField.albumArtist)) add('TPE2', e.albumArtist);
  if (e.has(TagField.trackNumber) && e.trackNumber != null) {
    // « 3/12 » : le nombre total de pistes est gardé.
    final before = old.where((f) => f.id == 'TRCK').firstOrNull?.body;
    final total = before == null
        ? null
        : RegExp(r'/(\d+)').firstMatch(latin1.decode(before).replaceAll('\u0000', ''))?.group(1);
    add('TRCK', total == null ? '${e.trackNumber}' : '${e.trackNumber}/$total');
  }
  if (e.has(TagField.year)) add(version == 4 ? 'TDRC' : 'TYER', e.year?.toString().padLeft(4, '0'));
  if (e.has(TagField.genre)) add('TCON', e.genre);
  if (e.lyrics != null) {
    // Encodage, langue inconnue, description vide, puis les paroles.
    final units = e.lyrics!.codeUnits;
    out.add(_Frame('USLT', Uint8List(2), Uint8List.fromList(version == 4
        ? [3, ...latin1.encode('und'), 0, ...utf8.encode(e.lyrics!)]
        : [1, ...latin1.encode('und'), 0xFF, 0xFE, 0, 0, 0xFF, 0xFE, for (final c in units) ...[c & 0xFF, c >> 8]])));
  }
  final c = e.cover;
  if (e.has(TagField.cover) && c != null) {
    final head = [0, ...latin1.encode(_isPng(c) ? 'image/png' : 'image/jpeg'), 0, 3, 0];
    out.add(_Frame('APIC', Uint8List(2), (BytesBuilder()..add(head)..add(c)).takeBytes()));
  }
  out.addAll(old.where((f) => !dropped(f)));

  final body = BytesBuilder(copy: false);
  for (final f in out) {
    body
      ..add(latin1.encode(f.id))
      ..add(version == 4 ? _toSyncsafe(f.body.length) : _u32(f.body.length))
      ..add(f.flags)
      ..add(f.body);
  }
  final size = body.length;
  if (size >= 1 << 28) throw const UnsupportedTagFormat('pochette trop lourde');
  return (BytesBuilder(copy: false)
        ..add(Uint8List.fromList([0x49, 0x44, 0x33, version, 0, 0]))
        ..add(_toSyncsafe(size))
        ..add(body.takeBytes()))
      .takeBytes();
}

// ---------- MP4 / M4A ----------

class _Box {
  final String type;
  final int start; // dans son conteneur, en-tête compris
  final int header;
  final int end;
  _Box(this.type, this.start, this.header, this.end);
}

List<_Box> _boxes(Uint8List d, [int from = 0]) {
  final out = <_Box>[];
  final data = ByteData.sublistView(d);
  var o = from;
  while (o + 8 <= d.length) {
    var size = data.getUint32(o), header = 8;
    if (size == 1 && o + 16 <= d.length) {
      size = data.getUint64(o + 8);
      header = 16;
    } else if (size == 0) {
      size = d.length - o;
    }
    if (size < header || o + size > d.length) throw const FormatException('fichier MP4 abîmé');
    out.add(_Box(latin1.decode(d.sublist(o + 4, o + 8)), o, header, o + size));
    o += size;
  }
  return out;
}

Uint8List _box(String type, List<int> body) => (BytesBuilder(copy: false)
      ..add(_u32(body.length + 8))
      ..add(latin1.encode(type))
      ..add(body))
    .takeBytes();

/// Reconstruit un conteneur en remplaçant (ou en ajoutant) sa boîte [type].
Uint8List _withChild(Uint8List body, int from, String type, Uint8List Function(Uint8List? old) build) {
  final out = BytesBuilder(copy: false)..add(body.sublist(0, from));
  var found = false;
  for (final b in _boxes(body, from)) {
    if (b.type == type && !found) {
      found = true;
      out.add(_box(type, build(body.sublist(b.start + b.header, b.end))));
    } else {
      out.add(body.sublist(b.start, b.end));
    }
  }
  if (!found) out.add(_box(type, build(null)));
  return out.takeBytes();
}

void _writeMp4(File file, TagEdit e) {
  final src = file.openSync();
  try {
    final length = src.lengthSync();
    // Boîtes de premier niveau, sans charger l'audio en mémoire.
    final top = <_Box>[];
    var o = 0;
    while (o + 8 <= length) {
      src.setPositionSync(o);
      final h = src.readSync(16);
      final d = ByteData.sublistView(h);
      var size = d.getUint32(0), header = 8;
      if (size == 1 && h.length == 16) {
        size = d.getUint64(8);
        header = 16;
      } else if (size == 0) {
        size = length - o;
      }
      if (size < header || o + size > length) throw const FormatException('fichier MP4 abîmé');
      top.add(_Box(latin1.decode(h.sublist(4, 8)), o, header, o + size));
      o += size;
    }
    final moov = top.where((b) => b.type == 'moov').firstOrNull;
    if (moov == null) throw const FormatException('fichier MP4 sans index');
    Uint8List read(_Box b) {
      src.setPositionSync(b.start + b.header);
      return src.readSync(b.end - b.start - b.header);
    }

    var body = _withChild(read(moov), 0, 'udta', (udta) {
      // Certains fichiers terminent « udta » par quatre zéros : ce n'est pas une boîte.
      var u = udta ?? Uint8List(0);
      if (u.length >= 4 && u.length < 8) u = Uint8List(0);
      return _withChild(u, 0, 'meta', (meta) {
        final m = meta ??
            Uint8List.fromList([
              0, 0, 0, 0,
              ..._box('hdlr', [...List.filled(8, 0), ...latin1.encode('mdirappl'), ...List.filled(9, 0)]),
            ]);
        // « meta » commence normalement par 4 octets de version ; parfois ils manquent.
        final bare = m.length >= 8 && latin1.decode(m.sublist(4, 8)) == 'hdlr';
        return _withChild(m, bare ? 0 : 4, 'ilst', (ilst) => _buildIlst(ilst ?? Uint8List(0), e));
      });
    });

    // L'index contient la position absolue du son : si « moov » est avant et
    // change de taille, il faut décaler ces positions, sinon le morceau est muet.
    final delta = body.length + 8 - (moov.end - moov.start);
    final moves = delta != 0 && top.any((b) => b.start > moov.start && (b.type == 'mdat' || b.type == 'moof'));
    if (moves) {
      body = Uint8List.fromList(body);
      _shiftOffsets(body, delta, moov.end);
    }
    _replace(file, (out) {
      for (final b in top) {
        if (b == moov) {
          out.writeFromSync(_box('moov', body));
        } else if (moves && b.start > moov.start && b.type == 'moof') {
          final moof = read(b);
          _shiftOffsets(moof, delta, moov.end);
          out.writeFromSync(_box('moof', moof));
        } else if (moves && b.type == 'mfra') {
          // Table d'accès facultative, devenue fausse : les lecteurs s'en passent.
        } else {
          _copyRange(src, out, b.start, b.end);
        }
      }
      src.closeSync();
    });
  } finally {
    try {
      src.closeSync();
    } on FileSystemException {
      // Déjà fermé.
    }
  }
}

/// Décale sur place les positions absolues (stco, co64, tfhd) situées après [from].
void _shiftOffsets(Uint8List d, int delta, int from) {
  for (final b in _boxes(d)) {
    final body = Uint8List.sublistView(d, b.start + b.header, b.end);
    final data = ByteData.sublistView(body);
    switch (b.type) {
      case 'trak' || 'mdia' || 'minf' || 'stbl' || 'traf':
        _shiftOffsets(body, delta, from);
      case 'stco':
        for (var i = 0; i < data.getUint32(4); i++) {
          final v = data.getUint32(8 + i * 4);
          if (v < from) continue;
          if (v + delta > 0xFFFFFFFF) throw const FormatException('fichier MP4 trop gros');
          data.setUint32(8 + i * 4, v + delta);
        }
      case 'co64':
        for (var i = 0; i < data.getUint32(4); i++) {
          final v = data.getUint64(8 + i * 8);
          if (v >= from) data.setUint64(8 + i * 8, v + delta);
        }
      case 'tfhd':
        if (data.getUint32(0) & 1 != 0) {
          final v = data.getUint64(8);
          if (v >= from) data.setUint64(8, v + delta);
        }
    }
  }
}

Uint8List _buildIlst(Uint8List old, TagEdit e) {
  final replaced = <String>{
    if (e.has(TagField.title)) '©nam',
    if (e.has(TagField.artist)) '©ART',
    if (e.has(TagField.album)) '©alb',
    if (e.has(TagField.albumArtist)) 'aART',
    if (e.has(TagField.trackNumber)) 'trkn',
    if (e.has(TagField.year)) '©day',
    if (e.has(TagField.genre)) ...['©gen', 'gnre'],
    if (e.has(TagField.cover)) 'covr',
    if (e.lyrics != null) '©lyr',
  };
  final out = BytesBuilder(copy: false);
  void add(String type, int kind, List<int> value) =>
      out.add(_box(type, _box('data', [..._u32(kind), 0, 0, 0, 0, ...value])));
  void text(String type, String? v) {
    if (v != null) add(type, 1, utf8.encode(v));
  }

  var total = [0, 0];
  for (final b in _boxes(old)) {
    if (!replaced.contains(b.type)) {
      out.add(old.sublist(b.start, b.end));
    } else if (b.type == 'trkn' && b.end - b.start >= 8 + 16 + 6) {
      total = old.sublist(b.start + 28, b.start + 30); // nombre total de pistes, gardé
    }
  }
  if (e.has(TagField.title)) text('©nam', e.title);
  if (e.has(TagField.artist)) text('©ART', e.artist);
  if (e.has(TagField.album)) text('©alb', e.album);
  if (e.has(TagField.albumArtist)) text('aART', e.albumArtist);
  if (e.has(TagField.year)) text('©day', e.year?.toString());
  if (e.has(TagField.genre)) text('©gen', e.genre);
  text('©lyr', e.lyrics);
  final n = e.trackNumber;
  if (e.has(TagField.trackNumber) && n != null) add('trkn', 0, [0, 0, n >> 8 & 0xFF, n & 0xFF, ...total, 0, 0]);
  final c = e.cover;
  if (e.has(TagField.cover) && c != null) add('covr', _isPng(c) ? 14 : 13, c);
  return out.takeBytes();
}

// ---------- FLAC ----------

void _writeFlac(File file, TagEdit e) {
  final src = file.openSync();
  try {
    final length = src.lengthSync();
    final blocks = <(int, Uint8List)>[];
    var o = 4;
    for (var last = false; !last;) {
      src.setPositionSync(o);
      final h = src.readSync(4);
      if (h.length < 4) throw const FormatException('fichier FLAC abîmé');
      last = h[0] & 0x80 != 0;
      final size = h[1] << 16 | h[2] << 8 | h[3];
      if (o + 4 + size > length) throw const FormatException('fichier FLAC abîmé');
      blocks.add((h[0] & 0x7F, src.readSync(size)));
      o += 4 + size;
    }

    const comment = 4, picture = 6;
    final out = <(int, Uint8List)>[];
    var commented = false;
    for (final (type, body) in blocks) {
      if (type == comment) {
        if (!commented) out.add((comment, _buildComments(body, e)));
        commented = true;
      } else if (type == picture && e.has(TagField.cover)) {
        // Pochette avant (3) ou sans type (0) remplacée ; dos et livret gardés.
        final kind = body.length < 4 ? 3 : ByteData.sublistView(body).getUint32(0);
        if (e.cover != null && kind != 3 && kind != 0) out.add((type, body));
      } else {
        out.add((type, body));
      }
    }
    // Le premier bloc (STREAMINFO) doit rester en tête.
    if (!commented) out.insert(1, (comment, _buildComments(null, e)));
    final c = e.cover;
    if (e.has(TagField.cover) && c != null) {
      final mime = latin1.encode(_isPng(c) ? 'image/png' : 'image/jpeg');
      final body = BytesBuilder(copy: false)
        ..add(_u32(3))
        ..add(_u32(mime.length))
        ..add(mime)
        ..add(Uint8List(20)) // description vide, dimensions et couleurs non précisées
        ..add(_u32(c.length))
        ..add(c);
      final before = out.indexWhere((b) => b.$1 == picture);
      out.insert(before < 0 ? 1 : before, (picture, body.takeBytes()));
    }
    if (out.any((b) => b.$2.length >= 1 << 24)) throw const UnsupportedTagFormat('pochette trop lourde');

    _replace(file, (dst) {
      dst.writeFromSync(latin1.encode('fLaC'));
      for (final (i, (type, body)) in out.indexed) {
        final n = body.length;
        dst.writeFromSync([type | (i == out.length - 1 ? 0x80 : 0), n >> 16, n >> 8 & 0xFF, n & 0xFF]);
        dst.writeFromSync(body);
      }
      _copyRange(src, dst, o, length);
      src.closeSync();
    });
  } finally {
    try {
      src.closeSync();
    } on FileSystemException {
      // Déjà fermé.
    }
  }
}

/// Bloc « Vorbis comment » : lignes CLÉ=valeur, longueurs en petit-boutiste.
Uint8List _buildComments(Uint8List? old, TagEdit e) {
  Uint8List le(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little);
  var vendor = Uint8List.fromList(utf8.encode('Platine'));
  final kept = <Uint8List>[];
  final replaced = <String>{
    if (e.has(TagField.title)) 'TITLE',
    if (e.has(TagField.artist)) 'ARTIST',
    if (e.has(TagField.album)) 'ALBUM',
    if (e.has(TagField.albumArtist)) ...['ALBUMARTIST', 'ALBUM_ARTIST', 'ALBUM ARTIST'],
    if (e.has(TagField.trackNumber)) ...['TRACKNUMBER', 'TRACK'],
    if (e.has(TagField.year)) ...['DATE', 'YEAR'],
    if (e.has(TagField.genre)) 'GENRE',
    if (e.has(TagField.cover)) ...['METADATA_BLOCK_PICTURE', 'COVERART', 'COVERARTMIME'],
    if (e.lyrics != null) 'LYRICS',
  };
  if (old != null) {
    final data = ByteData.sublistView(old);
    var o = 0;
    Uint8List next() {
      final n = data.getUint32(o, Endian.little);
      o += 4 + n;
      return old.sublist(o - n, o);
    }

    vendor = next();
    final count = data.getUint32(o, Endian.little);
    o += 4;
    for (var i = 0; i < count; i++) {
      final line = next();
      final eq = line.indexOf(0x3D);
      final key = eq < 0 ? '' : latin1.decode(line.sublist(0, eq)).toUpperCase();
      if (!replaced.contains(key)) kept.add(line);
    }
  }
  void add(TagField f, String key, String? value) {
    if (e.has(f) && value != null) kept.add(utf8.encode('$key=$value'));
  }

  add(TagField.title, 'TITLE', e.title);
  add(TagField.artist, 'ARTIST', e.artist);
  add(TagField.album, 'ALBUM', e.album);
  add(TagField.albumArtist, 'ALBUMARTIST', e.albumArtist);
  add(TagField.trackNumber, 'TRACKNUMBER', e.trackNumber?.toString());
  add(TagField.year, 'DATE', e.year?.toString());
  add(TagField.genre, 'GENRE', e.genre);
  if (e.lyrics != null) kept.add(utf8.encode('LYRICS=${e.lyrics}'));

  final out = BytesBuilder(copy: false)
    ..add(le(vendor.length))
    ..add(vendor)
    ..add(le(kept.length));
  for (final line in kept) {
    out
      ..add(le(line.length))
      ..add(line);
  }
  return out.takeBytes();
}
