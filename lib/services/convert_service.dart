import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/track.dart';
import 'library_service.dart';
import 'mp3_service.dart';

String _ext(String path) => path.split('.').last.toLowerCase();

/// Infos recopiées dans le fichier converti.
class AudioTags {
  final String? title, artist, album, albumArtist, genre, lyrics;
  final int? trackNumber, year;
  final Uint8List? cover;
  const AudioTags({
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.genre,
    this.lyrics,
    this.trackNumber,
    this.year,
    this.cover,
  });

  bool get coverIsPng => _isPng(cover);
  static bool _isPng(Uint8List? b) => b != null && b.length > 4 && b[0] == 0x89 && b[1] == 0x50;
  static bool _isImage(Uint8List? b) => _isPng(b) || (b != null && b.length > 4 && b[0] == 0xFF && b[1] == 0xD8);

  /// Tags du fichier, complétés par ce que Platine sait du morceau (qui a pu être
  /// corrigé dans l'appli sans être écrit dans le fichier).
  static Future<AudioTags> of(String path, Track? t) async {
    AudioMetadata? m;
    String? artist, albumArtist;
    try {
      (m, artist, albumArtist) = await Isolate.run(() {
        final m = readMetadata(File(path), getImage: true);
        // Pour un MP3, « artist » renvoie l'artiste de l'album : on lit les deux champs à part.
        if (_ext(path) == 'mp3') {
          final raw = readAllMetadata(File(path), getImage: false);
          if (raw is Mp3Metadata) return (m, raw.leadPerformer ?? m.artist, raw.bandOrOrchestra);
        }
        return (m, m.artist, m.albumArtist);
      });
    } catch (_) {
      // Tags illisibles : on convertit quand même le son.
    }
    Uint8List? cover;
    if (t?.coverPath != null) {
      try {
        cover = await File(t!.coverPath!).readAsBytes();
      } catch (_) {}
    }
    if (!_isImage(cover)) cover = m?.pictures.firstOrNull?.bytes;
    String? text(String? s) => s == null || s.trim().isEmpty ? null : s.trim();
    return AudioTags(
      title: text(t?.title) ?? text(m?.title),
      artist: (t?.artist == 'Artiste inconnu' ? null : text(t?.artist)) ?? text(artist),
      album: text(t?.album) ?? text(m?.album),
      albumArtist: text(t?.albumArtist) ?? text(albumArtist),
      genre: text(t?.genre) ?? text(m?.genres.firstOrNull),
      lyrics: text(m?.lyrics),
      trackNumber: t?.trackNumber ?? m?.trackNumber,
      year: t?.year ?? m?.year?.year,
      cover: _isImage(cover) ? cover : null,
    );
  }

  /// Noms de champs compris par ffmpeg.
  Map<String, String> get fields => {
    'title': ?title,
    'artist': ?artist,
    'album': ?album,
    'album_artist': ?albumArtist,
    'genre': ?genre,
    'lyrics': ?lyrics,
    if (trackNumber != null) 'track': '$trackNumber',
    if (year != null) 'date': '$year',
  };
}

/// Permet d'arrêter une conversion en cours.
class ConvertCancel {
  bool cancelled = false;
  final Set<Process> _running = {};
  void cancel() {
    cancelled = true;
    for (final p in _running) {
      p.kill();
    }
  }

  void check() {
    if (cancelled) throw const ConvertCancelled();
  }
}

class ConvertCancelled implements Exception {
  const ConvertCancelled();
  @override
  String toString() => 'Conversion annulée';
}

/// Ce qu'on demande au convertisseur.
class ConvertRequest {
  /// Fichiers choisis un par un.
  final List<String> files;

  /// Dossier à convertir en entier, sous-dossiers compris.
  final String? folder;
  final OutputFormat format;

  /// Dossier de sortie ; null = à côté de chaque original.
  final String? outputDir;
  final bool deleteOriginals;
  final bool addToLibrary;
  const ConvertRequest({
    this.files = const [],
    this.folder,
    required this.format,
    this.outputDir,
    this.deleteOriginals = false,
    this.addToLibrary = false,
  });
}

/// Conversion de fichiers ou de dossiers audio d'un format à un autre.
///
/// PC : ffmpeg (voir [Mp3Service.ffmpegPath]). Android : décodeurs et encodeurs du
/// téléphone + LAME, pour ne pas ajouter les 35 Mo de ffmpeg à l'APK.
class ConvertService extends ChangeNotifier {
  final LibraryService library;
  ConvertService(this.library);

  static const _pcm = MethodChannel('platine/pcm');

  static const extensions = {
    'mp3', 'mp4', 'm4a', 'aac', 'flac', 'ogg', 'oga', 'opus', 'wav', //
    'wma', 'aif', 'aiff', 'alac', 'ape', 'wv', 'mka', 'webm',
  };

  /// Formats de sortie possibles sur cet appareil.
  static List<String> get formats => Platform.isAndroid
      ? const ['mp3', 'm4a', 'flac', 'wav']
      : const ['mp3', 'm4a', 'ogg', 'opus', 'flac', 'wav'];

  /// Débits proposés (kbps) ; les autres formats sont sans perte.
  static const bitrates = {
    'mp3': [128, 192, 256, 320],
    'm4a': [128, 192, 256, 320],
    'ogg': [128, 192, 256, 320],
    'opus': [96, 128, 160, 192],
  };
  static const defaultBitrate = {'mp3': 320, 'm4a': 256, 'ogg': 192, 'opus': 160};

  // ---------- Suivi ----------

  bool running = false;
  int total = 0;
  int finished = 0;
  int converted = 0;
  int skipped = 0;
  int notDeleted = 0;
  String? current;
  String? message;
  final List<String> errors = [];
  final Map<String, double> _progress = {};
  ConvertCancel? _cancel;

  double get progress => total == 0 ? 0 : (finished + _progress.values.fold(0.0, (a, b) => a + b)) / total;

  void cancel() => _cancel?.cancel();

  void _set(void Function() f) {
    f();
    notifyListeners();
  }

  /// Fichiers audio d'un dossier et de ses sous-dossiers, dans l'ordre alphabétique.
  static Future<List<String>> listFolder(String dir) async {
    final out = <String>[];
    // Un sous-dossier interdit ne doit pas arrêter l'analyse des autres.
    final entries = Directory(dir).list(recursive: true, followLinks: false).handleError((_) {}, test: (e) => e is FileSystemException);
    await for (final e in entries) {
      if (e is File && extensions.contains(_ext(e.path))) out.add(e.path);
    }
    return out..sort();
  }

  Future<void> run(ConvertRequest r) async {
    if (running) return;
    final cancel = _cancel = ConvertCancel();
    _set(() {
      running = true;
      total = finished = converted = skipped = notDeleted = 0;
      errors.clear();
      _progress.clear();
      message = null;
      current = null;
    });
    final added = <String>[];
    try {
      final jobs = <(String, String)>[]; // original, dossier de sortie
      for (final f in r.files) {
        jobs.add((f, r.outputDir ?? File(f).parent.path));
      }
      if (r.folder != null) {
        final root = Directory(r.folder!).path;
        for (final f in await listFolder(root)) {
          final parent = File(f).parent.path;
          // Dossier de sortie choisi : on y reproduit les sous-dossiers.
          final sub = parent.length > root.length ? parent.substring(root.length) : '';
          final dir = r.outputDir == null ? parent : '${r.outputDir}${sub.isEmpty || sub.startsWith(RegExp(r'[/\\]')) ? '' : Platform.pathSeparator}$sub';
          // Déjà au bon format, ou converti lors d'un passage précédent.
          if (_ext(f) == r.format.ext || await File(_join(dir, '${_stem(f)}.${r.format.ext}')).exists()) {
            skipped++;
          } else {
            jobs.add((f, dir));
          }
        }
      }
      _set(() => total = jobs.length);

      final reserved = <String>{};
      var next = 0;
      Future<void> worker() async {
        while (next < jobs.length && !cancel.cancelled) {
          final (source, dir) = jobs[next++];
          _set(() => current = source.split(RegExp(r'[/\\]')).last);
          try {
            final out = await _convertOne(source, dir, r, cancel, reserved);
            converted++;
            if (r.addToLibrary && library.trackByPath(out) == null) added.add(out);
          } on ConvertCancelled {
            return;
          } catch (e) {
            errors.add('${source.split(RegExp(r'[/\\]')).last} : ${_explain(e)}');
          } finally {
            _progress.remove(source);
            _set(() => finished++);
          }
        }
      }

      // ffmpeg n'utilise qu'un cœur par morceau ; le téléphone en traite un à la fois.
      final workers = Platform.isAndroid ? 1 : (Platform.numberOfProcessors ~/ 2).clamp(1, 4);
      await Future.wait([for (var i = 0; i < workers; i++) worker()]);
      if (added.isNotEmpty) await library.importPaths(added);
    } catch (e) {
      errors.add(_explain(e));
    } finally {
      _set(() {
        running = false;
        current = null;
        message = _summary(cancel.cancelled);
      });
    }
  }

  String _summary(bool cancelled) {
    String n(int c, String one, String many) => '$c ${c > 1 ? many : one}';
    return [
      if (cancelled) 'Arrêté.',
      if (total == 0 && errors.isEmpty) 'Rien à convertir.' else '${n(converted, 'fichier converti', 'fichiers convertis')}.',
      if (skipped > 0) '${n(skipped, 'ignoré (déjà converti)', 'ignorés (déjà convertis)')}.',
      if (errors.isNotEmpty) '${n(errors.length, 'échec', 'échecs')} : ces originaux sont intacts.',
      if (notDeleted > 0) '${n(notDeleted, 'original n\'a', 'originaux n\'ont')} pas été supprimé${notDeleted > 1 ? 's' : ''} : lecture incomplète ou fichier protégé.',
    ].join(' ');
  }

  static String _explain(Object e) => switch (e) {
    PlatformException(:final message?) => message,
    _ => '$e'.replaceFirst('Exception: ', ''),
  };

  Future<String> _convertOne(String source, String dir, ConvertRequest r, ConvertCancel cancel, Set<String> reserved) async {
    final track = library.trackByPath(source);
    await Directory(dir).create(recursive: true);
    var target = _freeName(dir, _stem(source), r.format.ext, reserved);
    final complete = await convertFile(
      source,
      target,
      r.format,
      tags: await AudioTags.of(source, track),
      duration: track == null || track.durationMs == 0 ? null : track.duration,
      cancel: cancel,
      onProgress: (p) => _set(() => _progress[source] = p),
    );
    if (!r.deleteOriginals) return target;
    if (!complete) {
      notDeleted++;
      return target;
    }
    try {
      await File(source).delete();
    } catch (_) {
      notDeleted++;
      return target;
    }
    // Même format, autre débit : le nouveau fichier reprend le nom de l'original.
    if (_ext(source) == r.format.ext && File(source).parent.path == Directory(dir).path) {
      try {
        target = (await File(target).rename(source)).path;
      } catch (_) {}
    }
    if (track != null) await library.replaceFile(track, target);
    return target;
  }

  /// Nom libre : un fichier existant n'est jamais écrasé.
  static String _freeName(String dir, String stem, String ext, Set<String> reserved) {
    for (var n = 1; ; n++) {
      final p = _join(dir, n == 1 ? '$stem.$ext' : '$stem ($n).$ext');
      if (!File(p).existsSync() && reserved.add(p.toLowerCase())) return p;
    }
  }

  static String _join(String dir, String name) =>
      dir.endsWith('/') || dir.endsWith(r'\') ? '$dir$name' : '$dir${Platform.pathSeparator}$name';

  static String _stem(String path) {
    final name = path.split(Platform.isWindows ? RegExp(r'[/\\]') : '/').last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  // ---------- Un fichier ----------

  /// Convertit [source] vers [target] (qui ne doit pas exister). L'original n'est pas
  /// touché ; en cas d'échec, rien n'est laissé sur le disque.
  /// Renvoie faux si l'original semble abîmé (erreurs de lecture, durée différente) :
  /// le résultat est utilisable, mais il ne doit pas remplacer l'original.
  static Future<bool> convertFile(
    String source,
    String target,
    OutputFormat format, {
    AudioTags tags = const AudioTags(),
    Duration? duration,
    ConvertCancel? cancel,
    void Function(double)? onProgress,
  }) async {
    final part = File('$target.part');
    cancel ??= ConvertCancel();
    try {
      final complete = Platform.isAndroid
          ? await _android(source, part, format, tags, duration, cancel, onProgress)
          : await _ffmpeg(source, part, format, tags, cancel, onProgress);
      if (format.ext == 'wav') await Isolate.run(() => writeWavTags(part, tags));
      cancel.check();
      if (await part.length() == 0) throw Exception('fichier converti vide');
      await part.rename(target);
      return complete;
    } catch (_) {
      if (await part.exists()) await part.delete();
      rethrow;
    }
  }

  // ---------- PC ----------

  static Future<bool> _ffmpeg(String source, File out, OutputFormat format, AudioTags tags,
      ConvertCancel cancel, void Function(double)? onProgress) async {
    final ffmpeg = await Mp3Service.ffmpegPath();
    cancel.check();
    // Sans fichier de sortie, ffmpeg affiche les infos du fichier puis s'arrête (code 1, normal).
    final probe = await Process.run(ffmpeg, ['-hide_banner', '-i', source], stderrEncoding: const Utf8Codec(allowMalformed: true));
    final info = '${probe.stderr}';
    final d = RegExp(r'Duration: (\d+):(\d+):([\d.]+)').firstMatch(info);
    final seconds = d == null ? 0.0 : int.parse(d[1]!) * 3600 + int.parse(d[2]!) * 60 + double.parse(d[3]!);
    final audio = RegExp(r'Audio: .*').firstMatch(info)?[0] ?? '';
    if (audio.isEmpty) throw Exception('aucun son lisible dans ce fichier');

    final kbps = format.kbps ?? defaultBitrate[format.ext];
    // Les sources 24 bits (FLAC, WAV, ALAC hi-res) le restent ; décoder du MP3 ou de
    // l'AAC donne du 32 bits sans contenu utile, ramené à 16.
    final hiRes = RegExp(r'\((24|32) bit\)|pcm_[sf](24|32|64)').hasMatch(audio);
    final lossless = format.ext == 'flac' || format.ext == 'wav';
    final codec = switch (format.ext) {
      'mp3' => ['-c:a', 'libmp3lame', '-b:a', '${kbps}k', '-id3v2_version', '3', '-f', 'mp3'],
      'm4a' => ['-c:a', 'aac', '-b:a', '${kbps}k', '-f', 'ipod'],
      // Vorbis refuse certains débits selon le son : on passe par la qualité équivalente.
      'ogg' => ['-c:a', 'libvorbis', '-q:a', '${const {128: 4, 192: 6, 256: 8, 320: 9}[kbps] ?? 6}', '-f', 'ogg'],
      'opus' => ['-c:a', 'libopus', '-b:a', '${kbps}k', '-f', 'opus'],
      'flac' => ['-c:a', 'flac', '-sample_fmt', hiRes ? 's32' : 's16', '-f', 'flac'],
      'wav' => ['-c:a', hiRes ? 'pcm_s24le' : 'pcm_s16le', '-f', 'wav'],
      _ => throw Exception('format ${format.ext} non pris en charge'),
    };

    final vorbis = tags.cover != null && const {'ogg', 'opus'}.contains(format.ext);
    final attached = tags.cover != null && const {'mp3', 'm4a', 'flac'}.contains(format.ext);
    Directory? tmp;
    try {
      final extra = <String>[];
      if (vorbis || attached) {
        tmp = await (await getTemporaryDirectory()).createTemp('platine_convert');
        final f = File(_join(tmp.path, vorbis ? 'cover.txt' : (tags.coverIsPng ? 'cover.png' : 'cover.jpg')));
        if (vorbis) {
          // Ogg et Opus rangent la pochette dans un champ texte, trop long pour une
          // ligne de commande.
          await f.writeAsString(_coverMetadata(tags));
          extra.addAll(['-f', 'ffmetadata', '-i', f.path]);
        } else {
          await f.writeAsBytes(tags.cover!);
          extra.addAll(['-i', f.path]);
        }
      }
      final proc = await Process.start(ffmpeg, [
        '-hide_banner', '-loglevel', 'error', '-nostdin', '-y',
        '-i', source,
        ...extra,
        '-map', '0:a:0',
        if (attached) ...['-map', '1:v:0', '-c:v', 'copy', '-disposition:v:0', 'attached_pic'],
        if (format.ext == 'wav') ...['-map_metadata', '-1', '-fflags', '+bitexact'] // voir writeWavTags
        else ...[
          // Les tags d'un Ogg/Opus sont sur la piste, ceux des autres sur le fichier.
          '-map_metadata', const {'ogg', 'oga', 'opus'}.contains(_ext(source)) ? '0:s:a:0' : '0',
          '-map_metadata:s:a:0', vorbis ? '1:g' : '-1',
          // Détails du conteneur MP4, sans intérêt ailleurs.
          for (final k in const ['major_brand', 'minor_version', 'compatible_brands']) ...['-metadata', '$k='],
          for (final e in tags.fields.entries) ...['-metadata', '${e.key}=${e.value}'],
        ],
        '-map_chapters', '-1',
        if (!lossless && !audio.contains('mono')) ...['-ac', '2'],
        ...codec,
        '-progress', 'pipe:1', '-nostats',
        out.path,
      ]);
      cancel._running.add(proc);
      if (cancel.cancelled) proc.kill();
      const text = Utf8Decoder(allowMalformed: true);
      final errors = proc.stderr.transform(text).join();
      var done = 0.0;
      await for (final line in proc.stdout.transform(text).transform(const LineSplitter())) {
        final us = line.startsWith('out_time_us=') ? int.tryParse(line.substring(12)) : null;
        if (us == null) continue;
        done = us / 1e6;
        if (seconds > 0) onProgress?.call((done / seconds).clamp(0, 1).toDouble());
      }
      final code = await proc.exitCode;
      cancel._running.remove(proc);
      cancel.check();
      final problems = (await errors).trim();
      if (code != 0) throw Exception('ffmpeg a échoué (code $code) : ${problems.split('\n').last}');
      return problems.isEmpty && _sameLength(done, seconds);
    } finally {
      try {
        await tmp?.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// ffmpeg saute les passages illisibles sans toujours le signaler : la durée le trahit.
  static bool _sameLength(double seconds, double expected) => expected > 0 && (seconds - expected).abs() < 0.25;

  /// Pochette au format de tags de ffmpeg (champ METADATA_BLOCK_PICTURE d'Ogg et Opus).
  static String _coverMetadata(AudioTags tags) {
    final cover = tags.cover!;
    final mime = tags.coverIsPng ? 'image/png' : 'image/jpeg';
    final head = ByteData(8)
      ..setUint32(0, 3) // pochette avant
      ..setUint32(4, mime.length);
    // Description vide, puis largeur, hauteur, profondeur et couleurs non précisées.
    final tail = ByteData(24)..setUint32(20, cover.length);
    final block = BytesBuilder()
      ..add(head.buffer.asUint8List())
      ..add(ascii.encode(mime))
      ..add(tail.buffer.asUint8List())
      ..add(cover);
    return ';FFMETADATA1\nMETADATA_BLOCK_PICTURE=${base64.encode(block.takeBytes()).replaceAll('=', r'\=')}\n';
  }

  // ---------- Android ----------

  static Future<bool> _android(String source, File out, OutputFormat format, AudioTags tags, Duration? duration,
      ConvertCancel cancel, void Function(double)? onProgress) async {
    final info = (await _pcm.invokeMapMethod<String, Object?>('open', {'path': source}))!;
    final id = info['id'];
    final rate = info['rate'] as int;
    final channels = info['channels'] as int;
    final fileUs = info['durationUs'] as int;
    final seconds = (fileUs > 0 ? fileUs : duration?.inMicroseconds ?? 0) / 1e6;
    final kbps = format.kbps ?? defaultBitrate[format.ext];
    void progress(int frames) {
      cancel.check();
      if (seconds > 0) onProgress?.call((frames / rate / seconds).clamp(0, 1).toDouble());
    }

    Future<Uint8List> read() async => await _pcm.invokeMethod<Uint8List>('read', {'id': id}) ?? Uint8List(0);
    final int frames;
    try {
      switch (format.ext) {
        case 'mp3':
          frames = await Mp3Service.encodePcm(read, out, rate: rate, channels: channels, bitrate: kbps!, onFrames: progress);
        case 'wav':
          frames = await writeWav(read, out, rate: rate, channels: channels, onFrames: progress);
        case 'm4a' || 'flac':
          if (format.ext == 'm4a' && rate > 48000) {
            throw Exception('le téléphone ne fait pas de M4A à ${rate ~/ 1000} kHz : choisis MP3 ou FLAC');
          }
          frames = await _encodeNative(id, out, format.ext, channels == 1 ? min(kbps ?? 0, 160) : kbps, progress);
        default:
          throw Exception('format ${format.ext} indisponible sur Android');
      }
      // Un décodage interrompu ne doit pas passer pour une conversion réussie.
      if (seconds > 0 && frames / rate < seconds * 0.98 - 2) {
        throw Exception('conversion incomplète (${frames ~/ rate} s sur ${seconds.round()})');
      }
    } finally {
      await _pcm.invokeMethod<void>('close', {'id': id});
    }
    if (format.ext == 'm4a') await Isolate.run(() => writeMp4Tags(out, tags));
    if (format.ext == 'mp3' || format.ext == 'flac') await Isolate.run(() => _writeTags(out, tags));
    return _sameLength(frames / rate, seconds);
  }

  static Future<int> _encodeNative(Object? id, File out, String ext, int? kbps, void Function(int) progress) async {
    final encoder = await _pcm.invokeMethod<int>('encoder', {
      'id': id,
      'path': out.path,
      'mime': ext == 'flac' ? 'audio/flac' : 'audio/mp4a-latm',
      'bitrate': ext == 'flac' ? null : kbps! * 1000,
    });
    try {
      var frames = 0;
      while (true) {
        final n = (await _pcm.invokeMethod<int>('pump', {'id': id, 'encoder': encoder}))!;
        if (n == 0) return frames;
        progress(frames += n);
      }
    } finally {
      await _pcm.invokeMethod<void>('closeEncoder', {'encoder': encoder});
    }
  }

  /// Écrit un WAV 16 bits à partir du PCM fourni par [read] (bloc vide = fin).
  @visibleForTesting
  static Future<int> writeWav(Future<Uint8List> Function() read, File out,
      {required int rate, required int channels, void Function(int)? onFrames}) async {
    final f = await out.open(mode: FileMode.write);
    var size = 0;
    Uint8List header() {
      final h = ByteData(44);
      void tag(int at, String s) {
        for (var i = 0; i < 4; i++) {
          h.setUint8(at + i, s.codeUnitAt(i));
        }
      }

      tag(0, 'RIFF');
      h.setUint32(4, 36 + size, Endian.little);
      tag(8, 'WAVE');
      tag(12, 'fmt ');
      h.setUint32(16, 16, Endian.little);
      h.setUint16(20, 1, Endian.little); // PCM
      h.setUint16(22, channels, Endian.little);
      h.setUint32(24, rate, Endian.little);
      h.setUint32(28, rate * channels * 2, Endian.little);
      h.setUint16(32, channels * 2, Endian.little);
      h.setUint16(34, 16, Endian.little);
      tag(36, 'data');
      h.setUint32(40, size, Endian.little);
      return h.buffer.asUint8List();
    }

    try {
      await f.writeFrom(header());
      while (true) {
        final b = await read();
        if (b.isEmpty) break;
        await f.writeFrom(b);
        size += b.length;
        onFrames?.call(size ~/ (2 * channels));
      }
      await f.setPosition(0);
      await f.writeFrom(header()); // tailles définitives
    } finally {
      await f.close();
    }
    return size ~/ (2 * channels);
  }

  /// Ajoute les tags à la fin d'un WAV (bloc LIST/INFO, en Latin-1 comme le lisent Windows
  /// et Platine ; audio_metadata_reader refuse les accents à l'écriture).
  @visibleForTesting
  static void writeWavTags(File file, AudioTags t) {
    final info = BytesBuilder()..add(ascii.encode('INFO'));
    Uint8List u32(int v) => (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List();
    void add(String id, String? value) {
      if (value == null) return;
      final bytes = [for (final c in value.runes) c < 256 ? c : 63, 0]; // 63 = « ? »
      if (bytes.length.isOdd) bytes.add(0);
      info
        ..add(ascii.encode(id))
        ..add(u32(bytes.length))
        ..add(bytes);
    }

    add('INAM', t.title);
    add('IART', t.artist);
    add('IPRD', t.album);
    add('ICRD', t.year?.toString());
    add('ITRK', t.trackNumber?.toString());
    add('IGNR', t.genre);
    if (info.length == 4) return;
    final f = file.openSync(mode: FileMode.append);
    try {
      f.setPositionSync(f.lengthSync());
      if (f.lengthSync().isOdd) f.writeByteSync(0);
      f.writeFromSync(ascii.encode('LIST'));
      f.writeFromSync(u32(info.length));
      f.writeFromSync(info.takeBytes());
      final size = f.lengthSync() - 8;
      f.setPositionSync(4);
      f.writeFromSync(u32(size));
    } finally {
      f.closeSync();
    }
  }

  static void _writeTags(File out, AudioTags t) {
    updateMetadata(out, (m) {
      m.setTitle(t.title);
      m.setArtist(t.artist);
      m.setAlbum(t.album);
      m.setTrackNumber(t.trackNumber);
      m.setYear(t.year == null ? null : DateTime(t.year!));
      m.setGenres([?t.genre]);
      m.setLyrics(t.lyrics);
      if (m is Mp3Metadata) m.bandOrOrchestra = t.albumArtist;
      if (m is VorbisMetadata) m.albumArtist = [?t.albumArtist];
      if (t.cover != null) {
        m.setPictures([Picture(t.cover!, t.coverIsPng ? 'image/png' : 'image/jpeg', PictureType.coverFront)]);
      }
    });
  }

  /// Ajoute les tags iTunes à un MP4. Celui d'Android n'a pas de bloc de tags, et
  /// audio_metadata_reader ne sait que modifier un bloc existant.
  @visibleForTesting
  static void writeMp4Tags(File file, AudioTags t) {
    List<int> u32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];
    List<int> box(String type, List<int> data) => [...u32(data.length + 8), ...latin1.encode(type), ...data];
    List<int> tag(String type, int kind, List<int> value) =>
        box(type, box('data', [...u32(kind), 0, 0, 0, 0, ...value]));
    List<int> text(String type, String? v) => v == null ? const [] : tag(type, 1, utf8.encode(v));
    final udta = box('udta', box('meta', [
      0, 0, 0, 0,
      ...box('hdlr', [...u32(0), ...u32(0), ...latin1.encode('mdirappl'), ...List.filled(9, 0)]),
      ...box('ilst', [
        ...text('©nam', t.title),
        ...text('©ART', t.artist),
        ...text('aART', t.albumArtist),
        ...text('©alb', t.album),
        ...text('©gen', t.genre),
        ...text('©day', t.year?.toString()),
        ...text('©lyr', t.lyrics),
        if (t.trackNumber != null) ...tag('trkn', 0, [0, 0, t.trackNumber! >> 8 & 255, t.trackNumber! & 255, 0, 0, 0, 0]),
        if (t.cover != null) ...tag('covr', t.coverIsPng ? 14 : 13, t.cover!),
      ]),
    ]));

    final bytes = file.readAsBytesSync();
    final data = ByteData.sublistView(bytes);
    // (type, début, contenu, fin) des blocs contenus entre deux positions.
    Iterable<(String, int, int, int)> boxes(int from, int to) sync* {
      while (from + 8 <= to) {
        var size = data.getUint32(from);
        var head = 8;
        if (size == 1) {
          size = data.getUint64(from + 8);
          head = 16;
        } else if (size == 0) {
          size = to - from;
        }
        if (size < head || from + size > to) throw const FormatException('MP4 illisible');
        yield (latin1.decode(bytes.sublist(from + 4, from + 8)), from, from + head, from + size);
        from += size;
      }
    }

    final top = boxes(0, bytes.length).toList();
    final moov = top.firstWhere((b) => b.$1 == 'moov');
    final kept = BytesBuilder();
    for (final b in boxes(moov.$3, moov.$4)) {
      if (b.$1 != 'udta') kept.add(Uint8List.sublistView(bytes, b.$2, b.$4));
    }
    final delta = 8 + kept.length + udta.length - (moov.$4 - moov.$2);

    // Les adresses des morceaux de son placés après « moov » se décalent d'autant.
    final body = kept.takeBytes();
    final view = ByteData.sublistView(body);
    void shift(int from, int to) {
      while (from + 8 <= to) {
        final size = view.getUint32(from);
        if (size < 8 || from + size > to) throw const FormatException('MP4 illisible');
        final type = latin1.decode(body.sublist(from + 4, from + 8));
        if (const {'trak', 'mdia', 'minf', 'stbl'}.contains(type)) {
          shift(from + 8, from + size);
        } else if (type == 'stco' || type == 'co64') {
          final wide = type == 'co64';
          final count = view.getUint32(from + 12);
          for (var i = 0; i < count; i++) {
            final at = from + 16 + i * (wide ? 8 : 4);
            final offset = wide ? view.getUint64(at) : view.getUint32(at);
            if (offset < moov.$4) continue;
            wide ? view.setUint64(at, offset + delta) : view.setUint32(at, offset + delta);
          }
        }
        from += size;
      }
    }

    shift(0, body.length);
    final out = file.openSync(mode: FileMode.write);
    try {
      out.writeFromSync(bytes, 0, moov.$2);
      out.writeFromSync([...u32(8 + body.length + udta.length), ...latin1.encode('moov')]);
      out.writeFromSync(body);
      out.writeFromSync(udta);
      out.writeFromSync(bytes, moov.$4);
    } finally {
      out.closeSync();
    }
  }
}
