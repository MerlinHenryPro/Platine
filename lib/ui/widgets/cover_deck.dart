import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/audio_handler.dart';
import '../../theme/platine_theme.dart';
import 'cover_art.dart';

/// Mode « jaquette seule » : la pochette du morceau en grand, sans platine
/// ni radiocassette. Rien n'est animé en continu (aucun ticker) : l'écran ne se
/// redessine qu'au changement de morceau, avec un fondu enchaîné.
class CoverDeck extends StatelessWidget {
  const CoverDeck({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final audio = context.read<PlatineAudioHandler>();
    return StreamBuilder<MediaItem?>(
      stream: audio.mediaItem,
      initialData: audio.mediaItem.value,
      builder: (context, _) {
        final track = audio.currentTrack;
        return LayoutBuilder(
          builder: (context, c) {
            final side = min(c.maxWidth - 32, c.maxHeight - 32).clamp(160.0, 640.0);
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 350),
              child: Container(
                key: ValueKey('${track?.id}|${track?.coverPath}'),
                width: side,
                height: side,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 30, offset: Offset(0, 16))],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: CoverArt(
                    path: track?.coverPath,
                    title: track?.album ?? track?.title ?? 'Platine',
                    theme: theme,
                    size: side,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
