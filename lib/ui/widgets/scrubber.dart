import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/audio_handler.dart';

/// Moteur commun au vinyle et à la cassette : on « attrape » la musique à la main.
///
/// - Pendant le geste, la lecture est en pause et la position suit le doigt.
/// - Au relâchement, l'élan continue (inertie) puis ralentit.
/// - Après le dernier seek, la position affichée est maintenue un instant
///   pour éviter que le disque ne « saute » en arrière le temps que le lecteur suive.
class Scrubber {
  final PlatineAudioHandler audio;
  Scrubber(this.audio);

  bool _active = false; // doigt posé
  bool _spinning = false; // élan après relâchement
  bool _wasPlaying = false;
  double _pos = 0; // secondes
  double _vel = 0; // secondes de musique par seconde
  DateTime _lastMove = DateTime.now();
  DateTime _lastSeek = DateTime.fromMillisecondsSinceEpoch(0);
  double _hapticAccum = 0;

  double? _settlePos;
  DateTime? _settleAt;
  bool _settlePlaying = false;

  bool get engaged => _active || _spinning;

  /// Vitesse actuelle du geste (s/s), utile pour faire tourner le visuel.
  double get velocity => engaged ? _vel : 0;

  double get duration {
    final d = audio.duration ?? audio.currentTrack?.duration ?? Duration.zero;
    return d.inMilliseconds / 1000.0;
  }

  /// Position à afficher (secondes).
  double get position {
    if (engaged) return _pos;
    final at = _settleAt;
    if (at != null) {
      final el = DateTime.now().difference(at).inMilliseconds / 1000.0;
      if (el < 0.5) return _settlePos! + (_settlePlaying ? el : 0);
      _settleAt = null;
    }
    return audio.livePosition.inMilliseconds / 1000.0;
  }

  void start() {
    if (!_spinning) {
      _wasPlaying = audio.playing;
      _pos = position;
      audio.pause();
    }
    _spinning = false;
    _active = true;
    _vel = 0;
    _lastMove = DateTime.now();
  }

  /// [seconds] : déplacement de musique demandé par le geste (négatif = recul).
  void move(double seconds) {
    if (!_active) return;
    final now = DateTime.now();
    final dt = now.difference(_lastMove).inMicroseconds / 1e6;
    _lastMove = now;
    _pos = (_pos + seconds).clamp(0.0, max(0.0, duration - 0.05));
    if (dt > 0) {
      final v = (seconds / dt).clamp(-60.0, 60.0);
      _vel = _vel * 0.6 + v * 0.4;
    }
    _hapticAccum += seconds.abs();
    if (_hapticAccum > 0.6) {
      _hapticAccum = 0;
      HapticFeedback.selectionClick();
    }
    _maybeSeek();
  }

  void end() {
    if (!_active) return;
    _active = false;
    // Doigt immobile avant de lâcher : pas d'élan.
    if (DateTime.now().difference(_lastMove).inMilliseconds > 90) _vel = 0;
    if (_vel.abs() > 1.5) {
      _spinning = true;
    } else {
      _finish();
    }
  }

  /// À appeler à chaque image avec le temps écoulé (secondes).
  void tick(double dt) {
    if (!_spinning) return;
    _pos = (_pos + _vel * dt).clamp(0.0, max(0.0, duration - 0.05));
    _vel *= exp(-3.2 * dt);
    _maybeSeek();
    if (_vel.abs() < 0.6 || _pos <= 0 || _pos >= duration - 0.05) {
      _spinning = false;
      _finish();
    }
  }

  void _maybeSeek() {
    // Une enceinte met du temps à se déplacer : on ne lui envoie que la position finale.
    if (audio.cast != null) return;
    final now = DateTime.now();
    if (now.difference(_lastSeek).inMilliseconds > 120) {
      _lastSeek = now;
      audio.seek(Duration(milliseconds: (_pos * 1000).round()));
    }
  }

  void _finish() {
    _vel = 0;
    _settlePos = _pos;
    _settleAt = DateTime.now();
    _settlePlaying = _wasPlaying;
    final target = Duration(milliseconds: (_pos * 1000).round());
    audio.seek(target).then((_) {
      if (_wasPlaying && !engaged) audio.play();
    });
  }
}

/// PC : la molette de la souris sur la platine ou la cassette avance ou recule
/// de 5 s par cran, pour ne pas dépendre du glisser.
class WheelSeek extends StatelessWidget {
  final PlatineAudioHandler audio;
  final Widget child;
  const WheelSeek({super.key, required this.audio, required this.child});

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: (e) {
        if (e is! PointerScrollEvent || e.scrollDelta.dy == 0 || audio.currentTrack == null) return;
        final step = Duration(seconds: e.scrollDelta.dy > 0 ? 5 : -5);
        final dur = audio.duration ?? Duration.zero;
        var to = audio.livePosition + step;
        if (to < Duration.zero) to = Duration.zero;
        if (dur > Duration.zero && to > dur) to = dur;
        audio.seek(to);
      },
      child: child,
    );
  }
}
