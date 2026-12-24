import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/file_explorer.dart';
import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/brick_wall.dart';
import 'track_actions.dart';

/// Dossiers de musique : ceux que Platine relit au rescan, et ceux qu'elle ignore.
class FoldersScreen extends StatelessWidget {
  const FoldersScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const FoldersScreen());

  Future<void> _ignoreOther(BuildContext context) async {
    final dir = await context.read<LibraryService>().chooseFolder('Dossier à ignorer');
    if (dir != null && context.mounted) await ignoreFolderFlow(context, dir);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final lib = context.watch<LibraryService>();
    final dim = theme.paper.withValues(alpha: 0.6);
    final followed = lib.followedFolders, ignored = lib.ignoredFolders;
    final removed = lib.removedCount;

    Widget card(String title, String help, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Material(
        color: const Color(0xFF221A16).withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.display(22)),
              const SizedBox(height: 4),
              Text(help, style: theme.body(14, color: dim)),
              const SizedBox(height: 6),
              ...children,
            ],
          ),
        ),
      ),
    );

    Widget row(String dir, {required IconData icon, required String count, required Widget action}) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: theme.neon),
      title: Text(dir.split(RegExp(r'[/\\]')).lastWhere((s) => s.isNotEmpty, orElse: () => dir), style: theme.body(16)),
      subtitle: Text('$dir\n$count', style: theme.body(13, color: dim)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (FileExplorer.canShow(dir))
            IconButton(
              tooltip: 'Ouvrir dans l\'explorateur de fichiers',
              icon: Icon(Icons.open_in_new_rounded, size: 20, color: theme.paper),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final err = await FileExplorer.showFolder(dir);
                if (err != null) messenger.showSnackBar(SnackBar(content: Text(err)));
              },
            ),
          action,
        ],
      ),
    );

    String titles(int n) => '$n titre${n > 1 ? 's' : ''}';

    return Scaffold(
      body: BrickWall(
        theme: theme,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back_rounded, color: theme.paper),
                    onPressed: () => Navigator.pop(context),
                  ),
                  Expanded(child: Text('Dossiers de musique', style: theme.display(28))),
                ],
              ),
              if (lib.loading)
                ValueListenableBuilder(
                  valueListenable: lib.scanProgress,
                  builder: (context, p, _) => Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinearProgressIndicator(value: p == null ? null : p.$1 / p.$2),
                        const SizedBox(height: 6),
                        Text(
                          p == null ? 'Recherche des fichiers…' : 'Lecture des morceaux : ${p.$1} sur ${p.$2}',
                          style: theme.body(14),
                        ),
                      ],
                    ),
                  ),
                ),
              card('Dossiers suivis', 'Un rescan y cherche les morceaux ajoutés, déplacés ou supprimés.', [
                if (followed.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('Aucun dossier pour l\'instant.', style: theme.body(15)),
                  ),
                for (final d in followed)
                  row(
                    d,
                    icon: Icons.folder_rounded,
                    count: titles(lib.tracksIn(d)),
                    action: IconButton(
                      tooltip: 'Ne plus regarder dans ce dossier',
                      icon: Icon(Icons.folder_off_rounded, size: 20, color: theme.paper),
                      onPressed: lib.loading ? null : () => ignoreFolderFlow(context, d),
                    ),
                  ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: lib.loading || followed.isEmpty ? null : () => rescanFlow(context),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Rescanner'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: lib.loading
                          ? null
                          : () async {
                              final r = await lib.pickFolder();
                              if (context.mounted) await showScanResult(context, r);
                            },
                      icon: const Icon(Icons.create_new_folder_outlined),
                      label: const Text('Ajouter un dossier'),
                    ),
                  ],
                ),
                if (removed > 0) ...[
                  const SizedBox(height: 10),
                  Text(
                    '${titles(removed)} retiré${removed > 1 ? 's' : ''} à la main : le rescan ne les remet pas.',
                    style: theme.body(14, color: dim),
                  ),
                  TextButton(
                    onPressed: lib.loading
                        ? null
                        : () async {
                            await lib.forgetRemoved();
                            if (context.mounted) await rescanFlow(context);
                          },
                    child: const Text('Les remettre'),
                  ),
                ],
              ]),
              card(
                'Dossiers ignorés',
                'Platine n\'y regarde plus, sous-dossiers compris. Les fichiers restent en place, '
                    'et les infos et playlists reviennent si tu reprends le dossier.',
                [
                  for (final d in ignored)
                    row(
                      d,
                      icon: Icons.folder_off_rounded,
                      count: '${titles(lib.hiddenIn(d))} masqué${lib.hiddenIn(d) > 1 ? 's' : ''}',
                      action: TextButton(
                        onPressed: lib.loading
                            ? null
                            : () async {
                                final r = await lib.followFolder(d);
                                if (context.mounted) await showScanResult(context, r);
                              },
                        child: const Text('Reprendre'),
                      ),
                    ),
                  const SizedBox(height: 6),
                  FilledButton.tonalIcon(
                    onPressed: lib.loading ? null : () => _ignoreOther(context),
                    icon: const Icon(Icons.folder_off_outlined),
                    label: const Text('Ignorer un dossier'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
