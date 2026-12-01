import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';

/// Sculptural 2.5D anodized-titanium geometric piggy-bank visualizer placed
/// directly on the OLED canvas without a surrounding card box.
///
/// Liquid fill height animates smoothly in both directions (deposit &
/// withdrawal), supports a restrained geometric coin-entry effect on committed
/// deposits, a single completion contour pulse at 100%, and displays raw
/// percentage when overfunded (>100%) while clamping physical fill at 100%.
class PiggyBankVisualizer extends StatefulWidget {
  const PiggyBankVisualizer({
    super.key,
    required this.clampedProgressBps,
    this.rawProgressBps,
    this.isCompleted = false,
    this.isOverfunded = false,
    this.depositAnimationToken = 0,
    this.height = 204,
    this.initialFillBps,
    this.achievementSweep,
  });

  final int clampedProgressBps;
  final int? rawProgressBps;
  final bool isCompleted;
  final bool isOverfunded;
  final int depositAnimationToken;
  final double height;
  final int? initialFillBps;
  final double? achievementSweep;

  @override
  State<PiggyBankVisualizer> createState() => _PiggyBankVisualizerState();
}

class _PiggyBankVisualizerState extends State<PiggyBankVisualizer>
    with TickerProviderStateMixin {
  static const Duration _transitionDuration = Duration(milliseconds: 850);
  static const Duration _coinDuration = Duration(milliseconds: 380);
  static const Duration _completionPulseDuration = Duration(milliseconds: 750);

  late final AnimationController _fillController;
  late final Animation<double> _curvedFill;
  late final AnimationController _coinController;
  late final AnimationController _completionController;

  double _fromRatio = 0.0;
  double _toRatio = 0.0;
  bool _initialized = false;

  double get _targetRatio =>
      (widget.clampedProgressBps.clamp(0, 10000)) / 10000.0;

  double get _currentAnimatedRatio =>
      _fromRatio + (_toRatio - _fromRatio) * _curvedFill.value;

  @override
  void initState() {
    super.initState();
    _fromRatio = (widget.initialFillBps ?? 0).clamp(0, 10000) / 10000.0;
    _toRatio = _targetRatio;
    _fillController = AnimationController(
      vsync: this,
      duration: NexusMotion.piggyFill,
    );
    _curvedFill = CurvedAnimation(
      parent: _fillController,
      curve: NexusMotion.curve,
    );
    _coinController = AnimationController(vsync: this, duration: _coinDuration);
    _completionController = AnimationController(
      vsync: this,
      duration: _completionPulseDuration,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reducedMotion = NexusMotion.decorativeDisabled(context);
    if (reducedMotion) {
      _fromRatio = _toRatio;
      _fillController.value = 1.0;
      _coinController.stop();
      _completionController.stop();
    } else if (!_initialized) {
      _fillController.forward();
    }
    _initialized = true;
  }

  @override
  void didUpdateWidget(covariant PiggyBankVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reducedMotion = NexusMotion.decorativeDisabled(context);

    // 1. Bidirectional liquid fill transition.
    if (oldWidget.clampedProgressBps != widget.clampedProgressBps) {
      final nextTarget = _targetRatio;
      if (reducedMotion) {
        _fromRatio = nextTarget;
        _toRatio = nextTarget;
        _fillController.value = 1.0;
      } else {
        _fromRatio = _currentAnimatedRatio;
        _toRatio = nextTarget;
        _fillController
          ..duration = _transitionDuration
          ..forward(from: 0.0);
      }
    }

    // 2. Restrained geometric coin-entry animation on committed deposit.
    if (widget.depositAnimationToken != oldWidget.depositAnimationToken &&
        widget.depositAnimationToken > oldWidget.depositAnimationToken) {
      if (!reducedMotion) {
        _coinController
          ..duration = _coinDuration
          ..forward(from: 0.0);
      }
    }

    // 3. Single restrained completion contour & halo pulse (750ms, non-looping)
    // when entering completed state.
    if (widget.isCompleted && !oldWidget.isCompleted) {
      if (!reducedMotion) {
        _completionController
          ..duration = _completionPulseDuration
          ..forward(from: 0.0);
      }
    } else if (!widget.isCompleted && _completionController.isAnimating) {
      _completionController
        ..stop()
        ..value = 0.0;
    }
  }

  @override
  void dispose() {
    _fillController.dispose();
    _coinController.dispose();
    _completionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final displayBps = widget.isOverfunded && widget.rawProgressBps != null
        ? widget.rawProgressBps!
        : widget.clampedProgressBps;
    final formattedPercent = MoneyFormatter.formatProgressBps(displayBps);
    final reducedMotion = NexusMotion.decorativeDisabled(context);

    return Semantics(
      label: widget.isCompleted
          ? 'Визуализация копилки: цель достигнута, $formattedPercent'
          : 'Визуализация копилки: заполнено $formattedPercent',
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
                animation: Listenable.merge(<Listenable>[
                  _fillController,
                  _coinController,
                  _completionController,
                ]),
                builder: (context, _) {
                  final animatedRatio = reducedMotion
                      ? _targetRatio
                      : _currentAnimatedRatio;
                  final fillingAchievement =
                      widget.initialFillBps != null &&
                      !reducedMotion &&
                      _fillController.isAnimating;
                  final isVisuallyComplete =
                      widget.isCompleted && !fillingAchievement;
                  final readoutLabel = fillingAchievement
                      ? MoneyFormatter.formatProgressBps(
                          // Reserve the rounded 100% readout for the settled fill.
                          (animatedRatio * 10000).floor().clamp(0, 9994),
                        )
                      : isVisuallyComplete
                      ? '✓ $formattedPercent'
                      : formattedPercent;
                  final waveActive =
                      !reducedMotion &&
                      (_fillController.isAnimating ||
                          _coinController.isAnimating);
                  final wavePhase =
                      (_fillController.value + _coinController.value) *
                      math.pi *
                      2.2;
                  final fillDamping = 1.0 - (_curvedFill.value * 0.72);
                  final coinRipple = _coinController.isAnimating
                      ? math.sin(_coinController.value * math.pi) * 1.4
                      : 0.0;
                  final waveAmplitude = reducedMotion
                      ? 0.0
                      : (waveActive ? (2.2 * fillDamping + coinRipple) : 0.0);

                  final coinProgress =
                      (!reducedMotion && _coinController.isAnimating)
                      ? Curves.easeInCubic.transform(_coinController.value)
                      : null;

                  final completionPulse =
                      (!reducedMotion && _completionController.isAnimating)
                      ? math.sin(
                          Curves.easeOut.transform(
                                _completionController.value,
                              ) *
                              math.pi,
                        )
                      : 0.0;

                  final indicatorYCanvas = layout.indicatorYInCanvas(
                    animatedRatio,
                  );
                  final labelTop = (indicatorYCanvas - 8).clamp(
                    8.0,
                    height - 22.0,
                  );
                  final tickEndX = layout.tickEndXInCanvas;

                  return Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _SculptedPiggyPainter(
                            colors: context.nexusColors,
                            layout: layout,
                            fillRatio: animatedRatio,
                            wavePhase: wavePhase,
                            waveAmplitude: waveAmplitude,
                            coinProgress: coinProgress,
                            completionPulse: completionPulse,
                            achievementSweep: reducedMotion
                                ? null
                                : widget.achievementSweep,
                            isCompleted: isVisuallyComplete,
                          ),
                        ),
                      ),
                      // Signature live level readout aligned with the indicator tick.
                      Positioned(
                        left: tickEndX + 6,
                        right: 0,
                        top: labelTop,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            readoutLabel,
                            maxLines: 1,
                            style: context.nexusType.monoAccent.copyWith(
                              color: context.nexusColors.brightAccent,
                            ),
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
  const _PiggyLayout({required this.scale, required this.dx, required this.dy});

  static const double designW = 328;
  static const double designH = 186;

  // Full unified silhouette spans from ear apex (y = 12) down to feet (y = 156).
  // Liquid rises proportionally across the entire silhouette:
  //   0% -> y = 156, 25% -> y = 120, 50% -> y = 84, 75% -> y = 48, 100% -> y = 12.
  static const double fillTop = 12.0;
  static const double fillBottom = 156.0;

  // Balanced visual range for the right-side level tick & percentage readout so
  // at 100% the label sits cleanly beside the ear/upper torso without colliding
  // with the top edge, and at 0% sits cleanly above the bottom edge.
  static const double indicatorMinY = 28.0;
  static const double indicatorMaxY = 148.0;

  static const double tickStartX = 248.0;
  static const double tickEndX = 266.0;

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

  double indicatorYInDesign(double ratio) {
    return fillYInDesign(ratio).clamp(indicatorMinY, indicatorMaxY);
  }

  double indicatorYInCanvas(double ratio) =>
      dy + indicatorYInDesign(ratio) * scale;

  double get tickEndXInCanvas => dx + tickEndX * scale;
}

class _SculptedPiggyPainter extends CustomPainter {
  const _SculptedPiggyPainter({
    required this.colors,
    required this.layout,
    required this.fillRatio,
    required this.wavePhase,
    required this.waveAmplitude,
    required this.coinProgress,
    required this.completionPulse,
    required this.achievementSweep,
    required this.isCompleted,
  });

  final NexusColors colors;
  final _PiggyLayout layout;
  final double fillRatio;
  final double wavePhase;
  final double waveAmplitude;
  final double? coinProgress;
  final double completionPulse;
  final double? achievementSweep;
  final bool isCompleted;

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

    final clampedRatio = fillRatio.clamp(0.0, 1.0);
    if (clampedRatio > 0.01) {
      final baseBounceAlpha = isCompleted
          ? (0.24 * clampedRatio + 0.14 * completionPulse)
          : (0.14 * clampedRatio);
      final bounceGlow = Paint()
        ..color = colors.primary.withValues(
          alpha: baseBounceAlpha.clamp(0.0, 0.42),
        )
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, isCompleted ? 18 : 16);
      canvas.drawOval(
        isCompleted
            ? const Rect.fromLTWH(68, 149, 156, 16)
            : const Rect.fromLTWH(78, 150, 136, 14),
        bounceGlow,
      );
    }

    final silhouettePath = _buildUnifiedPiggySilhouettePath();

    // 2. Matte anodized-titanium unified body + tail shell under soft top-left
    // studio light.
    final mainShellPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color.lerp(const Color(0xFF262B2B), colors.surfaceHighlight, 0.45)!,
          Color.lerp(const Color(0xFF191D1D), colors.elevatedSurface, 0.45)!,
          Color.lerp(const Color(0xFF111414), colors.surface, 0.45)!,
        ],
        stops: <double>[0.0, 0.52, 1.0],
      ).createShader(const Rect.fromLTWH(22, 12, 224, 146));
    canvas.drawPath(silhouettePath, mainShellPaint);

    // 3. Sculptural facets, N-planes, and liquid fill clipped inside the
    // single unified silhouette (zero hollow pieces, zero leaked pixels).
    canvas.save();
    canvas.clipPath(silhouettePath);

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

    // Matching top-left studio bevel across the upper geometric tail plane.
    final tailTopBevel = Path()
      ..moveTo(22, 70)
      ..lineTo(30, 56)
      ..lineTo(42, 59)
      ..lineTo(37, 70)
      ..lineTo(50, 72)
      ..lineTo(50, 76)
      ..lineTo(32, 75)
      ..close();
    canvas.drawPath(
      tailTopBevel,
      Paint()..color = const Color(0xFF2C3232).withValues(alpha: 0.85),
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

    // 4. Emerald liquid fill rising proportionally across the full silhouette
    // from feet (y = 156) up to ear apex (y = 12), spanning tail to snout.
    final fillY = layout.fillYInDesign(clampedRatio);
    final isFull = clampedRatio >= 0.999;
    final topDamp = clampedRatio > 0.94
        ? ((1.0 - clampedRatio) / 0.06).clamp(0.0, 1.0)
        : 1.0;
    final effectiveWaveAmplitude = isFull ? 0.0 : waveAmplitude * topDamp;
    final fullOvershoot = clampedRatio > 0.985
        ? (((clampedRatio - 0.985) / 0.015).clamp(0.0, 1.0)) * 3.0
        : 0.0;
    final liquidTopY = isFull
        ? _PiggyLayout.fillTop - 3.0
        : fillY - fullOvershoot;

    if (clampedRatio > 0.001) {
      const startX = 16.0;
      const endX = 252.0;
      const steps = 42;

      // Subtle emerald reflected bounce light along inner bevel just above meniscus.
      if (!isFull && topDamp > 0.01) {
        final bounceBand = Rect.fromLTRB(
          startX,
          liquidTopY - 18,
          endX,
          liquidTopY + 2,
        );
        canvas.drawRect(
          bounceBand,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: <Color>[
                colors.primary.withValues(alpha: 0.16 * topDamp),
                Colors.transparent,
              ],
            ).createShader(bounceBand),
        );
      }

      final liquidPath = Path()..moveTo(startX, _PiggyLayout.fillBottom + 8);
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = startX + (endX - startX) * t;
        final wave =
            math.sin(t * math.pi * 2.1 + wavePhase) * effectiveWaveAmplitude;
        liquidPath.lineTo(x, liquidTopY + wave);
      }
      liquidPath
        ..lineTo(endX, _PiggyLayout.fillBottom + 8)
        ..close();

      final liquidPaint = Paint()
        ..shader =
            LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                colors.primary,
                colors.liquidMid,
                colors.liquidDeep,
              ],
              stops: <double>[0.0, 0.45, 1.0],
            ).createShader(
              Rect.fromLTRB(
                startX,
                liquidTopY - 4,
                endX,
                _PiggyLayout.fillBottom,
              ),
            );
      canvas.drawPath(liquidPath, liquidPaint);

      // Subtle diagonal glass refraction highlight aligned with the N-beam.
      final refractionTopY = math.max(liquidTopY, 32.0);
      final beamT = ((refractionTopY - 32.0) / (_PiggyLayout.fillBottom - 32.0))
          .clamp(0.0, 1.0);
      final beamLeftX = 96.0 + (164.0 - 96.0) * beamT;
      final beamRightX = 122.0 + (190.0 - 122.0) * beamT;
      final refractionPath = Path()
        ..moveTo(beamLeftX, refractionTopY)
        ..lineTo(beamRightX, refractionTopY)
        ..lineTo(190, _PiggyLayout.fillBottom)
        ..lineTo(164, _PiggyLayout.fillBottom)
        ..close();
      canvas.drawPath(
        refractionPath,
        Paint()..color = colors.brightAccent.withValues(alpha: 0.14),
      );

      // Controlled neon-emerald meniscus specular rim (damped cleanly to 0 at 100%).
      if (!isFull && topDamp > 0.01) {
        final meniscusPath = Path();
        for (var i = 0; i <= steps; i++) {
          final t = i / steps;
          final x = startX + (endX - startX) * t;
          final wave =
              math.sin(t * math.pi * 2.1 + wavePhase) * effectiveWaveAmplitude;
          if (i == 0) {
            meniscusPath.moveTo(x, liquidTopY + wave);
          } else {
            meniscusPath.lineTo(x, liquidTopY + wave);
          }
        }
        canvas.drawPath(
          meniscusPath,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.1
            ..color = colors.brightAccent.withValues(alpha: 0.95 * topDamp),
        );
      }

      // Preserve 2.5D dorsal bevel sheen & grounded underside depth over liquid
      // so the silhouette keeps sculptural studio lighting even at 100%.
      if (clampedRatio > 0.5) {
        final sheenStrength = ((clampedRatio - 0.5) / 0.5).clamp(0.0, 1.0);
        canvas.drawPath(
          topBevel,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.075 * sheenStrength),
        );
        canvas.drawPath(
          tailTopBevel,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.065 * sheenStrength),
        );
      }
      canvas.drawPath(
        bottomShadowFacet,
        Paint()..color = Colors.black.withValues(alpha: 0.16 * clampedRatio),
      );
    }

    final sweep = achievementSweep;
    if (sweep != null && sweep > 0 && sweep < 1) {
      // The light stays inside the original shell, including ears and tail.
      final x = -34 + sweep * 319;
      final band = Rect.fromLTRB(x - 32, 0, x + 32, 160);
      canvas.save();
      canvas.clipPath(silhouettePath);
      canvas.drawRect(
        band,
        Paint()
          ..shader = LinearGradient(
            colors: [
              Colors.transparent,
              colors.brightAccent.withValues(alpha: 0.33),
              Colors.transparent,
            ],
          ).createShader(band),
      );
      canvas.restore();
    }

    // Fine internal architectural N-facet ridge lines.
    final ridgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = Colors.white.withValues(alpha: 0.13);
    canvas.drawLine(const Offset(96, 34), const Offset(96, 150), ridgePaint);
    canvas.drawLine(const Offset(96, 35), const Offset(182, 146), ridgePaint);
    canvas.drawLine(const Offset(182, 34), const Offset(182, 150), ridgePaint);

    // Snout and tail-root subtle sculptural bevel separators.
    final bevelSeparatorPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.12)
      ..strokeWidth = 1.0;
    canvas.drawLine(
      const Offset(222, 72),
      const Offset(222, 108),
      bevelSeparatorPaint,
    );
    canvas.drawLine(
      const Offset(50, 71),
      const Offset(50, 81),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.10)
        ..strokeWidth = 1.0,
    );

    canvas.restore();

    // 5. Crisp 1.2px metallic hairline outer contour (+ tasteful single-shot
    // completion contour & halo pulse).
    canvas.drawPath(
      silhouettePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.round
        ..color = isCompleted
            ? colors.primary.withValues(alpha: 0.52)
            : Colors.white.withValues(alpha: 0.16),
    );

    if (completionPulse > 0.01) {
      // Soft outer halo pulse.
      canvas.drawPath(
        silhouettePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.5
          ..strokeJoin = StrokeJoin.round
          ..color = colors.brightAccent.withValues(
            alpha: 0.36 * completionPulse,
          )
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
      // Crisp luminous inner contour flash.
      canvas.drawPath(
        silhouettePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeJoin = StrokeJoin.round
          ..color = colors.brightAccent.withValues(
            alpha: 0.68 * completionPulse,
          ),
      );
    }

    // 6. Specular top studio highlight along dorsal back, angled ear, and upper
    // tail ridge. In completed state (including after restart), shifts to a
    // refined subtle #76F7A0 specular rim.
    final topSpecular = Path()
      ..moveTo(50, 58)
      ..lineTo(74, 32)
      ..lineTo(174, 32)
      ..lineTo(194, 12)
      ..lineTo(207, 36);
    final tailUpperSpecular = Path()
      ..moveTo(24, 70)
      ..lineTo(30, 58)
      ..lineTo(40, 60);

    if (isCompleted) {
      canvas.drawPath(
        topSpecular,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = colors.brightAccent.withValues(alpha: 0.22)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
    }
    canvas.drawPath(
      topSpecular,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = isCompleted ? 1.55 : 1.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = isCompleted
            ? colors.brightAccent.withValues(alpha: 0.72)
            : Colors.white.withValues(alpha: 0.24),
    );
    canvas.drawPath(
      tailUpperSpecular,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = isCompleted
            ? colors.brightAccent.withValues(alpha: 0.56)
            : Colors.white.withValues(alpha: 0.22),
    );

    // 7. Recessed dark coin slot on top with metallic lip.
    final slotLip = RRect.fromRectAndRadius(
      const Rect.fromLTWH(112, 22, 50, 7),
      const Radius.circular(3.5),
    );
    canvas.drawRRect(slotLip, Paint()..color = colors.background);
    canvas.drawRRect(
      slotLip,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.05
        ..color = isCompleted
            ? colors.brightAccent.withValues(alpha: 0.36)
            : Colors.white.withValues(alpha: 0.25),
    );

    // 7b. Restrained geometric titanium-and-emerald coin dropping into top slot.
    if (coinProgress != null) {
      final t = coinProgress!;
      final coinCenterY = -4.0 + (26.0 * t);
      final coinOpacity = t < 0.72 ? 1.0 : ((1.0 - t) / 0.28).clamp(0.0, 1.0);
      if (coinOpacity > 0.01) {
        canvas.save();
        // Clip cleanly at the slot lip so the coin visibly enters the slot.
        canvas.clipRect(const Rect.fromLTRB(100, -16, 176, 26));
        const cx = 137.0;
        const r = 8.5;
        canvas.drawCircle(
          Offset(cx, coinCenterY),
          r,
          Paint()
            ..color = const Color(0xFF232727).withValues(alpha: coinOpacity),
        );
        canvas.drawCircle(
          Offset(cx, coinCenterY),
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..color = colors.primary.withValues(alpha: coinOpacity),
        );
        canvas.drawCircle(
          Offset(cx, coinCenterY),
          3.2,
          Paint()
            ..color = colors.brightAccent.withValues(alpha: 0.85 * coinOpacity),
        );
        canvas.restore();
      }
    }

    // 8. Two clean vertical nostril slots on the sculpted snout (painted after
    // clipped fill so they remain razor-sharp at 100%).
    final nostrilPaint = Paint()
      ..color = colors.background
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(231, 83), const Offset(231, 96), nostrilPaint);
    canvas.drawLine(const Offset(236, 84), const Offset(236, 95), nostrilPaint);

    // 9. Crisp minimal architectural eye with recessed dark ring so it remains
    // legible over both matte titanium and 100% emerald fill.
    canvas.drawCircle(
      const Offset(201, 69),
      3.6,
      Paint()..color = colors.background.withValues(alpha: 0.58),
    );
    canvas.drawCircle(
      const Offset(201, 69),
      2.5,
      Paint()..color = colors.textPrimary.withValues(alpha: 0.94),
    );

    // 10. Signature right-side live level indicator aligned with the readout.
    final indicatorY = layout.indicatorYInDesign(clampedRatio);
    canvas.drawLine(
      Offset(_PiggyLayout.tickStartX, indicatorY),
      Offset(_PiggyLayout.tickEndX, indicatorY),
      Paint()
        ..color = colors.brightAccent.withValues(
          alpha: isCompleted ? 0.82 : 0.65,
        )
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      Offset(_PiggyLayout.tickStartX, indicatorY),
      isCompleted ? 2.8 : 2.2,
      Paint()..color = colors.brightAccent,
    );

    canvas.restore();
  }

  /// Single unified closed polygon silhouette combining the full body (torso,
  /// belly, head, snout, legs, ear apex at `y = 12`) AND the sleek angular
  /// geometric tail (`x = 24..50, y = 58..82`) with zero seam artifacts.
  Path _buildUnifiedPiggySilhouettePath() {
    return Path()
      // Dorsal back and sharp angular ear (apex at y = 12).
      ..moveTo(74, 32)
      ..lineTo(174, 32)
      ..lineTo(194, 12)
      ..lineTo(207, 36)
      // Forehead and sculpted angular snout.
      ..lineTo(223, 52)
      ..lineTo(224, 72)
      ..lineTo(243, 76)
      ..lineTo(243, 102)
      ..lineTo(224, 106)
      // Jaw, front leg, belly, and rear leg (lowest point at y = 156).
      ..lineTo(216, 128)
      ..lineTo(198, 141)
      ..lineTo(198, 156)
      ..lineTo(173, 156)
      ..lineTo(169, 144)
      ..lineTo(111, 144)
      ..lineTo(107, 156)
      ..lineTo(82, 156)
      ..lineTo(82, 141)
      // Rear hip ascending seamlessly into the closed geometric tail.
      ..lineTo(62, 126)
      ..lineTo(50, 98)
      ..lineTo(50, 82)
      ..lineTo(34, 81)
      ..lineTo(24, 70)
      ..lineTo(30, 58)
      ..lineTo(40, 60)
      ..lineTo(35, 69)
      ..lineTo(50, 70)
      // Upper rear shoulder closing back to dorsal back.
      ..lineTo(50, 58)
      ..close();
  }

  @override
  bool shouldRepaint(covariant _SculptedPiggyPainter oldDelegate) {
    return oldDelegate.colors != colors ||
        oldDelegate.fillRatio != fillRatio ||
        oldDelegate.wavePhase != wavePhase ||
        oldDelegate.waveAmplitude != waveAmplitude ||
        oldDelegate.coinProgress != coinProgress ||
        oldDelegate.completionPulse != completionPulse ||
        oldDelegate.achievementSweep != achievementSweep ||
        oldDelegate.isCompleted != isCompleted ||
        oldDelegate.layout.scale != layout.scale ||
        oldDelegate.layout.dx != layout.dx ||
        oldDelegate.layout.dy != layout.dy;
  }
}
