import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/audio_handler.dart';
import '../../services/cast/cast_device.dart';
import '../../services/cast/cast_service.dart';
import '../../theme/platine_theme.dart';
import '../widgets/sticker.dart';

/// Choisir où la musique joue : cet appareil, une enceinte ou un téléviseur du réseau.
Future<void> showCastSheet(BuildContext context) {
  final service = context.read<CastService>()..search();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF211915),
    builder: (c) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.8),
      child: const CastSheet(),
    ),
  ).whenComplete(service.stopSearch);
}

class CastSheet extends StatelessWidget {
  const CastSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final audio = context.read<PlatineAudioHandler>();
    final cast = context.watch<CastService>();
    final faded = theme.paper.withValues(alpha: 0.6);
    final devices = cast.devices;
    final current = cast.current;

    Widget row(IconData icon, String name, String? detail,
        {required bool selected, bool busy = false, required VoidCallback onTap}) {
      final color = selected ? theme.neon : theme.paper;
      return ListTile(
        leading: Icon(icon, color: color),
        title: Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.body(17, color: color, weight: selected ? FontWeight.w700 : FontWeight.w500)),
        subtitle: detail == null
            ? null
            : Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.body(13, color: faded)),
        trailing: busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : selected
                ? Icon(Icons.check_rounded, color: theme.neon)
                : null,
        onTap: onTap,
      );
    }

    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
            child: Row(
              children: [
                Expanded(child: Sticker('Écouter sur', theme: theme, size: 17)),
                if (cast.searching)
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                else
                  IconButton(
                    tooltip: 'Chercher à nouveau',
                    icon: Icon(Icons.refresh_rounded, color: theme.paper),
                    onPressed: cast.search,
                  ),
              ],
            ),
          ),
          row(Icons.headphones_rounded, 'Cet appareil', null,
              selected: current == null && cast.connecting == null, onTap: cast.disconnect),
          for (final d in devices)
            row(castIcon(d), d.name, castDetail(d),
                selected: d.id == current?.id,
                busy: d.id == cast.connecting?.id,
                onTap: () => cast.connect(d)),
          if (current != null) CastVolume(audio: audio, theme: theme),
          if (devices.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Text(
                cast.searching
                    ? 'Recherche des enceintes et téléviseurs sur ton Wi-Fi…'
                    : 'Aucun appareil trouvé. Vérifie qu\'il est allumé et sur le même Wi-Fi que cet appareil. '
                        'Un VPN actif ou un réseau « invité » peut aussi bloquer la recherche.',
                style: theme.body(15, color: faded),
              ),
            ),
        ],
      ),
    );
  }
}

IconData castIcon(CastDevice d) => d.isGroup
    ? Icons.speaker_group_rounded
    : d.hasScreen
        ? Icons.tv_rounded
        : Icons.speaker_rounded;

String castDetail(CastDevice d) => [
      if (d.isGroup) 'Groupe d\'enceintes' else if (d.model.isNotEmpty && d.model != d.name) d.model,
      d.protocol == CastProtocol.google ? 'Google Cast' : 'DLNA',
    ].join(' · ');

/// Volume de l'enceinte en cours.
class CastVolume extends StatefulWidget {
  const CastVolume({super.key, required this.audio, required this.theme});
  final PlatineAudioHandler audio;
  final PlatineTheme theme;

  @override
  State<CastVolume> createState() => _CastVolumeState();
}

class _CastVolumeState extends State<CastVolume> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<double>(
      stream: widget.audio.volumeStream,
      initialData: widget.audio.volume,
      builder: (context, snap) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Icon(Icons.volume_up_rounded, color: widget.theme.paper.withValues(alpha: 0.7)),
            Expanded(
              child: Slider(
                value: (_drag ?? snap.data ?? 1).clamp(0.0, 1.0),
                onChanged: (v) => setState(() => _drag = v),
                // Une seule commande, au relâchement : l'enceinte ne suivrait pas le doigt.
                onChangeEnd: (v) {
                  widget.audio.setVolume(v);
                  setState(() => _drag = null);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bouton « où joue la musique » : discret ici, allumé avec le nom de l'enceinte.
class CastButton extends StatelessWidget {
  /// Avec le nom de l'appareil à côté de l'icône.
  final bool label;
  const CastButton({super.key, this.label = false});

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    final cast = context.watch<CastService>();
    final audio = context.read<PlatineAudioHandler>();
    final device = cast.current;
    final color = device != null ? theme.neon : theme.paper.withValues(alpha: 0.7);
    final icon = Icon(device != null ? Icons.cast_connected_rounded : Icons.cast_rounded, color: color, size: 20);
    if (!label) {
      return IconButton(
        tooltip: device == null ? 'Écouter sur une enceinte' : 'Sur ${device.name}',
        icon: icon,
        onPressed: () => showCastSheet(context),
      );
    }
    return TextButton.icon(
      onPressed: () => showCastSheet(context),
      icon: icon,
      label: StreamBuilder<void>(
        stream: cast.output?.changes,
        builder: (context, _) => Text(
          cast.connecting != null
              ? 'Connexion à ${cast.connecting!.name}…'
              : device == null
                  ? 'Écouter sur une enceinte'
                  : audio.cast?.converting ?? false
                      ? 'Préparation pour ${device.name}…'
                      : 'Sur ${device.name}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.body(14, color: color),
        ),
      ),
    );
  }
}

/// Affiche les messages de la diffusion (appareil perdu, morceau refusé), où qu'on soit.
class CastNotices extends StatefulWidget {
  final Widget child;
  const CastNotices({super.key, required this.child});

  @override
  State<CastNotices> createState() => _CastNoticesState();
}

class _CastNoticesState extends State<CastNotices> {
  late final CastService _cast = context.read<CastService>();

  @override
  void initState() {
    super.initState();
    _cast.notice.addListener(_show);
  }

  @override
  void dispose() {
    _cast.notice.removeListener(_show);
    super.dispose();
  }

  void _show() {
    final message = _cast.notice.value;
    if (message == null || !mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
    _cast.notice.value = null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
