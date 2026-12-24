import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../services/audio_handler.dart';
import '../../theme/platine_theme.dart';
import '../widgets/sticker.dart';
import '../widgets/track_tile.dart';

/// La file d'attente : elle s'ouvre sur le titre en cours. En remontant, les titres
/// d'avant (déjà passés) ; en descendant, « à suivre » (ajouts manuels, dans l'ordre
/// où on les a ajoutés), puis la suite de la liste (ou de la liste aléatoire).
Future<void> showQueueSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF211915),
    builder: (c) => SizedBox(height: MediaQuery.sizeOf(c).height * 0.8, child: const _QueueView()),
  );
}

class _QueueView extends StatefulWidget {
  const _QueueView();

  @override
  State<_QueueView> createState() => _QueueViewState();
}

class _QueueViewState extends State<_QueueView> {
  /// La position 0 est le titre en cours ; les titres d'avant sont au-dessus.
  final _scroll = ScrollController();
  static const _center = ValueKey('en-cours');

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _showBefore() {
    final p = _scroll.position;
    _scroll.animateTo(
      (-p.viewportDimension * 0.7).clamp(p.minScrollExtent, p.maxScrollExtent),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final audio = context.read<PlatineAudioHandler>();
    return StreamBuilder<List<MediaItem>>(
      stream: audio.queue,
      builder: (context, _) {
        final entries = audio.entries;
        final pending = audio.pending;
        final current = audio.player.currentIndex ?? 0;
        final before = current.clamp(0, entries.length);
        final upNext = <int>[];
        final rest = <int>[];
        for (var i = current + 1; i < entries.length; i++) {
          (entries[i].upNext ? upNext : rest).add(i);
        }
        final source = audio.contextLabel.isEmpty ? 'la liste' : '« ${audio.contextLabel} »';

        Widget tile(Key key, Track track, VoidCallback onTap, VoidCallback? onRemove) => TrackTile(
              key: key,
              track: track,
              onTap: () {
                onTap();
                Navigator.pop(context);
              },
              trailing: onRemove != null
                  ? IconButton(
                      tooltip: 'Retirer',
                      icon: Icon(Icons.close_rounded, color: theme.paper.withValues(alpha: 0.6)),
                      onPressed: onRemove,
                    )
                  : const SizedBox(width: 12),
            );

        Widget row(int i, {bool removable = false}) {
          final e = entries[i];
          return tile(ValueKey(e.uid), e.track, () => audio.skipToQueueItem(i),
              removable ? () => audio.removeAt(i) : null);
        }

        // La suite : les titres chargés dans le lecteur, puis le reste de la
        // liste (construit à la demande, la liste peut être très longue).
        final restCount = rest.length + pending.length;
        Widget restRow(int k) {
          if (k < rest.length) return row(rest[k], removable: true);
          final j = k - rest.length;
          return tile(ValueKey('p$j-${pending[j].id}'), pending[j], () => audio.skipToPending(j),
              () => audio.removePendingAt(j));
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

        final list = CustomScrollView(
          controller: _scroll,
          center: _center,
          slivers: [
            // Avant [_center], la liste se construit vers le haut : le premier
            // élément est le titre juste avant celui en cours.
            if (before > 0) ...[
              SliverToBoxAdapter(child: title('Avant · $before')),
              SliverList.builder(
                itemCount: before,
                itemBuilder: (_, k) => Opacity(opacity: 0.6, child: row(before - 1 - k)),
              ),
            ],
            SliverList.list(
              key: _center,
              children: [
                if (current < entries.length) ...[
                  title(
                    'En cours',
                    action: before > 0
                        ? TextButton.icon(
                            onPressed: _showBefore,
                            icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                            label: Text('$before avant'),
                          )
                        : null,
                  ),
                  row(current),
                ],
              ],
            ),
            if (upNext.isNotEmpty)
              SliverList.list(children: [
                title(
                  'À suivre · ${upNext.length}',
                  action: TextButton(onPressed: audio.clearUpNext, child: const Text('Vider')),
                ),
                for (final i in upNext) row(i, removable: true),
              ]),
            if (restCount > 0) ...[
              SliverToBoxAdapter(
                child: title(audio.shuffle
                    ? 'Ensuite · ordre aléatoire de $source · $restCount'
                    : 'Ensuite · $source · $restCount'),
              ),
              SliverList.builder(itemCount: restCount, itemBuilder: (_, k) => restRow(k)),
            ],
            if (upNext.isEmpty && restCount == 0)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Rien après ce titre.\nAjoute des morceaux avec « ⋮ » › Ajouter à la file d\'attente.',
                    textAlign: TextAlign.center,
                    style: theme.body(15, color: theme.paper.withValues(alpha: 0.6)),
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 30)),
          ],
        );

        return Column(
          children: [
            Container(
              margin: const EdgeInsets.symmetric(vertical: 10),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: theme.paper.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Expanded(child: list),
          ],
        );
      },
    );
  }
}
