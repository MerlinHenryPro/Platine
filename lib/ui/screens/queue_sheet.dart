import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/audio_handler.dart';
import '../../theme/platine_theme.dart';
import '../widgets/sticker.dart';
import '../widgets/track_tile.dart';

/// La file d'attente : en cours, puis « à suivre » (ajouts manuels, dans l'ordre
/// où on les a ajoutés), puis la suite de la liste (ou de la liste aléatoire).
Future<void> showQueueSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF211915),
    builder: (c) => SizedBox(height: MediaQuery.sizeOf(c).height * 0.8, child: const _QueueView()),
  );
}

class _QueueView extends StatelessWidget {
  const _QueueView();

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final audio = context.read<PlatineAudioHandler>();
    return StreamBuilder<List<MediaItem>>(
      stream: audio.queue,
      builder: (context, _) {
        final entries = audio.entries;
        final current = audio.player.currentIndex ?? 0;
        final upNext = <int>[];
        final rest = <int>[];
        for (var i = current + 1; i < entries.length; i++) {
          (entries[i].upNext ? upNext : rest).add(i);
        }
        final source = audio.contextLabel.isEmpty ? 'la liste' : '« ${audio.contextLabel} »';

        Widget row(int i, {bool removable = false}) {
          final e = entries[i];
          final tile = TrackTile(
            key: ValueKey(e.uid),
            track: e.track,
            onTap: () {
              audio.skipToQueueItem(i);
              Navigator.pop(context);
            },
            trailing: removable
                ? IconButton(
                    tooltip: 'Retirer',
                    icon: Icon(Icons.close_rounded, color: theme.paper.withValues(alpha: 0.6)),
                    onPressed: () => audio.removeAt(i),
                  )
                : const SizedBox(width: 12),
          );
          return tile;
        }

        Widget title(String text, {Widget? action}) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
          child: Row(
            children: [
              Expanded(child: Sticker(text, theme: theme, size: 17)),
              ?action,
            ],
          ),
        );

        return ListView(
          padding: const EdgeInsets.only(bottom: 30),
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.paper.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            if (current < entries.length) ...[title('En cours'), row(current)],
            if (upNext.isNotEmpty) ...[
              title(
                'À suivre · ${upNext.length}',
                action: TextButton(onPressed: audio.clearUpNext, child: const Text('Vider')),
              ),
              for (final i in upNext) row(i, removable: true),
            ],
            if (rest.isNotEmpty) ...[
              title(audio.shuffle ? 'Ensuite · ordre aléatoire de $source' : 'Ensuite · $source'),
              for (final i in rest.take(300)) row(i, removable: true),
            ],
            if (upNext.isEmpty && rest.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Rien après ce titre.\nAjoute des morceaux avec « ⋮ » › Ajouter à la file d\'attente.',
                  textAlign: TextAlign.center,
                  style: theme.body(15, color: theme.paper.withValues(alpha: 0.6)),
                ),
              ),
          ],
        );
      },
    );
  }
}
