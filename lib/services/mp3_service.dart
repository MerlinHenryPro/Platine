import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lame/flutter_lame.dart';
import 'package:path_provider/path_provider.dart';

/// Conversion en MP3 des morceaux téléchargés (YouTube ne fournit que du M4A ou de l'Opus).
///
/// - PC : ffmpeg, celui du système s'il existe, sinon récupéré au premier usage
///   (~30 Mo) dans le dossier de l'appli, à côté de yt-dlp.
/// - Android : décodeur du téléphone (MediaCodec, canal « platine/pcm ») + encodeur LAME.
///   Embarquer ffmpeg aurait ajouté 35 Mo à l'APK et ~90 Mo une fois installé.
class Mp3Service {
  static const _pcm = MethodChannel('platine/pcm');

  static const _ffmpegRelease = 'https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1';
  static const _ffmpegSha256 = {
    'win32-x64': '8883a3dffbd0a16cf4ef95206ea05283f78908dbfb118f73c83f4951dcc06d77',
    'linux-x64': 'bfe8a8fc511530457b528c48d77b5737527b504a3797a9bc4866aeca69c2dffa',
  };

  /// Convertit [path] en MP3 dans le même dossier, supprime l'original et renvoie le
  /// nouveau chemin. En cas d'échec, une exception est levée et l'original est intact.
  /// [duration] : durée connue, utilisée quand le fichier ne l'indique pas.
  Future<String> convert(String path, {Duration? duration, void Function(double)? onProgress}) async {
    if (path.toLowerCase().endsWith('.mp3')) return path;
    final target = '${path.replaceFirst(RegExp(r'\.[^./\\]+$'), '')}.mp3';
    final part = File('$target.part');
    try {
      if (Platform.isAndroid) {
        await _convertAndroid(path, part, duration, onProgress);
      } else {
        await _convertFfmpeg(path, part, onProgress);
      }
      if (await part.length() == 0) throw Exception('fichier MP3 vide');
      await part.rename(target);
    } catch (_) {
      if (await part.exists()) await part.delete();
      rethrow;
    }
    try {
      await File(path).delete();
    } catch (e) {
      debugPrint('Original non supprimé : $e');
    }
    return target;
  }

  /// Réencoder fait toujours perdre un peu : on prend un débit nettement au-dessus de la
  /// source (128 kbps en général, 256 avec Premium) pour que la différence soit inaudible.
  static int bitrateFor(int? sourceKbps) => (sourceKbps ?? 0) > 170 ? 320 : 192;

  // ---------- Android ----------

  Future<void> _convertAndroid(String path, File out, Duration? duration, void Function(double)? onProgress) async {
    final info = (await _pcm.invokeMapMethod<String, Object?>('open', {'path': path}))!;
    final id = info['id'];
    try {
      final rate = info['rate'] as int;
      final channels = info['channels'] as int;
      final fileUs = info['durationUs'] as int;
      final seconds = (fileUs > 0 ? fileUs : duration?.inMicroseconds ?? 0) / 1e6;
      final kbps = seconds > 0 ? await File(path).length() * 8 / 1000 / seconds : null;
      final frames = await encodePcm(
        () async => await _pcm.invokeMethod<Uint8List>('read', {'id': id}) ?? Uint8List(0),
        out,
        rate: rate,
        channels: channels,
        bitrate: bitrateFor(kbps?.round()),
        onFrames: (n) {
          if (seconds > 0) onProgress?.call((n / rate / seconds).clamp(0, 1).toDouble());
        },
      );
      // Un décodage interrompu ne doit pas remplacer le morceau par une version tronquée.
      if (seconds > 0 && frames / rate < seconds * 0.98 - 2) {
        throw Exception('conversion incomplète (${frames ~/ rate} s sur ${seconds.round()})');
      }
    } finally {
      await _pcm.invokeMethod<void>('close', {'id': id});
    }
  }

  /// Encode en MP3 le son PCM 16 bits entrelacé fourni par [read] (bloc vide = fin).
  /// Renvoie le nombre d'échantillons par canal.
  @visibleForTesting
  static Future<int> encodePcm(
    Future<Uint8List> Function() read,
    File out, {
    required int rate,
    required int channels,
    required int bitrate,
    void Function(int frames)? onFrames,
  }) async {
    if (channels != 1 && channels != 2) throw Exception('$channels canaux audio non pris en charge');
    // Si l'encodeur échoue dans son isolate, sa réponse n'arrive jamais : d'où le délai.
    const limit = Duration(minutes: 1);
    final encoder = LameMp3Encoder(numChannels: channels, sampleRate: rate, bitRate: bitrate);
    // LAME ne sort que du son : sans étiquette ID3 au départ, Platine ne pourrait pas
    // écrire ensuite le titre, l'artiste ou la pochette dans le fichier.
    final sink = out.openWrite()..add(_id3Header);
    var frames = 0;
    try {
      while (true) {
        final bytes = await read();
        if (bytes.isEmpty) break;
        final n = bytes.length ~/ (2 * channels);
        final pcm = ByteData.sublistView(bytes);
        final left = Int16List(n);
        final right = channels == 2 ? Int16List(n) : null;
        for (var i = 0; i < n; i++) {
          left[i] = pcm.getInt16(i * 2 * channels, Endian.little);
          right?[i] = pcm.getInt16(i * 4 + 2, Endian.little);
        }
        sink.add(await encoder.encode(leftChannel: left, rightChannel: right).timeout(limit));
        // Attend l'écriture : sinon un long mix s'accumulerait en mémoire.
        await sink.flush();
        frames += n;
        onFrames?.call(frames);
      }
      sink.add(await encoder.flush().timeout(limit));
      await sink.flush();
    } finally {
      await sink.close();
      unawaited(encoder.close().catchError((_) {}));
    }
    return frames;
  }

  /// Étiquette ID3v2.3 minimale : une trame TSSE (logiciel d'encodage) valant « LAME ».
  static final _id3Header = [
    ...'ID3'.codeUnits, 3, 0, 0, 0, 0, 0, 15, //
    ...'TSSE'.codeUnits, 0, 0, 0, 5, 0, 0, 0, ...'LAME'.codeUnits,
  ];

  // ---------- PC ----------

  Future<void> _convertFfmpeg(String path, File out, void Function(double)? onProgress) async {
    final ffmpeg = await (_ffmpeg ??= _findFfmpeg().onError((Object e, StackTrace s) {
      _ffmpeg = null; // réessaiera au prochain morceau
      return Future<String>.error(e, s);
    }));

    // Sans fichier de sortie, ffmpeg affiche les infos du fichier puis s'arrête (code 1, normal).
    final probe = await Process.run(ffmpeg, ['-hide_banner', '-i', path], stderrEncoding: const Utf8Codec(allowMalformed: true));
    final d = RegExp(r'Duration: (\d+):(\d+):([\d.]+).*?bitrate: (\d+)').firstMatch('${probe.stderr}');
    final seconds = d == null ? 0.0 : int.parse(d[1]!) * 3600 + int.parse(d[2]!) * 60 + double.parse(d[3]!);

    final proc = await Process.start(ffmpeg, [
      '-hide_banner', '-loglevel', 'error', '-nostdin', '-xerror', '-y',
      '-i', path,
      '-map', '0:a:0', '-map_metadata', '-1',
      '-c:a', 'libmp3lame', '-b:a', '${bitrateFor(d == null ? null : int.parse(d[4]!))}k', '-ac', '2',
      '-id3v2_version', '3',
      '-progress', 'pipe:1', '-nostats',
      '-f', 'mp3', out.path,
    ]);
    const text = Utf8Decoder(allowMalformed: true);
    final errors = proc.stderr.transform(text).join();
    await for (final line in proc.stdout.transform(text).transform(const LineSplitter())) {
      final us = line.startsWith('out_time_us=') ? int.tryParse(line.substring(12)) : null;
      if (us != null && seconds > 0) onProgress?.call((us / 1e6 / seconds).clamp(0, 1).toDouble());
    }
    final code = await proc.exitCode;
    if (code != 0) throw Exception('ffmpeg a échoué (code $code) : ${(await errors).trim()}');
  }

  static Future<String>? _ffmpeg;

  Future<String> _findFfmpeg() async {
    final support = await getApplicationSupportDirectory();
    final sep = Platform.pathSeparator;
    final bin = File('${support.path}${sep}bin$sep${Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg'}');
    if (await bin.exists()) return bin.path;
    try {
      final r = await Process.run('ffmpeg', ['-hide_banner', '-encoders']);
      if (r.exitCode == 0 && '${r.stdout}'.contains('libmp3lame')) return 'ffmpeg';
    } on ProcessException {
      // pas de ffmpeg sur ce PC
    }
    await installFfmpeg(bin);
    return bin.path;
  }

  /// Récupère ffmpeg (version figée, empreinte vérifiée) et l'installe dans [bin].
  @visibleForTesting
  static Future<void> installFfmpeg(File bin) async {
    final name = Platform.isWindows ? 'win32-x64' : 'linux-x64';
    if (Platform.isMacOS) throw Exception('installe ffmpeg pour obtenir des MP3');
    await bin.parent.create(recursive: true);
    final gz = File('${bin.path}.gz');
    final part = File('${bin.path}.part');
    final client = HttpClient();
    try {
      final res = await (await client.getUrl(Uri.parse('$_ffmpegRelease/ffmpeg-$name.gz'))).close();
      if (res.statusCode != 200) throw Exception('ffmpeg introuvable (HTTP ${res.statusCode})');
      await res.pipe(gz.openWrite());
      final hash = await sha256.bind(gz.openRead()).first;
      if ('$hash' != _ffmpegSha256[name]) throw Exception('ffmpeg téléchargé incomplet ou modifié');
      await gz.openRead().transform(gzip.decoder).pipe(part.openWrite());
      if (!Platform.isWindows) await Process.run('chmod', ['+x', part.path]);
      await part.rename(bin.path);
    } finally {
      client.close();
      for (final f in [gz, part]) {
        if (await f.exists()) await f.delete();
      }
    }
  }
}
