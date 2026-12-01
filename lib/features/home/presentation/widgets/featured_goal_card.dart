import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:nexus_pig/features/goals/presentation/widgets/goal_artwork_slot.dart';
import 'package:nexus_pig/features/home/domain/savings_models.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show ConvertedGoalDisplayDto;

/// Refined graphite Featured Goal section supporting persisted user goals
/// (normal, completed 100%, and overfunded >100%) as well as isolated demo
/// preview mode.
class FeaturedGoalCard extends StatelessWidget {
  const FeaturedGoalCard({
    super.key,
    required this.goal,
    required this.goalCount,
    required this.engineVersion,
    this.managedImageRef,
    this.imageStore,
    this.deadline,
    this.convertedDisplay,
    this.onEditTap,
    this.onSeeAllTap,
  });

  final FeaturedGoalViewModel goal;
  final int goalCount;
  final String engineVersion;
  final String? managedImageRef;
  final GoalImageStore? imageStore;
  final DateTime? deadline;
  final ConvertedGoalDisplayDto? convertedDisplay;
  final VoidCallback? onEditTap;
  final VoidCallback? onSeeAllTap;

  @override
  Widget build(BuildContext context) {
    final progress = goal.progress;
    final progressRatio =
        (progress.clampedProgressBps.clamp(0, 10000)) / 10000.0;
    final displayBps = progress.isOverfunded
        ? progress.rawProgressBps.toInt()
        : progress.clampedProgressBps;
    final progressLabel = MoneyFormatter.formatProgressBps(displayBps);

    final isConverted = convertedDisplay != null;
    final displayCurrency = isConverted
        ? convertedDisplay!.displayCurrency
        : progress.currency;
    final displayTargetMinor = isConverted
        ? convertedDisplay!.targetMinor
        : progress.targetMinor;
    final displayRemainingMinor = isConverted
        ? convertedDisplay!.remainingMinor
        : progress.remainingMinor;
    final displayOverfundedMinor = isConverted
        ? convertedDisplay!.overfundedMinor
        : progress.overfundedMinor;
    final approxPrefix = isConverted ? '≈ ' : '';

    final targetText = MoneyFormatter.formatAmount(
      displayTargetMinor.toInt(),
      displayCurrency,
    );
    final remainingText = MoneyFormatter.formatAmount(
      displayRemainingMinor.toInt(),
      displayCurrency,
    );
    final overfundedText = MoneyFormatter.formatAmount(
      displayOverfundedMinor.toInt(),
      displayCurrency,
    );
    final goalCountLabel = MoneyFormatter.formatGoalCountRu(goalCount);
    final fillDuration = NexusMotion.resolveDecorative(
      context,
      NexusMotion.piggyFill,
    );

    final String leftMetricLabel;
    final String leftMetricValue;
    final Color leftMetricColor;
    if (progress.isOverfunded) {
      leftMetricLabel = 'Сверх цели';
      leftMetricValue = '$approxPrefix+$overfundedText';
      leftMetricColor = context.nexusColors.primary;
    } else if (progress.isCompleted) {
      leftMetricLabel = 'Статус';
      leftMetricValue = 'Цель достигнута';
      leftMetricColor = context.nexusColors.primary;
    } else {
      leftMetricLabel = 'Осталось';
      leftMetricValue = '$approxPrefix$remainingText';
      leftMetricColor = context.nexusColors.textPrimary;
    }

    final Widget rightMetaWidget;
    if (goal.isDemo) {
      rightMetaWidget = Text(
        '$goalCountLabel · Демо',
        style: context.nexusType.monoMeta,
        maxLines: 1,
      );
    } else if (onSeeAllTap != null) {
      rightMetaWidget = InkWell(
        onTap: onSeeAllTap,
        borderRadius: const BorderRadius.all(Radius.circular(6)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text(
            goalCount > 1 ? 'Все цели ($goalCount) ›' : '$goalCountLabel ›',
            style: context.nexusType.monoMeta.copyWith(
              color: context.nexusColors.textSecondary,
            ),
            maxLines: 1,
          ),
        ),
      );
    } else {
      rightMetaWidget = Text(
        goalCountLabel,
        style: context.nexusType.monoMeta,
        maxLines: 1,
      );
    }

    final cardContent = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(NexusSpacing.lg),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              GoalArtworkSlot(
                width: 60,
                height: 74,
                borderRadius: 10,
                managedImageRef: managedImageRef,
                imageStore: imageStore,
                useDemoPixelArtwork: goal.isDemo,
              ),
              const SizedBox(width: NexusSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            goal.title,
                            style: context.nexusType.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (onEditTap != null) ...<Widget>[
                          const SizedBox(width: NexusSpacing.xs),
                          Icon(
                            Icons.edit_outlined,
                            size: 15,
                            color: context.nexusColors.textMuted,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        deadline != null
                            ? '$approxPrefixЦель $targetText · до ${MoneyFormatter.formatDeadlineRu(deadline!)}'
                            : '$approxPrefixЦель $targetText',
                        style: context.nexusType.bodySmall,
                        maxLines: 1,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(begin: 0, end: progressRatio),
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
                                        color: context
                                            .nexusColors
                                            .surfaceHighlight,
                                      ),
                                      FractionallySizedBox(
                                        widthFactor: animatedValue.clamp(
                                          0.0,
                                          1.0,
                                        ),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            borderRadius: NexusRadii.borderPill,
                                            color: context.nexusColors.primary,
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
                          style: context.nexusType.monoAccent,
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
                    Text(leftMetricLabel, style: context.nexusType.caption),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        leftMetricValue,
                        style: context.nexusType.numericSmall.copyWith(
                          color: leftMetricColor,
                        ),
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
                    Text('Расчёт', style: context.nexusType.caption),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        'Rust core v$engineVersion',
                        style: context.nexusType.monoMeta.copyWith(
                          color: context.nexusColors.textSecondary,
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
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Section header row (flush-left title, flush-right mono meta).
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Flexible(
              child: Text(
                'Активная цель',
                style: context.nexusType.sectionLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: NexusSpacing.sm),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: rightMetaWidget,
              ),
            ),
          ],
        ),
        const SizedBox(height: NexusSpacing.sm),
        if (onEditTap != null)
          InkWell(
            onTap: onEditTap,
            borderRadius: NexusRadii.borderMd,
            child: cardContent,
          )
        else
          cardContent,
      ],
    );
  }
}
