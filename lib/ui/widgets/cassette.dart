import 'package:flutter/material.dart';

import '../../theme/platine_theme.dart';
import 'cover_art.dart';

/// Cassette audio vue de face : étiquette manuscrite + fenêtre aux deux bobines.
class CassetteTape extends StatelessWidget {
  final String title;
  final String artist;
  final PlatineTheme theme;
  final double width;
  final double reelAngle;

  /// Pochette du morceau, collée sur l'étiquette.
  final String? coverPath;
  const CassetteTape({
    this.coverPath,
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
    final shellColors = [
      const Color(0xFF2B2522),
      const Color(0xFF5B4636),
      const Color(0xFFD9CDB8),
      const Color(0xFF6B3B2E),
    ];
    final shell = shellColors[title.hashCode.abs() % shellColors.length];
    final labelColors = [
      const Color(0xFFF1E6D2),
      const Color(0xFFE3CFA9),
      const Color(0xFFD9B98C),
      const Color(0xFFE9DCC8),
    ];
    final label = labelColors[artist.hashCode.abs() % labelColors.length];
    return Container(
      width: width,
      height: h,
      decoration: BoxDecoration(
        color: shell,
        borderRadius: BorderRadius.circular(width * 0.05),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 6, offset: Offset(1, 3))],
      ),
      padding: EdgeInsets.all(width * 0.06),
      child: Container(
        decoration: BoxDecoration(color: label, borderRadius: BorderRadius.circular(3)),
        padding: EdgeInsets.symmetric(horizontal: width * 0.04, vertical: width * 0.025),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (coverPath != null)
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: CoverArt(path: coverPath, title: title, theme: theme, size: h * 0.26),
                  ),
                  SizedBox(width: width * 0.04),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.body(width * 0.09, color: theme.ink, weight: FontWeight.w600).copyWith(height: 1.05),
                    ),
                  ),
                ],
              )
            else ...[
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.body(width * 0.1, color: theme.ink, weight: FontWeight.w600),
              ),
              Container(height: 1, color: theme.ink.withValues(alpha: 0.4)),
            ],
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
            Text(
              artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.body(width * 0.075, color: theme.ink.withValues(alpha: 0.75)),
            ),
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
