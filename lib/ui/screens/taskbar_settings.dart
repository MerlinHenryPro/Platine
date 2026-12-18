import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/taskbar_service.dart';
import '../../theme/platine_theme.dart';

/// Réglages > Barre des tâches (Windows) : widget, panneau, visualiseur, démarrage,
/// et FluentFlyout s'il est installé.
class TaskbarSettingsCard extends StatelessWidget {
  final BoxDecoration decoration;
  const TaskbarSettingsCard({super.key, required this.decoration});

  @override
  Widget build(BuildContext context) {
    if (!Platform.isWindows) return const SizedBox.shrink();
    final theme = context.read<PlatineTheme>();
    final tb = context.watch<TaskbarService>();
    final muted = theme.body(14, color: theme.paper.withValues(alpha: 0.6));
    return Container(
      decoration: decoration,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Barre des tâches', style: theme.display(22)),
          const SizedBox(height: 4),
          Text(
            'Un widget dans la barre des tâches (pochette, titre, visualiseur) et un panneau pour '
            'contrôler ce qui joue sur le PC, quelle que soit l\'appli : Platine, Spotify, YouTube…',
            style: muted,
          ),
          if (!tb.available) ...[
            const SizedBox(height: 10),
            Text('Le module « Platine Barre » est absent de cette installation. '
                'Il arrivera avec la prochaine mise à jour.', style: theme.body(15)),
          ] else ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: tb.running,
              onChanged: (v) => tb.setEnabled(v),
              title: Text('Activer (tourne en arrière-plan)', style: theme.body(15)),
              subtitle: Text(tb.running ? 'Icône vinyle dans la zone de notification' : 'Arrêté', style: muted),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: tb.startWithWindows,
              onChanged: (v) => tb.setStartWithWindows(v),
              title: Text('Lancer au démarrage de Windows', style: theme.body(15)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: tb.widgetEnabled,
              onChanged: (v) => tb.setWidgetEnabled(v),
              title: Text('Afficher le widget dans la barre', style: theme.body(15)),
              subtitle: Text('Sinon, seulement l\'icône de notification (gardé après un redémarrage)', style: muted),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: tb.visualizer,
              onChanged: (v) => tb.setVisualizer(v),
              title: Text('Visualiseur audio', style: theme.body(15)),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Row(
                children: [
                  Expanded(child: Text('Position du widget', style: theme.body(15))),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'left', label: Text('À gauche')),
                      ButtonSegment(value: 'right', label: Text('Près de l\'horloge')),
                    ],
                    selected: {tb.position == 'left' ? 'left' : 'right'},
                    onSelectionChanged: (s) => tb.setPosition(s.first),
                  ),
                ],
              ),
            ),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton.tonal(
                  onPressed: tb.openPanel,
                  child: const Text('Ouvrir le panneau de lecture'),
                ),
              ],
            ),
            if (tb.fluentFlyoutInstalled) ...[
              const SizedBox(height: 16),
              FluentFlyoutNotice(service: tb),
            ],
          ],
        ],
      ),
    );
  }
}

/// Encadré FluentFlyout : Platine fait la même chose, on propose de le mettre en pause
/// (rien n'est désinstallé, et rien n'est fait sans clic).
class FluentFlyoutNotice extends StatelessWidget {
  final TaskbarService service;
  const FluentFlyoutNotice({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.neon.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('FluentFlyout est installé', style: theme.body(15, weight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
            'Platine Barre le remplace (widget, panneau, visualiseur). Pour éviter deux widgets, '
            'tu peux le fermer maintenant et le désactiver au démarrage. Il reste installé : '
            'tu pourras le réactiver quand tu veux.',
            style: theme.body(14, color: theme.paper.withValues(alpha: 0.7)),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (service.fluentFlyoutRunning)
                FilledButton.tonal(
                  onPressed: service.closeFluentFlyout,
                  child: const Text('Fermer FluentFlyout'),
                ),
              TextButton(
                onPressed: service.openStartupApps,
                child: const Text('Désactiver au démarrage…'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Au lancement sur PC : si FluentFlyout tourne, on demande une fois quoi en faire.
class FluentFlyoutPrompt extends StatefulWidget {
  final Widget child;
  const FluentFlyoutPrompt({super.key, required this.child});

  @override
  State<FluentFlyoutPrompt> createState() => _FluentFlyoutPromptState();
}

class _FluentFlyoutPromptState extends State<FluentFlyoutPrompt> {
  TaskbarService? _tb;

  @override
  void initState() {
    super.initState();
    if (!Platform.isWindows) return;
    _tb = context.read<TaskbarService>()..addListener(_maybeAsk);
  }

  @override
  void dispose() {
    _tb?.removeListener(_maybeAsk);
    super.dispose();
  }

  Future<void> _maybeAsk() async {
    final tb = _tb!;
    if (!tb.fluentFlyoutRunning || !tb.running || !mounted) return;
    tb.removeListener(_maybeAsk);
    if (await tb.fluentFlyoutAsked()) return;
    await tb.setFluentFlyoutAsked();
    if (!mounted) return;
    final theme = context.read<PlatineTheme>();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2A201B),
        title: Text('FluentFlyout est lancé', style: theme.display(22)),
        content: Text(
          'Platine a maintenant son propre widget de barre des tâches, avec visualiseur et '
          'panneau de contrôle pour toutes tes applis. Avec FluentFlyout en plus, tu aurais '
          'deux widgets.\n\nVeux-tu fermer FluentFlyout ? Il n\'est pas désinstallé ; pour qu\'il '
          'ne revienne pas au prochain démarrage, désactive-le dans les applis de démarrage.',
          style: theme.body(15),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Garder les deux')),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              tb.openStartupApps();
            },
            child: const Text('Applis de démarrage…'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              tb.closeFluentFlyout();
            },
            child: const Text('Fermer FluentFlyout'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
