import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';

/// Sharp geometric piggy bank emblem constructed from a stylized letter N.
class NexusPigLogo extends StatelessWidget {
  const NexusPigLogo({super.key, this.size = 42});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Логотип NEXUS PIG',
      image: true,
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _NexusPigLogoPainter()),
      ),
    );
  }
}

class _NexusPigLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 128.0;
    canvas.save();
    canvas.scale(s, s);

    // Rounded emblem background.
    final bgRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(4, 4, 120, 120),
      const Radius.circular(28),
    );
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[NexusColors.elevatedSurface, NexusColors.background],
      ).createShader(const Rect.fromLTWH(4, 4, 120, 120));
    canvas.drawRRect(bgRect, bgPaint);

    // Subtle emerald-tinted border.
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = NexusColors.border;
    canvas.drawRRect(bgRect, borderPaint);

    // Top coin slot.
    final slotPaint = Paint()..color = NexusColors.brightAccent;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(48, 24, 26, 5),
        const Radius.circular(2.5),
      ),
      slotPaint,
    );

    final primaryPaint = Paint()..color = NexusColors.primary;

    // Left vertical pillar of the stylized N.
    canvas.drawRect(const Rect.fromLTWH(28, 42, 16, 54), primaryPaint);

    // Right vertical pillar with angled geometric ear.
    final rightPillar = Path()
      ..moveTo(74, 42)
      ..lineTo(86, 28)
      ..lineTo(92, 42)
      ..lineTo(92, 96)
      ..lineTo(74, 96)
      ..close();
    canvas.drawPath(rightPillar, primaryPaint);

    // Diagonal structural beam of the stylized N.
    final diagonal = Path()
      ..moveTo(28, 42)
      ..lineTo(45, 42)
      ..lineTo(92, 96)
      ..lineTo(75, 96)
      ..close();
    final diagonalPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.bottomLeft,
        end: Alignment.topRight,
        colors: <Color>[NexusColors.primary, NexusColors.brightAccent],
      ).createShader(const Rect.fromLTWH(28, 42, 64, 54));
    canvas.drawPath(diagonal, diagonalPaint);

    // Minimalist beveled snout on the right.
    final snout = Path()
      ..moveTo(92, 54)
      ..lineTo(104, 58)
      ..lineTo(104, 74)
      ..lineTo(92, 78)
      ..close();
    canvas.drawPath(snout, slotPaint);

    final darkCutoutPaint = Paint()..color = NexusColors.background;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(97, 62, 3, 8),
        const Radius.circular(1.5),
      ),
      darkCutoutPaint,
    );

    // Minimalist angular tail notch on the left.
    final tail = Path()
      ..moveTo(28, 58)
      ..lineTo(20, 53)
      ..lineTo(20, 61)
      ..lineTo(28, 65)
      ..close();
    canvas.drawPath(tail, slotPaint);

    // Crisp eye point.
    canvas.drawCircle(const Offset(83, 52), 3, darkCutoutPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
