import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/sleeve.dart';
import '../../services/audio_handler.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import '../widgets/cover_art.dart';
import '../widgets/mini_player.dart';
import '../widgets/vinyl_disc.dart';
import 'metadata_screen.dart';
import 'player_screen.dart';
import 'shelf_screen.dart';

/// Pochette ouverte : le disque sort de la pochette, puis la liste des morceaux,
/// chacun sous forme de petit vinyle avec son étiquette.
class SleeveScreen extends StatefulWidget {
  final String sleeveId;
  const SleeveScreen({super.key, required this.sleeveId});

  static Route<void> route(String id) => PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 450),
        pageBuilder: (_, _, _) => SleeveScreen(sleeveId: id),
        transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
      );

  @override
  State<SleeveScreen> createState() => _SleeveScreenState();
}

class _SleeveScreenState extends State<SleeveScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _slide =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..forward();

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final audio = context.read<PlatineAudioHandler>();
    final sleeve = lib.sleeves.where((s) => s.id == widget.sleeveId).firstOrNull;
    if (sleeve == null) {
      return const Scaffold(body: Center(child: Text('Pochette introuvable')));
    }
    final width = MediaQuery.sizeOf(context).width;
    final cover = (width * 0.55).clamp(160.0, 280.0);

    Future<void> playFrom(int i) async {
      if (sleeve.tracks.isEmpty) return;
      await audio.playTracks(sleeve.tracks, startIndex: i);
      if (context.mounted) Navigator.of(context).push(PlayerScreen.route());
    }

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(Icons.arrow_back_rounded, color: theme.paper),
                      onPressed: () => Navigator.pop(context),
                    ),
                    const Spacer(),
                    if (sleeve.kind == SleeveKind.album)
                      IconButton(
                        tooltip: 'Modifier les infos de l\'album',
                        icon: Icon(Icons.edit_note_rounded, color: theme.paper),
                        onPressed: () async {
                          await Navigator.of(context).push(MetadataScreen.route(sleeve.tracks));
                          // Album renommé : l'ancienne pochette n'existe plus.
                          if (context.mounted && !lib.sleeves.any((s) => s.id == sleeve.id)) {
                            Navigator.pop(context);
                          }
                        },
                      ),
                    if (sleeve.kind == SleeveKind.playlist)
                      IconButton(
                        tooltip: 'Supprimer la playlist',
                        icon: Icon(Icons.delete_outline, color: theme.paper),
                        onPressed: () {
                          lib.deletePlaylist(sleeve.id.substring('playlist:'.length));
                          Navigator.pop(context);
                        },
                      ),
                  ],
                ),
              ),
              // Pochette + disque qui glisse hors de la pochette
              SliverToBoxAdapter(
                child: SizedBox(
                  height: cover + 20,
                  child: AnimatedBuilder(
                    animation: _slide,
                    builder: (context, _) {
                      final t = Curves.easeOutBack.transform(_slide.value);
                      return Stack(
                        alignment: Alignment.center,
                        children: [
                          Transform.translate(
                            offset: Offset(cover * 0.38 * t, 0),
                            child: Transform.rotate(
                              angle: t * 1.4,
                              child: VinylDisc(
                                size: cover * 0.95,
                                theme: theme,
                                title: sleeve.title,
                                coverPath: sleeve.coverPath,
                              ),
                            ),
                          ),
                          Transform.translate(
                            offset: Offset(-cover * 0.22 * t, 0),
                            child: Hero(
                              tag: 'sleeve-${sleeve.id}',
                              child: Container(
                                decoration: const BoxDecoration(
                                  boxShadow: [BoxShadow(color: Colors.black, blurRadius: 18, offset: Offset(6, 6))],
                                ),
                                child: CoverArt(path: sleeve.coverPath, title: sleeve.title, theme: theme, size: cover),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(sleeve.title, style: theme.display(34)),
                      const SizedBox(height: 4),
                      Text(sleeve.subtitle, style: theme.body(18, color: theme.neonAlt)),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: () => playFrom(0),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Écouter'),
                          ),
                          const SizedBox(width: 10),
                          Text('${sleeve.tracks.length} titres', style: theme.body(15, color: theme.paper.withValues(alpha: 0.6))),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: sleeve.tracks.length,
                itemBuilder: (context, i) {
                  final t = sleeve.tracks[i];
                  return InkWell(
                    onTap: () => playFrom(i),
                    onLongPress: () => showTrackActions(context, t),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      child: Row(
                        children: [
                          VinylDisc(size: 52, theme: theme, title: t.title, coverPath: t.coverPath, angle: i * 0.7),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 26,
                            child: Text('${t.trackNumber ?? i + 1}', style: theme.display(20, color: theme.neon)),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(18)),
                                Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                                    style: theme.body(14, color: theme.paper.withValues(alpha: 0.6))),
                              ],
                            ),
                          ),
                          Text(t.durationMs > 0 ? formatDuration(t.duration) : '', style: theme.body(14, color: theme.paper.withValues(alpha: 0.6))),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 100)),
            ],
          ),
        ),
      ),
      bottomNavigationBar: const SafeArea(child: MiniPlayer()),
    );
  }
}

String formatDuration(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}
