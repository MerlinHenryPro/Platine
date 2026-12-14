import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'audio_handler.dart';

/// Android : tient à jour le widget d'écran d'accueil (pochette, titre, artiste,
/// progression, boutons précédent / lecture / suivant).
///
/// Le widget lui-même est natif (PlatineWidget.kt, écrit par tool/setup_platforms.dart) ;
/// ses boutons reviennent ici par le canal « platine/widget ».
class HomeWidgetService {
  static const _channel = MethodChannel('platine/widget');
  final PlatineAudioHandler audio;
  HomeWidgetService(this.audio);

  Timer? _tick;
  Map<String, Object?>? _last;

  void start() {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'playPause':
          audio.playbackState.value.playing ? await audio.pause() : await audio.play();
        case 'next':
          await audio.skipToNext();
        case 'previous':
          await audio.skipToPrevious();
      }
      return null;
    });
    audio.mediaItem.listen((_) => _push());
    audio.playbackState.listen((s) {
      _push();
      // Pendant la lecture, la barre de progression avance toutes les 5 s.
      if (s.playing && _tick == null) {
        _tick = Timer.periodic(const Duration(seconds: 5), (_) => _push(force: true));
      } else if (!s.playing) {
        _tick?.cancel();
        _tick = null;
      }
    });
  }

  Future<void> _push({bool force = false}) async {
    final item = audio.mediaItem.value;
    final state = audio.playbackState.value;
    final duration = item?.duration ?? audio.player.duration;
    final data = <String, Object?>{
      'title': item?.title ?? '',
      'artist': item?.artist ?? '',
      'cover': item?.artUri?.scheme == 'file' ? item!.artUri!.toFilePath() : null,
      'playing': state.playing,
      'hasItem': item != null,
      'position': audio.player.position.inMilliseconds,
      'duration': duration?.inMilliseconds ?? 0,
    };
    // Rien de neuf (hors position) : pas besoin de redessiner le widget.
    if (!force && _last != null && _same(_last!, data)) return;
    _last = data;
    try {
      await _channel.invokeMethod('update', data);
    } catch (_) {
      // Widget pas encore installé (ancienne version native) : on ignore.
    }
  }

  static bool _same(Map<String, Object?> a, Map<String, Object?> b) {
    for (final k in a.keys) {
      if (k == 'position') continue;
      if (a[k] != b[k]) return false;
    }
    return true;
  }
}
