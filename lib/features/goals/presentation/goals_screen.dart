import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/presentation/widgets/goal_artwork_slot.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';

/// Stage 02 Goals management screen ("Цели" tab).
class GoalsScreen extends StatelessWidget {
  const GoalsScreen({
    super.key,
    required this.controller,
    required this.imagePicker,
    required this.onShowMessage,
    this.onOpenPlanner,
  });

  final GoalsController controller;
  final GoalImagePicker imagePicker;
  final ValueChanged<String> onShowMessage;
  final ValueChanged<SavingsGoal>? onOpenPlanner;

  Future<void> _openStudio(
    BuildContext context, {
    SavingsGoal? existingGoal,
  }) async {
    final result = await Navigator.of(context).push<GoalStudioResult>(
      NexusMotion.slideUpRoute<GoalStudioResult>(
        (_) => GoalStudioScreen(
          controller: controller,
          imagePicker: imagePicker,
          existingGoal: existingGoal,
        ),
      ),
    );
    if (result == null) return;
    if (result.wasDeleted) {
      onShowMessage('Цель удалена.');
    } else if (result.wasCreated && result.savedGoal != null) {
      onShowMessage('Цель «${result.savedGoal!.name}» создана.');
    } else if (result.savedGoal != null) {
      onShowMessage('Изменения сохранены.');
    }
  }

  Future<void> _confirmDelete(BuildContext context, SavingsGoal goal) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: NexusColors.elevatedSurface,
          shape: const RoundedRectangleBorder(
            borderRadius: NexusRadii.borderMd,
            side: BorderSide(color: NexusColors.hairline),
          ),
          title: const Text(
            'Удалить цель?',
            style: NexusTypography.headlineMedium,
          ),
          content: Text(
            'Цель «${goal.name}» и её локальная копия фото будут удалены с устройства.',
            style: NexusTypography.bodyMedium,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text(
                'Отмена',
                style: TextStyle(color: NexusColors.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text(
                'Удалить',
                style: TextStyle(
                  color: NexusColors.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    try {
      await controller.deleteGoal(goal.id);
      onShowMessage('Цель «${goal.name}» удалена.');
    } catch (_) {
      onShowMessage('Не удалось удалить цель.');
    }
  }

  Future<void> _setFeatured(SavingsGoal goal) async {
    try {
      await controller.setFeaturedGoal(goal.id);
      onShowMessage('«${goal.name}» теперь на Главной.');
    } catch (_) {
      onShowMessage('Не удалось обновить главную цель.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final horizontalPadding = screenWidth >= 390
        ? NexusSpacing.xl
        : NexusSpacing.lg;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final goals = controller.goals;
        final goalCountLabel = MoneyFormatter.formatGoalCountRu(goals.length);

        return SafeArea(
          bottom: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              NexusSpacing.md,
              horizontalPadding,
              NexusSpacing.xxl,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    // Compact header row.
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              const Text(
                                'Цели',
                                style: NexusTypography.headlineMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                goalCountLabel,
                                style: NexusTypography.monoMeta,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: NexusSpacing.sm),
                        PressableScale(
                          child: SizedBox(
                            height: 48,
                            child: Center(
                              child: SizedBox(
                                height: 36,
                                child: FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: NexusColors.ctaBackground,
                                    foregroundColor: NexusColors.ctaForeground,
                                    minimumSize: const Size(0, 36),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    shape: const RoundedRectangleBorder(
                                      borderRadius: BorderRadius.all(
                                        Radius.circular(10),
                                      ),
                                    ),
                                    textStyle: const TextStyle(
                                      fontFamily: NexusTypography.sansFamily,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    elevation: 0,
                                    tapTargetSize: MaterialTapTargetSize.padded,
                                  ),
                                  onPressed: () => _openStudio(context),
                                  icon: const Icon(Icons.add_rounded, size: 16),
                                  label: const Text('Новая'),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: NexusSpacing.xl),

                    if (controller.isLoading && goals.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 64),
                        child: Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: NexusColors.primary,
                          ),
                        ),
                      )
                    else if (controller.loadError != null && goals.isEmpty)
                      _buildErrorState(controller.loadError!)
                    else if (goals.isEmpty)
                      _buildEmptyState(context)
                    else
                      ...List<Widget>.generate(goals.length, (index) {
                        final goal = goals[index];
                        return Padding(
                          padding: EdgeInsets.only(
                            bottom: index == goals.length - 1
                                ? 0
                                : NexusSpacing.md,
                          ),
                          child: StaggeredEntrance(
                            index: index,
                            child: _GoalListCard(
                              goal: goal,
                              controller: controller,
                              onSetFeatured: () => _setFeatured(goal),
                              onPlan: onOpenPlanner == null
                                  ? null
                                  : () => onOpenPlanner!(goal),
                              onEdit: () =>
                                  _openStudio(context, existingGoal: goal),
                              onDelete: () => _confirmDelete(context, goal),
                            ),
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(NexusSpacing.xl),
      decoration: BoxDecoration(
        color: NexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(color: NexusColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const GoalArtworkSlot(width: 56, height: 64, borderRadius: 10),
          const SizedBox(height: NexusSpacing.lg),
          const Text(
            'Пока нет сохранённых целей',
            style: NexusTypography.headlineMedium,
          ),
          const SizedBox(height: NexusSpacing.sm),
          const Text(
            'Создайте первую финансовую цель — все данные и выбранные фото хранятся только локально на устройстве.',
            style: NexusTypography.bodyMedium,
          ),
          const SizedBox(height: NexusSpacing.xl),
          PressableScale(
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: NexusColors.ctaBackground,
                  foregroundColor: NexusColors.ctaForeground,
                  minimumSize: const Size(double.infinity, 50),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                  textStyle: const TextStyle(
                    fontFamily: NexusTypography.sansFamily,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                  elevation: 0,
                ),
                onPressed: () => _openStudio(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('Создать цель', maxLines: 1),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(String message) {
    return Container(
      padding: const EdgeInsets.all(NexusSpacing.xl),
      decoration: BoxDecoration(
        color: NexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(color: NexusColors.error.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            message,
            style: NexusTypography.bodyMedium.copyWith(
              color: NexusColors.error,
            ),
          ),
          const SizedBox(height: NexusSpacing.md),
          TextButton(
            onPressed: controller.load,
            child: const Text(
              'Повторить',
              style: TextStyle(color: NexusColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _GoalListCard extends StatelessWidget {
  const _GoalListCard({
    required this.goal,
    required this.controller,
    required this.onSetFeatured,
    required this.onEdit,
    required this.onDelete,
    required this.onPlan,
  });

  final SavingsGoal goal;
  final GoalsController controller;
  final VoidCallback onSetFeatured;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onPlan;

  @override
  Widget build(BuildContext context) {
    final progress = controller.progressForGoal(goal);
    final progressRatio =
        (progress.clampedProgressBps.clamp(0, 10000)) / 10000.0;
    final displayBps = progress.isOverfunded
        ? progress.rawProgressBps.toInt()
        : progress.clampedProgressBps;
    final progressLabel = MoneyFormatter.formatProgressBps(displayBps);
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
    final overfundedText = MoneyFormatter.formatAmount(
      progress.overfundedMinor,
      progress.currency,
    );
    final fillDuration = NexusMotion.resolveDecorative(
      context,
      NexusMotion.piggyFill,
    );

    final String statusSummaryText;
    final Color statusSummaryColor;
    if (progress.isOverfunded) {
      statusSummaryText = 'Накоплено $savedText · сверх цели +$overfundedText';
      statusSummaryColor = NexusColors.primary;
    } else if (progress.isCompleted) {
      statusSummaryText = 'Накоплено $savedText · цель достигнута';
      statusSummaryColor = NexusColors.primary;
    } else if (progress.savedMinor > 0) {
      statusSummaryText = 'Накоплено $savedText · осталось $remainingText';
      statusSummaryColor = NexusColors.textSecondary;
    } else {
      statusSummaryText = 'Осталось $remainingText';
      statusSummaryColor = NexusColors.textSecondary;
    }

    return Container(
      decoration: BoxDecoration(
        color: NexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(color: NexusColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(NexusSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (goal.isFeatured) ...<Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: NexusColors.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        'На главной',
                        style: NexusTypography.monoAccent,
                      ),
                    ],
                  ),
                  const SizedBox(height: NexusSpacing.sm),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    GoalArtworkSlot(
                      width: 56,
                      height: 68,
                      borderRadius: 10,
                      managedImageRef: goal.imagePath,
                      imageStore: controller.imageStore,
                    ),
                    const SizedBox(width: NexusSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            goal.name,
                            style: NexusTypography.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              goal.deadline != null
                                  ? 'Цель $targetText · до ${MoneyFormatter.formatDeadlineRu(goal.deadline!)}'
                                  : 'Цель $targetText',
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
                                              color:
                                                  NexusColors.surfaceHighlight,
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
                const SizedBox(height: NexusSpacing.md),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    statusSummaryText,
                    style: NexusTypography.caption.copyWith(
                      fontSize: 12,
                      color: statusSummaryColor,
                      fontFeatures: NexusTypography.tabularFeatures,
                    ),
                    maxLines: 1,
                  ),
                ),
              ],
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: NexusSpacing.sm,
              vertical: NexusSpacing.xs,
            ),
            child: Wrap(
              spacing: NexusSpacing.xs,
              runSpacing: NexusSpacing.xs,
              children: <Widget>[
                if (onPlan != null)
                  _CardActionButton(
                    key: ValueKey('goal-open-planner-${goal.id}'),
                    icon: Icons.calendar_today_outlined,
                    label: 'План',
                    onTap: onPlan!,
                    minimumHeight: 48,
                  ),
                if (!goal.isFeatured)
                  _CardActionButton(
                    icon: Icons.star_outline_rounded,
                    label: 'На главную',
                    onTap: onSetFeatured,
                  ),
                _CardActionButton(
                  icon: Icons.edit_outlined,
                  label: 'Изменить',
                  onTap: onEdit,
                ),
                _CardActionButton(
                  icon: Icons.delete_outline_rounded,
                  label: 'Удалить',
                  isDestructive: true,
                  onTap: onDelete,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CardActionButton extends StatelessWidget {
  const _CardActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
    this.minimumHeight = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isDestructive;
  final double minimumHeight;

  @override
  Widget build(BuildContext context) {
    final color = isDestructive ? NexusColors.error : NexusColors.textSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.all(Radius.circular(8)),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minimumHeight),
        child: Align(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 15, color: color),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: NexusTypography.bodySmall.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
