import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/library_service.dart';
import '../../services/mp3_service.dart';
import '../../theme/platine_theme.dart';

const _formatPref = 'downloadFormat';

/// Demande le format (et le débit) d'un téléchargement ; null si on annule.
/// Le dernier choix est mémorisé et proposé d'office.
Future<OutputFormat?> pickDownloadFormat(BuildContext context, String title) async {
  final lib = context.read<LibraryService>();
  final picked = await showModalBottomSheet<OutputFormat>(
    context: context,
    backgroundColor: const Color(0xFF2A201B),
    isScrollControlled: true,
    builder: (_) => FormatSheet(title: title, initial: OutputFormat.parse(lib.pref<String>(_formatPref))),
  );
  if (picked != null) lib.setPref(_formatPref, '$picked');
  return picked;
}

class FormatSheet extends StatefulWidget {
  final String title;
  final OutputFormat initial;
  const FormatSheet({super.key, required this.title, required this.initial});

  @override
  State<FormatSheet> createState() => _FormatSheetState();
}

class _FormatSheetState extends State<FormatSheet> {
  late OutputFormat _format = widget.initial;

  static const _about = {
    'mp3': 'Lu partout.',
    'm4a': 'Le fichier de YouTube, sans conversion ni perte.',
    'opus': 'Petits fichiers, bonne qualité, moins compatible.',
    'flac': 'Gros fichiers. Le son ne sera pas meilleur que celui de YouTube.',
    'wav': 'Très gros fichiers. Le son ne sera pas meilleur que celui de YouTube.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final faded = theme.body(13, color: theme.paper.withValues(alpha: 0.7));
    final bitrates = OutputFormat.bitrates[_format.ext];

    Widget chip(String label, bool selected, OutputFormat value) => ChoiceChip(
          label: Text(label),
          labelStyle: theme.body(14, color: selected ? theme.ink : theme.paper),
          checkmarkColor: theme.ink,
          backgroundColor: Colors.transparent,
          selectedColor: theme.neon,
          side: BorderSide(color: selected ? theme.neon : theme.paper.withValues(alpha: 0.3)),
          selected: selected,
          onSelected: (_) => setState(() => _format = value),
        );

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.display(20)),
            const SizedBox(height: 16),
            Text('Format', style: theme.body(15)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final ext in OutputFormat.available)
                chip(ext.toUpperCase(), _format.ext == ext, _format.ext == ext ? _format : OutputFormat(ext)),
            ]),
            const SizedBox(height: 6),
            Text(_about[_format.ext] ?? '', style: faded),
            if (bitrates != null) ...[
              const SizedBox(height: 16),
              Text('Débit (kbps)', style: theme.body(15)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                chip('Auto', _format.kbps == null, OutputFormat(_format.ext)),
                for (final k in bitrates) chip('$k', _format.kbps == k, OutputFormat(_format.ext, k)),
              ]),
              const SizedBox(height: 6),
              Text(
                'YouTube fournit environ 128 kbps (256 avec Premium). '
                'Un débit plus élevé limite la perte à la conversion et donne un fichier plus gros.',
                style: faded,
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              icon: const Icon(Icons.download_rounded),
              label: const Text('Télécharger'),
              onPressed: () => Navigator.pop(context, _format),
            ),
          ],
        ),
      ),
    );
  }
}
