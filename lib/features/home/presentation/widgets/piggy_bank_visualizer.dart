import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';

/// Architectural geometric piggy-bank visualizer with animated emerald liquid fill.
///
/// Fill height is strictly driven by [clampedProgressBps] (0..10_000) returned
/// by the Rust calculation engine.
class PiggyBankVisualizer extends StatefulWidget {
  const PiggyBankVisualizer({
    super.key,
    required this.clampedProgressBps,
    this.height = 172,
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
      curve: NexusMotion.emphasized,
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
      child: Container(
        height: widget.height,
        width: double.infinity,
        decoration: BoxDecoration(
          color: NexusColors.background,
          borderRadius: NexusRadii.borderMd,
          border: Border.all(color: NexusColors.border),
        ),
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  NexusSpacing.lg,
                  NexusSpacing.md,
                  NexusSpacing.lg,
                  NexusSpacing.sm,
                ),
                child: AnimatedBuilder(
                  animation: _curvedProgress,
                  builder: (context, _) {
                    final animatedRatio = targetRatio * _curvedProgress.value;
                    final wavePhase = _controller.value * math.pi * 2.5;
                    final waveDamping = 1.0 - (_curvedProgress.value * 0.65);
                    return CustomPaint(
                      painter: _PiggyBankPainter(
                        fillRatio: animatedRatio,
                        wavePhase: wavePhase,
                        waveAmplitude: 3.2 * waveDamping,
                      ),
                    );
                  },
                ),
              ),
            ),
            Positioned(
              top: NexusSpacing.sm,
              right: NexusSpacing.sm,
              child: ExcludeSemantics(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: NexusColors.surfaceHighlight,
                    borderRadius: NexusRadii.borderPill,
                    border: Border.all(
                      color: NexusColors.primary.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: NexusColors.brightAccent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        formattedPercent,
                        style: NexusTypography.labelBold.copyWith(
                          color: NexusColors.brightAccent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PiggyBankPainter extends CustomPainter {
  const _PiggyBankPainter({
    required this.fillRatio,
    required this.wavePhase,
    required this.waveAmplitude,
  });

  final double fillRatio;
  final double wavePhase;
  final double waveAmplitude;

  @override
  void paint(Canvas canvas, Size size) {
    // Design coordinate space: 260 x 150, scaled proportionally and centered.
    const designW = 260.0;
    const designH = 150.0;
    final scale = math.min(size.width / designW, size.height / designH);
    final dx = (size.width - designW * scale) / 2;
    final dy = (size.height - designH * scale) / 2;

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    // 1. Grounded ambient shadow beneath the piggy bank.
    final shadowPaint = Paint()
      ..color = NexusColors.primary.withValues(alpha: 0.08)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    canvas.drawOval(
      const Rect.fromLTWH(56, 132, 146, 12),
      shadowPaint,
    );

    // 2. Subtle architectural baseline ticks.
    final tickPaint = Paint()
      ..color = NexusColors.border.withValues(alpha: 0.7)
      ..strokeWidth = 1;
    canvas.drawLine(const Offset(24, 138), const Offset(236, 138), tickPaint);

    // 3. Build faceted geometric piggy bank silhouette path.
    final bodyPath = _buildPiggyBodyPath();

    // Base dark architectural shell.
    final shellPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFF142219), Color(0xFF0A110C)],
      ).createShader(const Rect.fromLTWH(44, 20, 174, 114));
    canvas.drawPath(bodyPath, shellPaint);

    // 4. Liquid emerald fill clipped strictly inside the piggy silhouette.
    const bodyTop = 32.0;
    const bodyBottom = 132.0;
    final clampedRatio = fillRatio.clamp(0.0, 1.0);
    if (clampedRatio > 0.001) {
      final fillY = bodyBottom - (bodyBottom - bodyTop) * clampedRatio;

      canvas.save();
      canvas.clipPath(bodyPath);

      final liquidPath = Path()..moveTo(36, bodyBottom + 6);
      const startX = 36.0;
      const endX = 228.0;
      const steps = 32;
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = startX + (endX - startX) * t;
        final wave =
            math.sin(t * math.pi * 2.2 + wavePhase) * waveAmplitude;
        liquidPath.lineTo(x, fillY + wave);
      }
      liquidPath
        ..lineTo(endX, bodyBottom + 6)
        ..close();

      final liquidPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            NexusColors.brightAccent.withValues(alpha: 0.92),
            NexusColors.primary.withValues(alpha: 0.88),
            const Color(0xFF15803D),
          ],
          stops: const <double>[0.0, 0.42, 1.0],
        ).createShader(Rect.fromLTRB(36, fillY - 6, 228, bodyBottom));
      canvas.drawPath(liquidPath, liquidPaint);

      // Glowing meniscus surface line.
      final meniscusPath = Path();
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = startX + (endX - startX) * t;
        final wave =
            math.sin(t * math.pi * 2.2 + wavePhase) * waveAmplitude;
        if (i == 0) {
          meniscusPath.moveTo(x, fillY + wave);
        } else {
          meniscusPath.lineTo(x, fillY + wave);
        }
      }
      final meniscusGlow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = NexusColors.brightAccent;
      canvas.drawPath(meniscusPath, meniscusGlow);

      canvas.restore();
    }

    // 5. N-inspired geometric structural diagonals inside the silhouette.
    canvas.save();
    canvas.clipPath(bodyPath);
    final facetPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = NexusColors.textPrimary.withValues(alpha: 0.12);
    // Stylized N structural beams across the torso.
    canvas.drawLine(const Offset(88, 34), const Offset(88, 128), facetPaint);
    canvas.drawLine(const Offset(88, 36), const Offset(164, 124), facetPaint);
    canvas.drawLine(const Offset(164, 34), const Offset(164, 128), facetPaint);
    canvas.restore();

    // 6. Crisp architectural outline around the silhouette.
    final outlinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeJoin = StrokeJoin.round
      ..color = NexusColors.primary.withValues(alpha: 0.72);
    canvas.drawPath(bodyPath, outlinePaint);

    // 7. Minimalist tail notch on the left.
    final tailPath = Path()
      ..moveTo(54, 68)
      ..lineTo(40, 60)
      ..lineTo(42, 72)
      ..lineTo(54, 77);
    canvas.drawPath(
      tailPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = NexusColors.brightAccent.withValues(alpha: 0.85),
    );

    // 8. Top coin slot with subtle neon highlight.
    final slotRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(106, 25, 42, 5.5),
      const Radius.circular(3),
    );
    canvas.drawRRect(
      slotRect,
      Paint()..color = NexusColors.brightAccent,
    );

    // 9. Minimalist snout slit and crisp eye point.
    final snoutSlit = Paint()
      ..color = NexusColors.background
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(209, 72), const Offset(209, 84), snoutSlit);

    // Eye point.
    canvas.drawCircle(
      const Offset(180, 62),
      3.2,
      Paint()..color = NexusColors.brightAccent,
    );

    canvas.restore();
  }

  Path _buildPiggyBodyPath() {
    // Sleek faceted piggy bank silhouette with angled ear, beveled snout,
    // and two clean architectural legs.
    return Path()
      ..moveTo(72, 34) // Top-left shoulder
      ..lineTo(154, 34) // Top back before ear
      ..lineTo(171, 16) // Angled geometric ear tip
      ..lineTo(182, 36) // Ear front base
      ..lineTo(198, 48) // Forehead bevel
      ..lineTo(200, 64) // Upper snout junction
      ..lineTo(217, 68) // Snout top
      ..lineTo(217, 88) // Snout bottom
      ..lineTo(200, 92) // Lower snout junction
      ..lineTo(192, 108) // Jaw bevel
      ..lineTo(176, 114) // Front chest to leg
      ..lineTo(176, 132) // Front leg outer
      ..lineTo(156, 132) // Front leg sole
      ..lineTo(152, 116) // Front leg inner
      ..lineTo(104, 116) // Belly
      ..lineTo(100, 132) // Back leg inner
      ..lineTo(80, 132) // Back leg sole
      ..lineTo(80, 114) // Back leg outer
      ..lineTo(62, 104) // Rear lower bevel
      ..lineTo(54, 84) // Rear flank
      ..lineTo(54, 54) // Upper rear flank
      ..close();
  }

  @override
  bool shouldRepaint(covariant _PiggyBankPainter oldDelegate) {
    return oldDelegate.fillRatio != fillRatio ||
        oldDelegate.wavePhase != wavePhase ||
        oldDelegate.waveAmplitude != waveAmplitude;
  }
}
