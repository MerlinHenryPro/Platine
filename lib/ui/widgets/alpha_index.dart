import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/library_service.dart';
import '../../theme/platine_theme.dart';

/// Préférence : afficher l'index alphabétique à droite des listes.
bool alphaIndexEnabled(LibraryService lib) => lib.pref<bool>('alphaIndex') ?? true;

const _accents = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ä': 'a',
  'ã': 'a',
  'å': 'a',
  'ç': 'c',
  'é': 'e',
  'è': 'e',
  'ê': 'e',
  'ë': 'e',
  'í': 'i',
  'ì': 'i',
  'î': 'i',
  'ï': 'i',
  'ñ': 'n',
  'ó': 'o',
  'ò': 'o',
  'ô': 'o',
  'ö': 'o',
  'õ': 'o',
  'ú': 'u',
  'ù': 'u',
  'û': 'u',
  'ü': 'u',
  'ý': 'y',
  'ÿ': 'y',
  'œ': 'o',
  'æ': 'a',
};

/// Lettre d'index d'un nom : première lettre sans accent, « # » pour un chiffre ou un symbole.
String alphaLetter(String? s) {
  final t = (s ?? '').trim().toLowerCase();
  if (t.isEmpty) return '#';
  final c = _accents[t[0]] ?? t[0];
  final code = c.codeUnitAt(0);
  return code >= 97 && code <= 122 ? c.toUpperCase() : '#';
}

/// Première position de chaque lettre dans une liste déjà triée.
Map<String, int> alphaPositions<T>(List<T> items, String? Function(T) name) {
  final out = <String, int>{};
  for (var i = 0; i < items.length; i++) {
    out.putIfAbsent(alphaLetter(name(items[i])), () => i);
  }
  return out;
}

/// Place prise à droite par la colonne des lettres.
const double alphaIndexWidth = 22;

/// Une liste avec, à droite, la colonne des lettres : toucher ou glisser
/// sur une lettre fait défiler jusqu'au premier élément qui commence par elle.
class AlphaScroll extends StatelessWidget {
  final Widget child;

  /// Lettre → position du premier élément (dans l'ordre d'affichage).
  final Map<String, int>? positions;
  final void Function(int index) onJump;

  /// Défilement de la liste, pour que la molette marche aussi au-dessus des lettres.
  final ScrollController controller;
  const AlphaScroll({
    super.key,
    required this.child,
    required this.positions,
    required this.onJump,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    final p = positions;
    if (p == null || p.length < 2) return child;
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.only(right: alphaIndexWidth),
          child: child,
        ),
        Positioned(
          right: 0,
          top: 4,
          bottom: 96,
          width: 26,
          child: _LetterColumn(
            letters: p.keys.toList(),
            onLetter: (l) => onJump(p[l]!),
            onWheel: (dy) {
              if (controller.hasClients) controller.position.pointerScroll(dy);
            },
          ),
        ),
      ],
    );
  }
}

class _LetterColumn extends StatefulWidget {
  final List<String> letters;
  final void Function(String letter) onLetter;
  final void Function(double dy) onWheel;
  const _LetterColumn({required this.letters, required this.onLetter, required this.onWheel});

  @override
  State<_LetterColumn> createState() => _LetterColumnState();
}

class _LetterColumnState extends State<_LetterColumn> {
  String? _active;
  double _activeY = 0;

  /// Doigt (ou souris) qui tient la barre.
  int? _pointer;

  void _pick(double dy, double height) {
    final n = widget.letters.length;
    final i = (dy / height * n).floor().clamp(0, n - 1);
    final l = widget.letters[i];
    if (l == _active) return;
    HapticFeedback.selectionClick();
    setState(() {
      _active = l;
      _activeY = dy.clamp(0, height);
    });
    widget.onLetter(l);
  }

  void _release(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    setState(() => _active = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<PlatineTheme>();
    return LayoutBuilder(
      builder: (context, c) {
        final h = c.maxHeight;
        final n = widget.letters.length;
        // Trop de lettres pour la hauteur : on en montre une sur deux (toutes restent accessibles au glisser).
        final step = (n * 14 > h) ? 2 : 1;
        // La barre prend le doigt dès qu'il se pose : sinon un geste un peu de
        // travers part aux onglets (glissement horizontal) et rien ne défile.
        return Listener(
          onPointerDown: (e) {
            if (_pointer != null || e.buttons & kPrimaryButton == 0) return;
            _pointer = e.pointer;
            _pick(e.localPosition.dy, h);
          },
          onPointerMove: (e) {
            if (e.pointer == _pointer) _pick(e.localPosition.dy, h);
          },
          onPointerUp: _release,
          onPointerCancel: _release,
          onPointerSignal: (e) {
            if (e is! PointerScrollEvent) return;
            GestureBinding.instance.pointerSignalResolver.register(e, (_) => widget.onWheel(e.scrollDelta.dy));
          },
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: {
              EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                EagerGestureRecognizer.new,
                (_) {},
              ),
            },
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: _active != null ? 0.35 : 0.18),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (var i = 0; i < n; i += step)
                        Text(
                          widget.letters[i],
                          style: theme.body(
                            11,
                            weight: FontWeight.w700,
                            color: widget.letters[i] == _active ? theme.neon : theme.paper.withValues(alpha: 0.8),
                          ),
                        ),
                    ],
                  ),
                ),
                // Bulle avec la lettre choisie, à gauche du doigt.
                if (_active != null)
                  Positioned(
                    right: 40,
                    top: (_activeY - 28).clamp(-10.0, h - 46),
                    child: Container(
                      width: 56,
                      height: 56,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2A201B),
                        shape: BoxShape.circle,
                        border: Border.all(color: theme.neon, width: 2),
                        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 10)],
                      ),
                      child: Text(_active!, style: theme.display(28, color: theme.neon)),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Liste à hauteur de ligne fixe, avec l'index alphabétique (si [positions]).
class AlphaListView extends StatefulWidget {
  final int itemCount;
  final double itemExtent;
  final IndexedWidgetBuilder itemBuilder;
  final Map<String, int>? positions;
  final EdgeInsets padding;
  const AlphaListView({
    super.key,
    required this.itemCount,
    required this.itemExtent,
    required this.itemBuilder,
    this.positions,
    this.padding = const EdgeInsets.only(bottom: 90),
  });

  @override
  State<AlphaListView> createState() => _AlphaListViewState();
}

class _AlphaListViewState extends State<AlphaListView> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlphaScroll(
    controller: _scroll,
    positions: widget.positions,
    onJump: (i) {
      if (!_scroll.hasClients) return;
      final target = widget.padding.top + i * widget.itemExtent;
      _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
    },
    child: ListView.builder(
      controller: _scroll,
      padding: widget.padding,
      itemExtent: widget.itemExtent,
      itemCount: widget.itemCount,
      itemBuilder: widget.itemBuilder,
    ),
  );
}
