import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/home/domain/savings_models.dart';
import 'package:nexus_pig/features/home/presentation/widgets/piggy_bank_visualizer.dart';

/// Featured savings goal card with hero geometric piggy bank visualizer,
/// synchronized progress bar, and Rust-computed metrics.
class FeaturedGoalCard extends StatelessWidget {
  const FeaturedGoalCard({super.key, required this.goal});

  final FeaturedGoalViewModel goal;

  @override
  Widget build(BuildContext context) {
    final progress = goal.progress;
    final progressRatio = (progress.clampedProgressBps.clamp(0, 10000)) / 10000;
    final progressLabel = MoneyFormatter.formatProgressBps(
      progress.clampedProgressBps,
    );
    final savedText = MoneyFormatter.formatAmount(
      progress.savedMinor,
      progress.currency,
    );
    final targetText = MoneyFormatter.formatAmount(
      progress.targetMinor,
      progress.currency,
    );
    final remainingText = MoneyFormatter.formatAmount(
      progress.remainingMinor,
      progress.currency,
    );

    final fillDuration = NexusMotion.resolve(context, NexusMotion.piggyFill);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(NexusSpacing.xl),
      decoration: BoxDecoration(
        color: NexusColors.surface,
        borderRadius: NexusRadii.borderLg,
        border: Border.all(color: NexusColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Header row: Demo badge + target label.
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: NexusSpacing.sm,
              runSpacing: NexusSpacing.xs,
              children: <Widget>[
                if (goal.isDemo)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: NexusColors.surfaceHighlight,
                      borderRadius: NexusRadii.borderPill,
                      border: Border.all(color: NexusColors.border),
                    ),
                    child: Text(
                      'Демо-цель',
                      style: NexusTypography.labelBold.copyWith(
                        color: NexusColors.brightAccent,
                        fontSize: 11,
                      ),
                    ),
                  ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Icon(
                      Icons.calendar_today_outlined,
                      size: 13,
                      color: NexusColors.textSecondary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      goal.targetDateLabel,
                      style: NexusTypography.bodySmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: NexusSpacing.md),
          Text(
            goal.title,
            style: NexusTypography.headlineMedium,
          ),
          const SizedBox(height: NexusSpacing.xs),
          Text(
            goal.subtitle,
            style: NexusTypography.bodySmall,
          ),
          const SizedBox(height: NexusSpacing.lg),

          // Hero Piggy Bank Visualizer.
          PiggyBankVisualizer(
            clampedProgressBps: progress.clampedProgressBps,
          ),
          const SizedBox(height: NexusSpacing.lg),

          // Synchronized progress bar + percentage label.
          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'Прогресс накопления',
                  style: NexusTypography.bodySmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: NexusSpacing.sm),
              Text(
                progressLabel,
                style: NexusTypography.numericSmall.copyWith(
                  color: NexusColors.brightAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: NexusSpacing.sm),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: progressRatio),
            duration: fillDuration,
            curve: NexusMotion.emphasized,
            builder: (context, animatedValue, _) {
              return ClipRRect(
                borderRadius: NexusRadii.borderPill,
                child: SizedBox(
                  height: 8,
                  width: double.infinity,
                  child: Stack(
                    children: <Widget>[
                      Container(color: NexusColors.background),
                      FractionallySizedBox(
                        widthFactor: animatedValue.clamp(0.0, 1.0),
                        child: Container(
                          decoration: const BoxDecoration(
                            borderRadius: NexusRadii.borderPill,
                            gradient: LinearGradient(
                              colors: <Color>[
                                NexusColors.primary,
                                NexusColors.brightAccent,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: NexusSpacing.lg),

          // Clean 3-metric panel (Saved / Target / Remaining).
          Container(
            padding: const EdgeInsets.all(NexusSpacing.md),
            decoration: BoxDecoration(
              color: NexusColors.background,
              borderRadius: NexusRadii.borderMd,
              border: Border.all(color: NexusColors.border),
            ),
            child: Column(
              children: <Widget>[
                _MetricRow(
                  label: 'Накоплено',
                  value: savedText,
                  valueColor: NexusColors.brightAccent,
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Divider(),
                ),
                _MetricRow(
                  label: 'Цель',
                  value: targetText,
                  valueColor: NexusColors.textPrimary,
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Divider(),
                ),
                _MetricRow(
                  label: 'Осталось',
                  value: remainingText,
                  valueColor: NexusColors.textSecondary,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Text(label, style: NexusTypography.bodySmall),
        const SizedBox(width: NexusSpacing.md),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                value,
                style: NexusTypography.numericSmall.copyWith(color: valueColor),
                maxLines: 1,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
