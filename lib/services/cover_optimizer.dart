import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// Dimensions et poids d'une pochette.
class CoverInfo {
  final int width, height, bytes;
  const CoverInfo(this.width, this.height, this.bytes);

  @override
  String toString() {
    final weight = bytes >= 1 << 20
        ? '${(bytes / (1 << 20)).toStringAsFixed(1).replaceAll('.', ',')} Mo'
        : '${(bytes / 1024).ceil()} Ko';
    return '$width × $height · $weight';
  }
}

class OptimizedCover {
  final CoverInfo before, after;
  final Uint8List bytes;
  const OptimizedCover(this.before, this.after, this.bytes);
}

/// Allège une pochette pour un téléphone : 800 px de côté au plus (net sur un
/// écran de mobile), en JPEG.
class CoverOptimizer {
  static const maxSide = 800;
  static const _quality = 85;

  /// Renvoie null si l'image est illisible ou s'il n'y a rien à gagner.
  static Future<OptimizedCover?> optimize(Uint8List source) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      var w = 0, h = 0;
      codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(source),
        getTargetSize: (iw, ih) {
          w = iw;
          h = ih;
          final scale = min(1.0, maxSide / max(iw, ih));
          return ui.TargetImageSize(width: max(1, (iw * scale).round()), height: max(1, (ih * scale).round()));
        },
      );
      image = (await codec.getNextFrame()).image;
      final tw = image.width, th = image.height;
      final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      final out = await _encodeInBackground(rgba, tw, th);
      // Gain négligeable : on ne recompresse pas pour rien.
      if (out.length > source.length * 0.8) return null;
      return OptimizedCover(CoverInfo(w, h, source.length), CoverInfo(tw, th, out.length), out);
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  // À part : la fermeture envoyée à l'isolat ne doit contenir que des octets.
  static Future<Uint8List> _encodeInBackground(Uint8List rgba, int w, int h) =>
      Isolate.run(() => _encode(rgba, w, h));

  static Uint8List _encode(Uint8List rgba, int w, int h) {
    // Le JPEG n'a pas de transparence : on pose l'image sur du blanc.
    for (var i = 0; i < rgba.length; i += 4) {
      final back = 255 - rgba[i + 3];
      if (back == 0) continue;
      for (var c = 0; c < 3; c++) {
        rgba[i + c] = min(255, rgba[i + c] + back); // couleurs déjà multipliées par l'alpha
      }
      rgba[i + 3] = 255;
    }
    final im = img.Image.fromBytes(width: w, height: h, bytes: rgba.buffer, numChannels: 4);
    return img.encodeJpg(im, quality: _quality);
  }
}
