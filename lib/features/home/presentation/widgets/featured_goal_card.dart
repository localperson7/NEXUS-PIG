import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/home/domain/savings_models.dart';
import 'package:nexus_pig/features/home/presentation/widgets/pixel_product_artwork.dart';

/// Refined graphite Featured Goal section with original Pixel 11 Pro product
/// artwork, synchronized compact progress rail, and non-redundant Rust metrics.
class FeaturedGoalCard extends StatelessWidget {
  const FeaturedGoalCard({
    super.key,
    required this.goal,
    required this.goalCount,
    required this.engineVersion,
  });

  final FeaturedGoalViewModel goal;
  final int goalCount;
  final String engineVersion;

  @override
  Widget build(BuildContext context) {
    final progress = goal.progress;
    final progressRatio =
        (progress.clampedProgressBps.clamp(0, 10000)) / 10000.0;
    final progressLabel = MoneyFormatter.formatProgressBps(
      progress.clampedProgressBps,
    );
    final targetText = MoneyFormatter.formatAmount(
      progress.targetMinor,
      progress.currency,
    );
    final remainingText = MoneyFormatter.formatAmount(
      progress.remainingMinor,
      progress.currency,
    );
    final goalCountLabel = MoneyFormatter.formatGoalCountRu(goalCount);
    final fillDuration = NexusMotion.resolve(context, NexusMotion.piggyFill);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Section header row (flush-left title, flush-right mono meta).
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            const Flexible(
              child: Text(
                'Активная цель',
                style: NexusTypography.sectionLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: NexusSpacing.sm),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  goal.isDemo ? '$goalCountLabel · Демо' : goalCountLabel,
                  style: NexusTypography.monoMeta,
                  maxLines: 1,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: NexusSpacing.sm),

        // Single refined graphite card.
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(NexusSpacing.lg),
          decoration: BoxDecoration(
            color: NexusColors.surface,
            borderRadius: NexusRadii.borderMd,
            border: Border.all(color: NexusColors.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  const PixelProductArtwork(width: 60, height: 74),
                  const SizedBox(width: NexusSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          goal.title,
                          style: NexusTypography.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 3),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Цель $targetText',
                            style: NexusTypography.bodySmall,
                            maxLines: 1,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: TweenAnimationBuilder<double>(
                                tween: Tween<double>(
                                  begin: 0,
                                  end: progressRatio,
                                ),
                                duration: fillDuration,
                                curve: NexusMotion.curve,
                                builder: (context, animatedValue, _) {
                                  return ClipRRect(
                                    borderRadius: NexusRadii.borderPill,
                                    child: SizedBox(
                                      height: 4,
                                      child: Stack(
                                        children: <Widget>[
                                          Container(
                                            color: NexusColors.surfaceHighlight,
                                          ),
                                          FractionallySizedBox(
                                            widthFactor: animatedValue.clamp(
                                              0.0,
                                              1.0,
                                            ),
                                            child: Container(
                                              decoration: const BoxDecoration(
                                                borderRadius:
                                                    NexusRadii.borderPill,
                                                color: NexusColors.primary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              progressLabel,
                              style: NexusTypography.monoAccent,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: NexusSpacing.md),
                child: Divider(),
              ),
              // Compact 2-column supporting facts row (100% real Rust data).
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Осталось', style: NexusTypography.caption),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            remainingText,
                            style: NexusTypography.numericSmall,
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: NexusSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        const Text('Расчёт', style: NexusTypography.caption),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            'Rust core v$engineVersion',
                            style: NexusTypography.monoMeta.copyWith(
                              color: NexusColors.textSecondary,
                            ),
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
