import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';

/// Original minimalist vector artwork depicting the Google Pixel 11 Pro
/// hardware silhouette (matte titanium chassis gradient, chamfered edge
/// highlight, and signature horizontal camera bar with optical glass glint).
class PixelProductArtwork extends StatelessWidget {
  const PixelProductArtwork({super.key, this.width = 60, this.height = 74});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Иллюстрация смартфона Google Pixel 11 Pro',
      image: true,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: context.nexusColors.elevatedSurface,
          borderRadius: const BorderRadius.all(Radius.circular(10)),
          border: Border.all(color: context.nexusColors.hairline),
        ),
        child: CustomPaint(painter: _PixelArtworkPainter(context.nexusColors)),
      ),
    );
  }
}

class _PixelArtworkPainter extends CustomPainter {
  const _PixelArtworkPainter(this.colors);

  final NexusColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 60.0;
    final sy = size.height / 74.0;
    canvas.save();
    canvas.scale(sx, sy);

    // Subtle soft pedestal shadow.
    canvas.drawOval(
      const Rect.fromLTWH(16, 63, 28, 4.5),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.5)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );

    // Matte titanium vertical gradient smartphone chassis (#292E2E -> #181B1B).
    final bodyRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(14, 9, 32, 56),
      const Radius.circular(6.5),
    );
    final bodyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFF292E2E), Color(0xFF181B1B)],
      ).createShader(const Rect.fromLTWH(14, 9, 32, 56));
    canvas.drawRRect(bodyRect, bodyPaint);

    // Subtle top-left chamfered edge highlight.
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Colors.white.withValues(alpha: 0.30),
            Colors.white.withValues(alpha: 0.12),
          ],
        ).createShader(const Rect.fromLTWH(14, 9, 32, 56)),
    );

    // Side titanium hardware buttons (right rail).
    final buttonPaint = Paint()..color = Colors.white.withValues(alpha: 0.28);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(46.2, 23, 1.3, 5.5),
        const Radius.circular(0.65),
      ),
      buttonPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(46.2, 31, 1.3, 9),
        const Radius.circular(0.65),
      ),
      buttonPaint,
    );

    // Signature horizontal Pixel camera visor bar.
    final visorRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(16.5, 16, 27, 9.5),
      const Radius.circular(4.75),
    );
    canvas.drawRRect(visorRect, Paint()..color = const Color(0xFF0A0B0B));
    canvas.drawRRect(
      visorRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = Colors.white.withValues(alpha: 0.28),
    );

    // Three optical camera lenses with subtle emerald-tinted glass glint.
    final lensRim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = Colors.white.withValues(alpha: 0.30);
    final lensCore = Paint()..color = const Color(0xFF161E1C);
    final lensGlint = Paint()
      ..color = colors.brightAccent.withValues(alpha: 0.55);

    const lensCenters = <Offset>[
      Offset(22.2, 20.75),
      Offset(28.5, 20.75),
      Offset(34.8, 20.75),
    ];
    for (final center in lensCenters) {
      canvas.drawCircle(center, 2.25, lensCore);
      canvas.drawCircle(center, 2.25, lensRim);
      canvas.drawCircle(center.translate(-0.6, -0.6), 0.65, lensGlint);
    }

    // Micro LED flash dot.
    canvas.drawCircle(
      const Offset(39.8, 20.75),
      0.95,
      Paint()..color = const Color(0xFFE5E7EB).withValues(alpha: 0.75),
    );

    // Minimal geometric back-panel accent mark.
    canvas.drawCircle(
      const Offset(30, 39),
      2.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.95
        ..color = Colors.white.withValues(alpha: 0.14),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PixelArtworkPainter oldDelegate) =>
      oldDelegate.colors != colors;
}
