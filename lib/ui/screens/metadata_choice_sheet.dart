import 'package:flutter/material.dart';

import '../../services/tag_writer.dart';
import '../../theme/platine_theme.dart';

/// Ce que la personne a choisi dans une proposition trouvée en ligne.
class MetadataChoice {
  final Set<TagField> fields;

  /// true : écrire tout de suite dans le fichier ; false : remplir le formulaire.
  final bool write;
  const MetadataChoice(this.fields, {required this.write});
}

/// Choix, champ par champ, des infos à garder d'une proposition en ligne.
class MetadataChoiceSheet extends StatefulWidget {
  final PlatineTheme theme;
  final Map<TagField, String> current;
  final Map<TagField, String> proposed;
  final String? coverUrl;
  final bool hasCover;
  final int trackCount;
  final bool canWrite;

  const MetadataChoiceSheet({
    super.key,
    required this.theme,
    required this.current,
    required this.proposed,
    required this.coverUrl,
    required this.hasCover,
    required this.trackCount,
    required this.canWrite,
  });

  @override
  State<MetadataChoiceSheet> createState() => _MetadataChoiceSheetState();
}

class _MetadataChoiceSheetState extends State<MetadataChoiceSheet> {
  late final List<TagField> _all = [
    ...widget.proposed.keys,
    if (widget.coverUrl != null) TagField.cover,
  ];

  // Tout est coché, sauf la pochette s'il y en a déjà une : une pochette rare
  // ne doit pas être remplacée sans qu'on le veuille.
  late final Set<TagField> _picked = {
    ...widget.proposed.keys,
    if (widget.coverUrl != null && !widget.hasCover) TagField.cover,
  };

  void _done(bool write) => Navigator.pop(context, MetadataChoice({..._picked}, write: write));

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final muted = theme.paper.withValues(alpha: 0.6);
    final everything = _picked.length == _all.length;

    Widget line(TagField f) {
      final before = widget.current[f] ?? '', after = widget.proposed[f] ?? '';
      return CheckboxListTile(
        key: ValueKey(f),
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        controlAffinity: ListTileControlAffinity.leading,
        value: _picked.contains(f),
        onChanged: (v) => setState(() => v == true ? _picked.add(f) : _picked.remove(f)),
        title: Text(f == TagField.cover ? f.label : '${f.label} : $after', style: theme.body(15)),
        subtitle: Text(
          f == TagField.cover
              ? (widget.hasCover ? 'Remplace la pochette actuelle' : 'Pas de pochette pour le moment')
              : before.isEmpty
                  ? 'Vide pour le moment'
                  : before == after
                      ? 'Déjà la même'
                      : 'Actuellement : $before',
          style: theme.body(13, color: muted),
        ),
        secondary: f == TagField.cover
            ? ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.network(
                  widget.coverUrl!,
                  width: 48,
                  height: 48,
                  cacheWidth: 144,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Icon(Icons.album),
                ),
              )
            : null,
      );
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const SizedBox(width: 8),
                  Expanded(child: Text('Infos à garder', style: theme.display(22))),
                  TextButton(
                    onPressed: () => setState(() => everything ? _picked.clear() : _picked.addAll(_all)),
                    child: Text(everything ? 'Tout décocher' : 'Tout cocher'),
                  ),
                ],
              ),
              if (widget.trackCount > 1)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text('Pour les ${widget.trackCount} morceaux de l\'album',
                      style: theme.body(13, color: muted)),
                ),
              Flexible(child: ListView(shrinkWrap: true, children: [for (final f in _all) line(f)])),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: _picked.isEmpty ? null : () => _done(false),
                    child: const Text('Remplir le formulaire'),
                  ),
                  if (widget.canWrite)
                    FilledButton(
                      onPressed: _picked.isEmpty ? null : () => _done(true),
                      child: Text(widget.trackCount > 1 ? 'Écrire dans les fichiers' : 'Écrire dans le fichier'),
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
