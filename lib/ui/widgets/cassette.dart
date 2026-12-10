import 'package:flutter/material.dart';

import '../../theme/platine_theme.dart';

/// Cassette audio vue de face : étiquette manuscrite + fenêtre aux deux bobines.
class CassetteTape extends StatelessWidget {
  final String title;
  final String artist;
  final PlatineTheme theme;
  final double width;
  final double reelAngle;
  const CassetteTape({
    super.key,
    required this.title,
    required this.artist,
    required this.theme,
    this.width = 150,
    this.reelAngle = 0,
  });

  @override
  Widget build(BuildContext context) {
    final h = width * 0.63;
    final shellColors = [const Color(0xFF26262B), const Color(0xFF3A6EA5), const Color(0xFFE8E2D4), const Color(0xFFD9483B)];
    final shell = shellColors[title.hashCode.abs() % shellColors.length];
    final labelColors = [theme.neon, theme.neonAlt, theme.paper, const Color(0xFFF2569B)];
    final label = labelColors[artist.hashCode.abs() % labelColors.length];
    return Container(
      width: width,
      height: h,
      decoration: BoxDecoration(
        color: shell,
        borderRadius: BorderRadius.circular(width * 0.05),
        border: Border.all(color: Colors.black, width: 2),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 6, offset: Offset(2, 4))],
      ),
      padding: EdgeInsets.all(width * 0.06),
      child: Container(
        decoration: BoxDecoration(color: label, borderRadius: BorderRadius.circular(3)),
        padding: EdgeInsets.symmetric(horizontal: width * 0.04, vertical: width * 0.025),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: theme.body(width * 0.095, color: theme.ink, weight: FontWeight.w800)),
            Container(height: 1, color: theme.ink.withValues(alpha: 0.4)),
            const Spacer(),
            // Fenêtre avec bobines
            Center(
              child: Container(
                width: width * 0.62,
                height: h * 0.26,
                decoration: BoxDecoration(
                  color: const Color(0xFF1B1B1F),
                  borderRadius: BorderRadius.circular(h * 0.15),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [_reel(h * 0.22), _reel(h * 0.22)],
                ),
              ),
            ),
            const Spacer(),
            Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: theme.body(width * 0.075, color: theme.ink.withValues(alpha: 0.75))),
          ],
        ),
      ),
    );
  }

  Widget _reel(double s) => Transform.rotate(
        angle: reelAngle,
        child: Container(
          width: s,
          height: s,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: theme.paper,
            border: Border.all(color: Colors.black, width: s * 0.12),
          ),
          child: Icon(Icons.settings, size: s * 0.6, color: Colors.black54),
        ),
      );
}
