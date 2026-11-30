import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';

/// Sculptural 2.5D anodized-titanium geometric piggy-bank visualizer placed
/// directly on the OLED canvas without a surrounding card box.
///
/// Liquid fill height and synchronized right-side level readout are strictly
/// driven by [clampedProgressBps] (0..10_000) returned by the Rust engine.
class PiggyBankVisualizer extends StatefulWidget {
  const PiggyBankVisualizer({
    super.key,
    required this.clampedProgressBps,
    this.height = 204,
  });

  final int clampedProgressBps;
  final double height;

  @override
  State<PiggyBankVisualizer> createState() => _PiggyBankVisualizerState();
}

class _PiggyBankVisualizerState extends State<PiggyBankVisualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curvedProgress;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: NexusMotion.piggyFill,
    );
    _curvedProgress = CurvedAnimation(
      parent: _controller,
      curve: NexusMotion.curve,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    final duration = NexusMotion.resolve(context, NexusMotion.piggyFill);
    if (duration == Duration.zero) {
      _controller.value = 1;
    } else {
      _controller.duration = duration;
      _controller.forward();
    }
  }

  @override
  void didUpdateWidget(covariant PiggyBankVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clampedProgressBps != widget.clampedProgressBps) {
      final duration = NexusMotion.resolve(context, NexusMotion.piggyFill);
      if (duration == Duration.zero) {
        _controller.value = 1;
      } else {
        _controller
          ..duration = duration
          ..forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final targetRatio = (widget.clampedProgressBps.clamp(0, 10000)) / 10000.0;
    final formattedPercent = MoneyFormatter.formatProgressBps(
      widget.clampedProgressBps,
    );

    return Semantics(
      label: 'Визуализация копилки: заполнено $formattedPercent',
      child: RepaintBoundary(
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final height = constraints.maxHeight;
              final layout = _PiggyLayout.compute(Size(width, height));

              return AnimatedBuilder(
                animation: _curvedProgress,
                builder: (context, _) {
                  final animatedRatio = targetRatio * _curvedProgress.value;
                  final wavePhase = _controller.value * math.pi * 2.2;
                  final waveDamping = 1.0 - (_curvedProgress.value * 0.72);
                  final fillYCanvas = layout.fillYInCanvas(animatedRatio);
                  final labelTop = (fillYCanvas - 8).clamp(8.0, height - 22.0);
                  final tickEndX = layout.tickEndXInCanvas;

                  return Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _SculptedPiggyPainter(
                            layout: layout,
                            fillRatio: animatedRatio,
                            wavePhase: wavePhase,
                            waveAmplitude: 2.4 * waveDamping,
                          ),
                        ),
                      ),
                      // Signature live level readout aligned with the meniscus.
                      Positioned(
                        left: tickEndX + 7,
                        top: labelTop,
                        child: Text(
                          formattedPercent,
                          style: NexusTypography.monoAccent.copyWith(
                            color: NexusColors.brightAccent,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PiggyLayout {
  const _PiggyLayout({
    required this.scale,
    required this.dx,
    required this.dy,
  });

  static const double designW = 328;
  static const double designH = 186;

  // Torso spans y = 30..146 with short sleek feet at y = 146..156 so that
  // 25% fill rises unmistakably into the lower quarter of the main torso.
  static const double fillTop = 32;
  static const double fillBottom = 156;

  static const double tickStartX = 248;
  static const double tickEndX = 272;

  final double scale;
  final double dx;
  final double dy;

  factory _PiggyLayout.compute(Size size) {
    final scale = math.min(size.width / designW, size.height / designH);
    final dx = (size.width - designW * scale) / 2;
    final dy = (size.height - designH * scale) / 2;
    return _PiggyLayout(scale: scale, dx: dx, dy: dy);
  }

  double fillYInDesign(double ratio) {
    return fillBottom - (fillBottom - fillTop) * ratio.clamp(0.0, 1.0);
  }

  double fillYInCanvas(double ratio) => dy + fillYInDesign(ratio) * scale;

  double get tickEndXInCanvas => dx + tickEndX * scale;
}

class _SculptedPiggyPainter extends CustomPainter {
  const _SculptedPiggyPainter({
    required this.layout,
    required this.fillRatio,
    required this.wavePhase,
    required this.waveAmplitude,
  });

  final _PiggyLayout layout;
  final double fillRatio;
  final double wavePhase;
  final double waveAmplitude;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(layout.dx, layout.dy);
    canvas.scale(layout.scale, layout.scale);

    // 1. Grounded floor shadow ellipse + subtle emerald bounce light.
    final floorShadow = Paint()
      ..color = Colors.black.withValues(alpha: 0.78)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
    canvas.drawOval(const Rect.fromLTWH(56, 152, 178, 18), floorShadow);

    if (fillRatio > 0.01) {
      final bounceGlow = Paint()
        ..color = NexusColors.primary.withValues(alpha: 0.14 * fillRatio)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16);
      canvas.drawOval(const Rect.fromLTWH(78, 150, 136, 14), bounceGlow);
    }

    final bodyPath = _buildPiggyBodyPath();

    // 2. Matte anodized-titanium body base under soft top-left studio light.
    final mainShellPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color(0xFF262B2B),
          Color(0xFF191D1D),
          Color(0xFF111414),
        ],
        stops: <double>[0.0, 0.52, 1.0],
      ).createShader(const Rect.fromLTWH(44, 12, 206, 146));
    canvas.drawPath(bodyPath, mainShellPaint);

    // 3. Sculptural facets, N-planes, and liquid fill clipped to body.
    canvas.save();
    canvas.clipPath(bodyPath);

    // Illuminated top dorsal bevel plane (#2C3232).
    final topBevel = Path()
      ..moveTo(46, 56)
      ..lineTo(70, 32)
      ..lineTo(176, 32)
      ..lineTo(195, 12)
      ..lineTo(208, 36)
      ..lineTo(226, 54)
      ..lineTo(194, 62)
      ..lineTo(76, 58)
      ..close();
    canvas.drawPath(
      topBevel,
      Paint()..color = const Color(0xFF2C3232).withValues(alpha: 0.92),
    );

    // Lower underside shadow facet (#111414).
    final bottomShadowFacet = Path()
      ..moveTo(46, 118)
      ..lineTo(232, 116)
      ..lineTo(232, 162)
      ..lineTo(46, 162)
      ..close();
    canvas.drawPath(
      bottomShadowFacet,
      Paint()..color = const Color(0xFF111414).withValues(alpha: 0.8),
    );

    // Clearly legible architectural N diagonal & pillar facet planes.
    final nLeftPillar = Path()
      ..moveTo(76, 34)
      ..lineTo(98, 34)
      ..lineTo(98, 152)
      ..lineTo(76, 152)
      ..close();
    canvas.drawPath(
      nLeftPillar,
      Paint()..color = Colors.white.withValues(alpha: 0.025),
    );

    final nBeamFacet = Path()
      ..moveTo(96, 34)
      ..lineTo(122, 34)
      ..lineTo(190, 150)
      ..lineTo(164, 150)
      ..close();
    canvas.drawPath(
      nBeamFacet,
      Paint()..color = Colors.white.withValues(alpha: 0.055),
    );

    // 4. Emerald liquid fill rising proportionally inside the silhouette.
    final clampedRatio = fillRatio.clamp(0.0, 1.0);
    final fillY = layout.fillYInDesign(clampedRatio);

    if (clampedRatio > 0.001) {
      // Subtle emerald reflected bounce light along inner bevel just above meniscus.
      final bounceBand = Rect.fromLTRB(44, fillY - 18, 248, fillY + 2);
      canvas.drawRect(
        bounceBand,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: <Color>[
              NexusColors.primary.withValues(alpha: 0.16),
              Colors.transparent,
            ],
          ).createShader(bounceBand),
      );

      final liquidPath = Path()..moveTo(40, _PiggyLayout.fillBottom + 8);
      const startX = 40.0;
      const endX = 250.0;
      const steps = 38;
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = startX + (endX - startX) * t;
        final wave = math.sin(t * math.pi * 2.1 + wavePhase) * waveAmplitude;
        liquidPath.lineTo(x, fillY + wave);
      }
      liquidPath
        ..lineTo(endX, _PiggyLayout.fillBottom + 8)
        ..close();

      final liquidPaint = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            NexusColors.primary,
            Color(0xFF16A34A),
            Color(0xFF0C592C),
          ],
          stops: <double>[0.0, 0.45, 1.0],
        ).createShader(
          Rect.fromLTRB(40, fillY - 4, 250, _PiggyLayout.fillBottom),
        );
      canvas.drawPath(liquidPath, liquidPaint);

      // Subtle diagonal glass refraction highlight over liquid volume.
      final refractionPath = Path()
        ..moveTo(96, fillY)
        ..lineTo(122, fillY)
        ..lineTo(190, _PiggyLayout.fillBottom)
        ..lineTo(164, _PiggyLayout.fillBottom)
        ..close();
      canvas.drawPath(
        refractionPath,
        Paint()..color = NexusColors.brightAccent.withValues(alpha: 0.14),
      );

      // Controlled neon-emerald meniscus specular rim.
      final meniscusPath = Path();
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = startX + (endX - startX) * t;
        final wave = math.sin(t * math.pi * 2.1 + wavePhase) * waveAmplitude;
        if (i == 0) {
          meniscusPath.moveTo(x, fillY + wave);
        } else {
          meniscusPath.lineTo(x, fillY + wave);
        }
      }
      canvas.drawPath(
        meniscusPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.1
          ..color = NexusColors.brightAccent.withValues(alpha: 0.95),
      );
    }

    // Fine internal architectural N-facet ridge lines.
    final ridgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = Colors.white.withValues(alpha: 0.11);
    canvas.drawLine(const Offset(96, 34), const Offset(96, 150), ridgePaint);
    canvas.drawLine(const Offset(96, 35), const Offset(182, 146), ridgePaint);
    canvas.drawLine(const Offset(182, 34), const Offset(182, 150), ridgePaint);

    // Snout bevel separator.
    canvas.drawLine(
      const Offset(222, 72),
      const Offset(222, 108),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.12)
        ..strokeWidth = 1.0,
    );

    canvas.restore();

    // 5. Crisp 1.2px metallic hairline contour around silhouette.
    canvas.drawPath(
      bodyPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: 0.16),
    );

    // 6. Specular top studio highlight along the dorsal back and angled ear.
    final topSpecular = Path()
      ..moveTo(52, 58)
      ..lineTo(74, 32)
      ..lineTo(174, 32)
      ..lineTo(194, 12)
      ..lineTo(207, 36);
    canvas.drawPath(
      topSpecular,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: 0.24),
    );

    // 7. Recessed dark coin slot on top with metallic lip.
    final slotLip = RRect.fromRectAndRadius(
      const Rect.fromLTWH(112, 22, 50, 7),
      const Radius.circular(3.5),
    );
    canvas.drawRRect(slotLip, Paint()..color = const Color(0xFF0A0B0B));
    canvas.drawRRect(
      slotLip,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.05
        ..color = Colors.white.withValues(alpha: 0.25),
    );

    // 8. Angular geometric tail on the left.
    final tailPath = Path()
      ..moveTo(50, 78)
      ..lineTo(34, 68)
      ..lineTo(37, 83)
      ..lineTo(50, 89);
    canvas.drawPath(
      tailPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: 0.30),
    );

    // 9. Two clean vertical nostril slots on the sculpted snout.
    final nostrilPaint = Paint()
      ..color = NexusColors.background
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(231, 83), const Offset(231, 96), nostrilPaint);
    canvas.drawLine(const Offset(236, 84), const Offset(236, 95), nostrilPaint);

    // 10. Crisp minimal architectural eye.
    canvas.drawCircle(
      const Offset(201, 69),
      2.7,
      Paint()..color = NexusColors.textPrimary.withValues(alpha: 0.90),
    );

    // 11. Signature right-side live level indicator at exact meniscus Y.
    canvas.drawLine(
      Offset(_PiggyLayout.tickStartX, fillY),
      Offset(_PiggyLayout.tickEndX, fillY),
      Paint()
        ..color = NexusColors.brightAccent.withValues(alpha: 0.65)
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      Offset(_PiggyLayout.tickStartX, fillY),
      2.2,
      Paint()..color = NexusColors.brightAccent,
    );

    canvas.restore();
  }

  Path _buildPiggyBodyPath() {
    // Fuller, lower-slung faceted torso (y = 32..144) with short sleek feet
    // (y = 144..156) so 25% fill visibly occupies the lower quarter of the torso.
    return Path()
      ..moveTo(74, 32) // Top-left shoulder
      ..lineTo(174, 32) // Dorsal back before ear
      ..lineTo(194, 12) // Angled geometric ear tip
      ..lineTo(207, 36) // Ear front base
      ..lineTo(223, 52) // Forehead bevel
      ..lineTo(224, 72) // Upper snout junction
      ..lineTo(243, 76) // Snout top edge
      ..lineTo(243, 102) // Snout bottom edge
      ..lineTo(224, 106) // Lower snout junction
      ..lineTo(216, 128) // Jaw bevel
      ..lineTo(198, 141) // Front chest to short foot
      ..lineTo(198, 156) // Front foot outer
      ..lineTo(173, 156) // Front foot sole
      ..lineTo(169, 144) // Front foot inner
      ..lineTo(111, 144) // Lower torso belly
      ..lineTo(107, 156) // Back foot inner
      ..lineTo(82, 156) // Back foot sole
      ..lineTo(82, 141) // Back foot outer
      ..lineTo(62, 126) // Rear lower bevel
      ..lineTo(50, 98) // Rear flank
      ..lineTo(50, 58) // Upper rear flank
      ..close();
  }

  @override
  bool shouldRepaint(covariant _SculptedPiggyPainter oldDelegate) {
    return oldDelegate.fillRatio != fillRatio ||
        oldDelegate.wavePhase != wavePhase ||
        oldDelegate.waveAmplitude != waveAmplitude ||
        oldDelegate.layout.scale != layout.scale;
  }
}
