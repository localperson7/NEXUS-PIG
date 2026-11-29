import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

/// Prominent portfolio summary card backed directly by [PortfolioSummaryDto]
/// computed in the Rust calculation engine.
class SavingsSummaryCard extends StatelessWidget {
  const SavingsSummaryCard({
    super.key,
    required this.summary,
    required this.engineVersion,
  });

  final PortfolioSummaryDto summary;
  final String engineVersion;

  @override
  Widget build(BuildContext context) {
    final totalSavedFormatted = MoneyFormatter.formatAmount(
      summary.totalSavedMinor,
      summary.currency,
    );
    final totalRemainingFormatted = MoneyFormatter.formatAmount(
      summary.totalRemainingMinor,
      summary.currency,
    );
    final progressFormatted = MoneyFormatter.formatProgressBps(
      summary.clampedProgressBps,
    );
    final currencyCode = MoneyFormatter.currencyCode(summary.currency);
    final goalCountLabel = MoneyFormatter.formatGoalCountRu(summary.goalCount);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: NexusColors.surface,
        borderRadius: NexusRadii.borderLg,
        border: Border.all(
          color: NexusColors.primary.withValues(alpha: 0.28),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            NexusColors.elevatedSurface,
            NexusColors.surface,
          ],
        ),
      ),
      child: Stack(
        children: <Widget>[
          // Subtle top accent highlight line.
          Positioned(
            top: 0,
            left: NexusSpacing.xl,
            right: NexusSpacing.xl,
            child: Container(
              height: 1.5,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: <Color>[
                    Colors.transparent,
                    NexusColors.brightAccent.withValues(alpha: 0.55),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(NexusSpacing.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // Top pills: Demo indicator + overall progress.
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: NexusSpacing.sm,
                    runSpacing: NexusSpacing.sm,
                    children: <Widget>[
                      _InfoPill(
                        label: 'Демо-данные',
                        backgroundColor: NexusColors.surfaceHighlight,
                        borderColor: NexusColors.border,
                        textColor: NexusColors.textSecondary,
                        leadingDotColor: NexusColors.primary,
                      ),
                      _InfoPill(
                        label: progressFormatted,
                        backgroundColor: NexusColors.primary.withValues(
                          alpha: 0.14,
                        ),
                        borderColor: NexusColors.primary.withValues(alpha: 0.4),
                        textColor: NexusColors.brightAccent,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: NexusSpacing.lg),
                const Text(
                  'Всего накоплено',
                  style: NexusTypography.bodySmall,
                ),
                const SizedBox(height: NexusSpacing.xs),
                SizedBox(
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      totalSavedFormatted,
                      style: NexusTypography.displayAmount,
                      maxLines: 1,
                    ),
                  ),
                ),
                const SizedBox(height: NexusSpacing.md),
                Wrap(
                  spacing: NexusSpacing.sm,
                  runSpacing: NexusSpacing.sm,
                  children: <Widget>[
                    _MetaChip(
                      icon: Icons.payments_outlined,
                      label: currencyCode,
                    ),
                    _MetaChip(
                      icon: Icons.flag_outlined,
                      label: goalCountLabel,
                    ),
                  ],
                ),
                const SizedBox(height: NexusSpacing.lg),
                const Divider(),
                const SizedBox(height: NexusSpacing.md),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: NexusSpacing.sm,
                    runSpacing: NexusSpacing.sm,
                    children: <Widget>[
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Text(
                            'Осталось до цели',
                            style: NexusTypography.bodySmall,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            totalRemainingFormatted,
                            style: NexusTypography.numericSmall.copyWith(
                              color: NexusColors.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: NexusColors.background,
                          borderRadius: NexusRadii.borderSm,
                          border: Border.all(color: NexusColors.border),
                        ),
                        child: Text(
                          'Rust core v$engineVersion',
                          style: NexusTypography.bodySmall.copyWith(
                            fontSize: 11,
                            color: NexusColors.textSecondary,
                            fontFeatures: NexusTypography.tabularFeatures,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({
    required this.label,
    required this.backgroundColor,
    required this.borderColor,
    required this.textColor,
    this.leadingDotColor,
  });

  final String label;
  final Color backgroundColor;
  final Color borderColor;
  final Color textColor;
  final Color? leadingDotColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: NexusRadii.borderPill,
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (leadingDotColor != null) ...<Widget>[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: leadingDotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: NexusTypography.labelBold.copyWith(color: textColor),
          ),
        ],
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: NexusColors.background,
        borderRadius: NexusRadii.borderSm,
        border: Border.all(color: NexusColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: NexusColors.primary),
          const SizedBox(width: 6),
          Text(
            label,
            style: NexusTypography.labelBold.copyWith(
              color: NexusColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
