import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';

/// Flat, razor-sharp architectural glyph combining a stylized letter N with a
/// minimalist piggy bank silhouette and crisp negative-space separation.
class NexusPigLogo extends StatelessWidget {
  const NexusPigLogo({super.key, this.size = 34});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'NEXUS PIG logo',
      image: true,
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _NexusPigLogoPainter(context.nexusColors)),
      ),
    );
  }
}

class _NexusPigLogoPainter extends CustomPainter {
  const _NexusPigLogoPainter(this.colors);

  final NexusColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 64.0;
    canvas.save();
    canvas.scale(s, s);

    final primaryPaint = Paint()..color = colors.primary;
    final lightPaint = Paint()..color = colors.textPrimary;
    final cutoutPaint = Paint()..color = colors.background;

    // Top coin slot.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(20, 8, 16, 3.2),
        const Radius.circular(1.6),
      ),
      primaryPaint,
    );

    // Left vertical pillar of stylized N.
    canvas.drawRect(const Rect.fromLTWH(9, 17, 9.5, 36), lightPaint);

    // Right vertical pillar with angled geometric ear.
    final rightPillar = Path()
      ..moveTo(39.5, 17)
      ..lineTo(46, 8.5)
      ..lineTo(49.5, 17)
      ..lineTo(49.5, 53)
      ..lineTo(39.5, 53)
      ..close();
    canvas.drawPath(rightPillar, lightPaint);

    // Crisp emerald diagonal structural beam with clean separation.
    final diagonal = Path()
      ..moveTo(18.5, 17)
      ..lineTo(27.5, 17)
      ..lineTo(40.5, 53)
      ..lineTo(31.5, 53)
      ..close();
    canvas.drawPath(diagonal, primaryPaint);

    // Subtle negative-space vertical hairlines separating N strokes.
    final gapPaint = Paint()
      ..color = colors.background
      ..strokeWidth = 1.4;
    canvas.drawLine(const Offset(18.5, 17), const Offset(18.5, 53), gapPaint);
    canvas.drawLine(const Offset(39.5, 17), const Offset(39.5, 53), gapPaint);

    // Beveled geometric snout with crisp gap from right pillar.
    final snout = Path()
      ..moveTo(51, 27)
      ..lineTo(58, 29.5)
      ..lineTo(58, 39)
      ..lineTo(51, 41.5)
      ..close();
    canvas.drawPath(snout, lightPaint);

    // Snout nostril slit.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(54, 31.5, 1.8, 5.5),
        const Radius.circular(0.9),
      ),
      cutoutPaint,
    );

    // Minimalist angular tail notch on the left.
    final tail = Path()
      ..moveTo(8, 29)
      ..lineTo(3, 26)
      ..lineTo(3, 31)
      ..lineTo(8, 33.5)
      ..close();
    canvas.drawPath(tail, primaryPaint);

    // Crisp eye point.
    canvas.drawCircle(const Offset(44.5, 24), 1.9, cutoutPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _NexusPigLogoPainter oldDelegate) =>
      oldDelegate.colors != colors;
}
