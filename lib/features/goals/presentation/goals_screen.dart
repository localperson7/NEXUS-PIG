import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/future_me/presentation/future_me_views.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/presentation/widgets/goal_artwork_slot.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/presentation/widgets/savings_transaction_sheet.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show TransactionKindDto;

/// Goals management screen ("Цели" tab) separating unfinished (Active) and
/// achieved (Completed) goals while preserving full access to history, plans,
/// Future Me letters, edits, and withdrawals.
class GoalsScreen extends StatefulWidget {
  const GoalsScreen({
    super.key,
    required this.controller,
    required this.imagePicker,
    required this.onShowMessage,
    this.exchangeRateController,
    this.sectionNotifier,
    this.onOpenPlanner,
    this.onOpenGoalHistory,
  });

  final GoalsController controller;
  final ExchangeRateController? exchangeRateController;
  final GoalImagePicker imagePicker;
  final ValueNotifier<int>? sectionNotifier;
  final ValueChanged<String> onShowMessage;
  final ValueChanged<SavingsGoal>? onOpenPlanner;
  final ValueChanged<SavingsGoal>? onOpenGoalHistory;

  @override
  State<GoalsScreen> createState() => _GoalsScreenState();
}

class _GoalsScreenState extends State<GoalsScreen> {
  int _sectionIndex = 0;

  @override
  void initState() {
    super.initState();
    _sectionIndex = (widget.sectionNotifier?.value ?? 0).clamp(0, 1);
    widget.sectionNotifier?.addListener(_syncSectionFromNotifier);
  }

  @override
  void didUpdateWidget(covariant GoalsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sectionNotifier != widget.sectionNotifier) {
      oldWidget.sectionNotifier?.removeListener(_syncSectionFromNotifier);
      widget.sectionNotifier?.addListener(_syncSectionFromNotifier);
      _sectionIndex = (widget.sectionNotifier?.value ?? _sectionIndex).clamp(
        0,
        1,
      );
    }
  }

  @override
  void dispose() {
    widget.sectionNotifier?.removeListener(_syncSectionFromNotifier);
    super.dispose();
  }

  void _syncSectionFromNotifier() {
    final next = (widget.sectionNotifier?.value ?? 0).clamp(0, 1);
    if (next != _sectionIndex && mounted) {
      setState(() => _sectionIndex = next);
    }
  }

  void _selectSection(int index) {
    final clamped = index.clamp(0, 1);
    if (_sectionIndex != clamped) {
      setState(() => _sectionIndex = clamped);
    }
    if (widget.sectionNotifier != null &&
        widget.sectionNotifier!.value != clamped) {
      widget.sectionNotifier!.value = clamped;
    }
  }

  Future<void> _openStudio(
    BuildContext context, {
    SavingsGoal? existingGoal,
  }) async {
    final result = await Navigator.of(context).push<GoalStudioResult>(
      NexusMotion.slideUpRoute<GoalStudioResult>(
        (_) => GoalStudioScreen(
          controller: widget.controller,
          imagePicker: widget.imagePicker,
          existingGoal: existingGoal,
        ),
      ),
    );
    if (result == null) return;
    if (result.wasDeleted) {
      widget.onShowMessage('Цель удалена.');
    } else if (result.wasCreated && result.savedGoal != null) {
      widget.onShowMessage('Цель «${result.savedGoal!.name}» создана.');
    } else if (result.savedGoal != null) {
      widget.onShowMessage('Изменения сохранены.');
    }
  }

  Future<void> _openWithdrawal(BuildContext context, SavingsGoal goal) async {
    final exchangeController = widget.exchangeRateController;
    if (exchangeController == null) return;
    final result = await showSavingsTransactionSheet(
      context: context,
      controller: widget.controller,
      exchangeRateController: exchangeController,
      initialGoalId: goal.id,
      initialKind: TransactionKindDto.withdrawal,
    );
    if (result == null || !mounted) return;
    final tx = result.transaction;
    final formatted = MoneyFormatter.formatAmount(tx.amountMinor, tx.currency);
    if (tx.kind == TransactionKindDto.withdrawal) {
      widget.onShowMessage('Снято $formatted из копилки.');
    } else {
      widget.onShowMessage('Пополнено на $formatted.');
    }
  }

  Future<void> _confirmDelete(BuildContext context, SavingsGoal goal) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: context.nexusColors.elevatedSurface,
          shape: RoundedRectangleBorder(
            borderRadius: NexusRadii.borderMd,
            side: BorderSide(color: context.nexusColors.hairline),
          ),
          title: Text('Удалить цель?', style: context.nexusType.headlineMedium),
          content: Text(
            'Цель «${goal.name}» и её локальная копия фото будут удалены с устройства.',
            style: context.nexusType.bodyMedium,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(
                'Отмена',
                style: TextStyle(color: context.nexusColors.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(
                'Удалить',
                style: TextStyle(
                  color: context.nexusColors.error,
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
      await widget.controller.deleteGoal(goal.id);
      widget.onShowMessage('Цель «${goal.name}» удалена.');
    } catch (_) {
      widget.onShowMessage('Не удалось удалить цель.');
    }
  }

  Future<void> _setFeatured(SavingsGoal goal) async {
    try {
      await widget.controller.setFeaturedGoal(goal.id);
      widget.onShowMessage('«${goal.name}» теперь на Главной.');
    } on GoalValidationException catch (error) {
      widget.onShowMessage(error.message);
    } catch (_) {
      widget.onShowMessage('Не удалось обновить главную цель.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final horizontalPadding = screenWidth >= 390
        ? NexusSpacing.xl
        : NexusSpacing.lg;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final allGoals = widget.controller.goals;
        final activeGoals = widget.controller.activeGoals;
        final completedGoals = widget.controller.completedGoals;
        final visibleGoals = _sectionIndex == 0 ? activeGoals : completedGoals;

        final String headerSubtitle;
        if (allGoals.isEmpty) {
          headerSubtitle = MoneyFormatter.formatGoalCountRu(0);
        } else if (completedGoals.isEmpty) {
          headerSubtitle = MoneyFormatter.formatGoalCountRu(allGoals.length);
        } else {
          headerSubtitle =
              '${MoneyFormatter.formatActiveGoalCountRu(activeGoals.length)} · выполнено ${completedGoals.length}';
        }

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
                              Text(
                                'Цели',
                                style: context.nexusType.headlineMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                headerSubtitle,
                                style: context.nexusType.monoMeta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
                                    backgroundColor:
                                        context.nexusColors.ctaBackground,
                                    foregroundColor:
                                        context.nexusColors.ctaForeground,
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
                    const SizedBox(height: NexusSpacing.lg),

                    if (allGoals.isNotEmpty) ...<Widget>[
                      _GoalsSectionToggle(
                        selectedIndex: _sectionIndex,
                        activeCount: activeGoals.length,
                        completedCount: completedGoals.length,
                        onSelected: _selectSection,
                      ),
                      const SizedBox(height: NexusSpacing.lg),
                    ],

                    if (widget.controller.isLoading && allGoals.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 64),
                        child: Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: context.nexusColors.primary,
                          ),
                        ),
                      )
                    else if (widget.controller.loadError != null &&
                        allGoals.isEmpty)
                      _buildErrorState(context, widget.controller.loadError!)
                    else if (allGoals.isEmpty)
                      _buildEmptyState(context)
                    else if (visibleGoals.isEmpty)
                      _sectionIndex == 0
                          ? _buildNoActiveGoalsState(
                              context,
                              completedCount: completedGoals.length,
                            )
                          : _buildNoCompletedGoalsState(context)
                    else
                      ...List<Widget>.generate(visibleGoals.length, (index) {
                        final goal = visibleGoals[index];
                        return Padding(
                          padding: EdgeInsets.only(
                            bottom: index == visibleGoals.length - 1
                                ? 0
                                : NexusSpacing.md,
                          ),
                          child: StaggeredEntrance(
                            index: index,
                            child: _GoalListCard(
                              goal: goal,
                              controller: widget.controller,
                              onSetFeatured: goal.isActive
                                  ? () => _setFeatured(goal)
                                  : null,
                              onPlan: widget.onOpenPlanner == null
                                  ? null
                                  : () => widget.onOpenPlanner!(goal),
                              onHistory: widget.onOpenGoalHistory == null
                                  ? null
                                  : () => widget.onOpenGoalHistory!(goal),
                              onWithdraw:
                                  goal.isCompleted &&
                                      widget.exchangeRateController != null &&
                                      goal.savedMinor > 0
                                  ? () => _openWithdrawal(context, goal)
                                  : null,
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
        color: context.nexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const GoalArtworkSlot(width: 56, height: 64, borderRadius: 10),
          const SizedBox(height: NexusSpacing.lg),
          Text(
            'Пока нет сохранённых целей',
            style: context.nexusType.headlineMedium,
          ),
          const SizedBox(height: NexusSpacing.sm),
          Text(
            'Создайте первую финансовую цель — все данные и выбранные фото хранятся только локально на устройстве.',
            style: context.nexusType.bodyMedium,
          ),
          const SizedBox(height: NexusSpacing.xl),
          PressableScale(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 50),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: context.nexusColors.ctaBackground,
                  foregroundColor: context.nexusColors.ctaForeground,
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

  Widget _buildNoActiveGoalsState(
    BuildContext context, {
    required int completedCount,
  }) {
    return Container(
      key: const ValueKey('goals-active-empty'),
      padding: const EdgeInsets.all(NexusSpacing.xl),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Все текущие цели выполнены',
            style: context.nexusType.headlineMedium,
          ),
          const SizedBox(height: NexusSpacing.sm),
          Text(
            'Создайте новую цель или откройте раздел «Выполнено», чтобы посмотреть историю и письма.',
            style: context.nexusType.bodyMedium,
          ),
          const SizedBox(height: NexusSpacing.xl),
          PressableScale(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 50),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: context.nexusColors.ctaBackground,
                  foregroundColor: context.nexusColors.ctaForeground,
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
                label: const Text('Создать цель'),
              ),
            ),
          ),
          const SizedBox(height: NexusSpacing.sm),
          PressableScale(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: OutlinedButton(
                key: const ValueKey('goals-switch-to-completed'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: context.nexusColors.surface,
                  foregroundColor: context.nexusColors.textPrimary,
                  minimumSize: const Size(double.infinity, 44),
                  side: BorderSide(color: context.nexusColors.hairline),
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                ),
                onPressed: () => _selectSection(1),
                child: Text('Открыть выполненные ($completedCount)'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoCompletedGoalsState(BuildContext context) {
    return Container(
      key: const ValueKey('goals-completed-empty'),
      padding: const EdgeInsets.all(NexusSpacing.xl),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Пока нет выполненных целей',
            style: context.nexusType.headlineMedium,
          ),
          const SizedBox(height: NexusSpacing.sm),
          Text(
            'Когда цель достигнет 100%, она появится здесь вместе с историей операций, планом и письмом себе.',
            style: context.nexusType.bodyMedium,
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(BuildContext context, String message) {
    return Container(
      padding: const EdgeInsets.all(NexusSpacing.xl),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(
          color: context.nexusColors.error.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            message,
            style: context.nexusType.bodyMedium.copyWith(
              color: context.nexusColors.error,
            ),
          ),
          const SizedBox(height: NexusSpacing.md),
          TextButton(
            onPressed: widget.controller.load,
            child: Text(
              'Повторить',
              style: TextStyle(color: context.nexusColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _GoalsSectionToggle extends StatelessWidget {
  const _GoalsSectionToggle({
    required this.selectedIndex,
    required this.activeCount,
    required this.completedCount,
    required this.onSelected,
  });

  final int selectedIndex;
  final int activeCount;
  final int completedCount;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _SegmentTab(
              key: const ValueKey('goals-segment-active'),
              label: 'Активные',
              count: activeCount,
              selected: selectedIndex == 0,
              onTap: () => onSelected(0),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _SegmentTab(
              key: const ValueKey('goals-segment-completed'),
              label: 'Выполнено',
              count: completedCount,
              selected: selectedIndex == 1,
              onTap: () => onSelected(1),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentTab extends StatelessWidget {
  const _SegmentTab({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = NexusMotion.resolveDecorative(
      context,
      const Duration(milliseconds: 180),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: '$label: $count',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: const BorderRadius.all(Radius.circular(9)),
          child: AnimatedContainer(
            duration: duration,
            curve: NexusMotion.curve,
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: selected
                  ? context.nexusColors.elevatedSurface
                  : Colors.transparent,
              borderRadius: const BorderRadius.all(Radius.circular(9)),
              border: Border.all(
                color: selected
                    ? context.nexusColors.primary.withValues(alpha: 0.42)
                    : Colors.transparent,
              ),
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontFamily: NexusTypography.sansFamily,
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: selected
                            ? context.nexusColors.textPrimary
                            : context.nexusColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$count',
                      maxLines: 1,
                      style:
                          (selected
                                  ? context.nexusType.monoAccent
                                  : context.nexusType.monoMeta)
                              .copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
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
    required this.onHistory,
    required this.onWithdraw,
  });

  final SavingsGoal goal;
  final GoalsController controller;
  final VoidCallback? onSetFeatured;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onPlan;
  final VoidCallback? onHistory;
  final VoidCallback? onWithdraw;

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
      progress.savedMinor.toInt(),
      progress.currency,
    );
    final targetText = MoneyFormatter.formatAmount(
      progress.targetMinor.toInt(),
      progress.currency,
    );
    final remainingText = MoneyFormatter.formatAmount(
      progress.remainingMinor.toInt(),
      progress.currency,
    );
    final overfundedText = MoneyFormatter.formatAmount(
      progress.overfundedMinor.toInt(),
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
      statusSummaryColor = context.nexusColors.primary;
    } else if (progress.isCompleted) {
      statusSummaryText = 'Накоплено $savedText · цель достигнута';
      statusSummaryColor = context.nexusColors.primary;
    } else if (progress.savedMinor.toInt() > 0) {
      statusSummaryText = 'Накоплено $savedText · осталось $remainingText';
      statusSummaryColor = context.nexusColors.textSecondary;
    } else {
      statusSummaryText = 'Осталось $remainingText';
      statusSummaryColor = context.nexusColors.textSecondary;
    }

    return Container(
      key: ValueKey('goal-card-${goal.id}'),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(
          color: goal.isCompleted
              ? context.nexusColors.primary.withValues(alpha: 0.28)
              : context.nexusColors.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(NexusSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (goal.isActive && goal.isFeatured) ...<Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: context.nexusColors.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'На главной',
                        style: context.nexusType.bodySmall.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: context.nexusColors.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: NexusSpacing.sm),
                ] else if (goal.isCompleted) ...<Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.check_circle_outline_rounded,
                        size: 14,
                        color: context.nexusColors.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        progress.isOverfunded
                            ? 'Выполнено · сверх цели'
                            : 'Выполнено',
                        style: context.nexusType.bodySmall.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: context.nexusColors.primary,
                        ),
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
                            style: context.nexusType.titleMedium,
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
                              style: context.nexusType.bodySmall,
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
                                                  borderRadius:
                                                      NexusRadii.borderPill,
                                                  color: context
                                                      .nexusColors
                                                      .primary,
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
                const SizedBox(height: NexusSpacing.md),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    statusSummaryText,
                    style: context.nexusType.caption.copyWith(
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
              vertical: 2,
            ),
            child: Wrap(
              spacing: NexusSpacing.xs,
              runSpacing: 0,
              children: <Widget>[
                if (goal.isCompleted && onHistory != null)
                  _CardActionButton(
                    key: ValueKey('goal-open-history-${goal.id}'),
                    icon: Icons.receipt_long_outlined,
                    label: 'История',
                    onTap: onHistory!,
                    minimumHeight: 48,
                  ),
                if (onWithdraw != null)
                  _CardActionButton(
                    key: ValueKey('goal-withdraw-${goal.id}'),
                    icon: Icons.remove_circle_outline_rounded,
                    label: 'Забрать',
                    onTap: onWithdraw!,
                    minimumHeight: 48,
                  ),
                if (onPlan != null)
                  _CardActionButton(
                    key: ValueKey('goal-open-planner-${goal.id}'),
                    icon: Icons.calendar_today_outlined,
                    label: 'План',
                    onTap: onPlan!,
                    minimumHeight: 48,
                  ),
                if (goal.canOpenFutureMe)
                  _CardActionButton(
                    key: ValueKey('goal-open-letter-${goal.id}'),
                    icon: Icons.mark_email_read_outlined,
                    label: 'Моё письмо',
                    minimumHeight: 48,
                    onTap: () => openFutureMeLetter(context, controller, goal),
                  )
                else if (goal.futureMe != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 14,
                    ),
                    child: Text(
                      'Письмо сохранено',
                      style: context.nexusType.bodySmall,
                    ),
                  ),
                if (goal.isActive && !goal.isFeatured && onSetFeatured != null)
                  _CardActionButton(
                    key: ValueKey('goal-set-featured-${goal.id}'),
                    icon: Icons.star_outline_rounded,
                    label: 'На главную',
                    onTap: onSetFeatured!,
                    minimumHeight: 48,
                  ),
                _CardActionButton(
                  key: ValueKey('goal-edit-${goal.id}'),
                  icon: Icons.edit_outlined,
                  label: 'Изменить',
                  onTap: onEdit,
                  minimumHeight: 48,
                ),
                _CardActionButton(
                  key: ValueKey('goal-delete-${goal.id}'),
                  icon: Icons.delete_outline_rounded,
                  label: 'Удалить',
                  isDestructive: true,
                  onTap: onDelete,
                  minimumHeight: 48,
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
    final color = isDestructive
        ? context.nexusColors.error
        : context.nexusColors.textSecondary;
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
                  style: context.nexusType.bodySmall.copyWith(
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
