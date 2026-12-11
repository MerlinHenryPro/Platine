import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';

/// Thème « salon cosy » : briques chaudes, bois, lumière ambrée.
/// Toutes les couleurs viennent d'un fichier JSON (assets/themes/default.json)
/// qu'on pourra remplacer par un fichier utilisateur : <support>/themes/theme.json.
class PlatineTheme {
  final String name;
  final Color background;
  final Color brick;
  final Color brickDark;
  final Color mortar;
  final Color wood;
  final Color woodDark;
  final Color woodLight;
  final Color neon; // accent principal
  final Color neonAlt; // accent secondaire
  final Color ink; // texte foncé sur étiquettes
  final Color paper; // étiquettes, cassettes
  final Color vinyl;
  final Color platter;
  final Color cardboard;

  const PlatineTheme({
    required this.name,
    required this.background,
    required this.brick,
    required this.brickDark,
    required this.mortar,
    required this.wood,
    required this.woodDark,
    required this.woodLight,
    required this.neon,
    required this.neonAlt,
    required this.ink,
    required this.paper,
    required this.vinyl,
    required this.platter,
    required this.cardboard,
  });

  static Color _c(Map<String, dynamic> j, String k, Color fallback) {
    final v = j[k];
    if (v is! String) return fallback;
    final hex = v.replaceFirst('#', '');
    final n = int.tryParse(hex.length == 6 ? 'FF$hex' : hex, radix: 16);
    return n == null ? fallback : Color(n);
  }

  factory PlatineTheme.fromJson(Map<String, dynamic> j) {
    const d = PlatineTheme.fallback;
    final c = (j['colors'] as Map?)?.cast<String, dynamic>() ?? {};
    return PlatineTheme(
      name: j['name'] as String? ?? d.name,
      background: _c(c, 'background', d.background),
      brick: _c(c, 'brick', d.brick),
      brickDark: _c(c, 'brickDark', d.brickDark),
      mortar: _c(c, 'mortar', d.mortar),
      wood: _c(c, 'wood', d.wood),
      woodDark: _c(c, 'woodDark', d.woodDark),
      woodLight: _c(c, 'woodLight', d.woodLight),
      neon: _c(c, 'neon', d.neon),
      neonAlt: _c(c, 'neonAlt', d.neonAlt),
      ink: _c(c, 'ink', d.ink),
      paper: _c(c, 'paper', d.paper),
      vinyl: _c(c, 'vinyl', d.vinyl),
      platter: _c(c, 'platter', d.platter),
      cardboard: _c(c, 'cardboard', d.cardboard),
    );
  }

  static const fallback = PlatineTheme(
    name: 'Salon cosy',
    background: Color(0xFF1C1512),
    brick: Color(0xFFA9634A),
    brickDark: Color(0xFF7C4432),
    mortar: Color(0xFF4A3B32),
    wood: Color(0xFF8A5A3B),
    woodDark: Color(0xFF573722),
    woodLight: Color(0xFFB57D54),
    neon: Color(0xFFE8A85C),
    neonAlt: Color(0xFFD8C3A0),
    ink: Color(0xFF1C1512),
    paper: Color(0xFFF3E9DC),
    vinyl: Color(0xFF121012),
    platter: Color(0xFF3A2A20),
    cardboard: Color(0xFFB48B60),
  );

  /// Thème utilisateur s'il existe, sinon celui embarqué.
  static Future<PlatineTheme> load() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final user = File('${dir.path}/themes/theme.json');
      if (await user.exists()) {
        return PlatineTheme.fromJson(jsonDecode(await user.readAsString()) as Map<String, dynamic>);
      }
      final raw = await rootBundle.loadString('assets/themes/default.json');
      return PlatineTheme.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return fallback;
    }
  }

  /// Titres : serif douce (Fraunces). Texte courant : DM Sans.
  TextStyle display(double size, {Color? color}) => GoogleFonts.fraunces(
        fontSize: size * 0.82,
        color: color ?? paper,
        fontWeight: FontWeight.w600,
        height: 1.1,
      );

  TextStyle body(double size, {Color? color, FontWeight weight = FontWeight.w500}) =>
      GoogleFonts.dmSans(fontSize: size * 0.88, color: color ?? paper, fontWeight: weight);

  ThemeData toMaterial() => ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: background,
        colorScheme: ColorScheme.dark(
          primary: neon,
          secondary: neonAlt,
          surface: const Color(0xFF1E1B24),
          onPrimary: ink,
        ),
        fontFamily: GoogleFonts.dmSans().fontFamily,
        sliderTheme: SliderThemeData(
          activeTrackColor: neon,
          inactiveTrackColor: paper.withValues(alpha: 0.15),
          thumbColor: neon,
          overlayColor: neon.withValues(alpha: 0.2),
          trackHeight: 4,
        ),
      );
}
