import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/planner/presentation/savings_trajectory.dart';
import 'package:nexus_pig/features/planner/state/savings_planner_controller.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

class SavingsPlannerScreen extends StatelessWidget {
  const SavingsPlannerScreen({super.key, required this.controller});

  final SavingsPlannerController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final goal = controller.goal;
      final isEditing = controller.isEditing;
      return Scaffold(
        appBar: AppBar(
          backgroundColor: context.nexusColors.background,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          leading: const BackButton(),
          title: const Text(
            'План накоплений',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          titleTextStyle: context.nexusType.titleMedium,
          centerTitle: false,
          actions: [
            if (goal != null && !isEditing && controller.plan != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: IconButton(
                  key: const ValueKey('planner-edit'),
                  onPressed: controller.edit,
                  tooltip: controller.hasCurrencyChange
                      ? 'Заменить план'
                      : 'Изменить план',
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                ),
              ),
          ],
        ),
        body: goal == null
            ? _EmptyState(controller: controller)
            : SafeArea(
                top: false,
                bottom: !isEditing,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: ListView(
                      key: ValueKey(isEditing),
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                      children: [
                        Text(
                          goal.name,
                          style: context.nexusType.headlineMedium.copyWith(
                            fontSize: 26,
                          ),
                        ),
                        const SizedBox(height: 12),
                        _GoalSummary(
                          goal: goal,
                          remaining: controller.remainingMinor,
                        ),
                        const SizedBox(height: 20),
                        if (isEditing) ...[
                          _PlanEditor(controller: controller),
                          const SizedBox(height: 20),
                        ],
                        _Recommendation(
                          isEditing: isEditing,
                          currency: goal.currency,
                          frequency: controller.frequency,
                          recommendation: controller.recommendation,
                          deadline: controller.deadline,
                          deadlineHint: controller.deadlineHint,
                        ),
                        if (!isEditing) ...[
                          const SizedBox(height: 20),
                          if (controller.progress case final progress?
                              when !controller.hasCurrencyChange)
                            _Progress(
                              key: ValueKey(controller.plan?.id),
                              progress: progress,
                              today: controller.today,
                              deadline: controller.plan!.deadline,
                              currency: goal.currency,
                              hasActualTransactions:
                                  controller.hasActualTransactions,
                            ),
                          if (controller.plan case final plan?) ...[
                            if (!controller.hasCurrencyChange &&
                                controller.progress != null)
                              const SizedBox(height: 20),
                            _OriginalPlan(
                              plan: plan,
                              currencyChanged: controller.hasCurrencyChange,
                            ),
                          ],
                        ],
                        if (!isEditing)
                          if (controller.error case final error?) ...[
                            const SizedBox(height: 12),
                            _Feedback(error, isError: true),
                          ],
                      ],
                    ),
                  ),
                ),
              ),
        bottomNavigationBar: goal == null || !isEditing
            ? null
            : _SaveBar(
                controller: controller,
                onSave: () => _save(context, goal),
              ),
      );
    },
  );

  Future<void> _save(BuildContext context, SavingsGoal goal) async {
    final deadline = controller.deadline;
    if (deadline == null) return;
    int? confirmedPreviewVersion;
    if (controller.updateGoalDeadline && deadline != goal.deadline) {
      final previewVersion = controller.previewVersion;
      final confirmed = await showDialog<bool>(
        context: context,
        animationStyle: _dialogAnimation(context),
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: const Text('Изменить срок цели?'),
          content: Text(
            goal.deadline == null
                ? 'У цели «${goal.name}» появится срок '
                      '${MoneyFormatter.formatDeadlineRu(deadline)}.'
                : 'Срок цели «${goal.name}» изменится с '
                      '${MoneyFormatter.formatDeadlineRu(goal.deadline!)} '
                      'на ${MoneyFormatter.formatDeadlineRu(deadline)}.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Отмена'),
            ),
            TextButton(
              key: const ValueKey('planner-confirm-deadline'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Изменить и сохранить'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      confirmedPreviewVersion = previewVersion;
    }
    if (await controller.save(
          confirmedPreviewVersion: confirmedPreviewVersion,
        ) &&
        context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('План сохранён')));
    }
  }
}

AnimationStyle? _dialogAnimation(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ? AnimationStyle.noAnimation : null;

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.controller});

  final SavingsPlannerController controller;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: controller.isLoading
          ? const _LoadingIndicator(label: 'Загрузка плана')
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Feedback(
                  controller.error ?? 'Цель недоступна',
                  isError: controller.error != null,
                ),
                if (controller.error != null)
                  TextButton(
                    onPressed: controller.reload,
                    child: const Text('Повторить'),
                  ),
              ],
            ),
    ),
  );
}

class _GoalSummary extends StatelessWidget {
  const _GoalSummary({required this.goal, required this.remaining});

  final SavingsGoal goal;
  final int remaining;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _DetailRow('Цель', _amount(goal.targetMinor, goal.currency)),
      _DetailRow('Накоплено', _amount(goal.savedMinor, goal.currency)),
      _DetailRow('Осталось', _amount(remaining, goal.currency)),
    ],
  );
}

class _PlanEditor extends StatelessWidget {
  const _PlanEditor({required this.controller});

  final SavingsPlannerController controller;

  @override
  Widget build(BuildContext context) {
    final enabled = !controller.isSaving;
    final deadline = controller.deadline;
    final goalDeadline = controller.goal?.deadline;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        const SizedBox(height: 16),
        Text('График взносов', style: context.nexusType.titleMedium),
        const SizedBox(height: 8),
        _FrequencySelector(
          selected: controller.frequency,
          onSelected: enabled ? controller.setFrequency : null,
        ),
        const SizedBox(height: 8),
        _DateField(
          key: const ValueKey('planner-start'),
          label: 'Начало',
          value: controller.startDate,
          onTap: enabled ? () => _pickDate(context, isDeadline: false) : null,
        ),
        const Divider(),
        _DateField(
          key: const ValueKey('planner-deadline'),
          label: 'Срок',
          value: deadline,
          onTap: enabled ? () => _pickDate(context, isDeadline: true) : null,
        ),
        if (controller.frequency == PlannerFrequencyDto.monthly)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: _Feedback(
              'В коротком месяце взнос приходится на последний день',
            ),
          ),
        if (deadline != null && deadline != goalDeadline) ...[
          const SizedBox(height: 4),
          CheckboxListTile(
            key: const ValueKey('planner-update-goal-deadline'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            visualDensity: VisualDensity.standard,
            value: controller.updateGoalDeadline,
            onChanged: enabled
                ? (value) => controller.setUpdateGoalDeadline(value ?? false)
                : null,
            title: Text(
              'Обновить срок цели',
              style: context.nexusType.bodyMedium,
            ),
          ),
          if (controller.updateGoalDeadline)
            _Feedback(
              'Срок цели: ${goalDeadline == null ? 'без срока' : MoneyFormatter.formatDeadlineRu(goalDeadline)} '
              '→ ${MoneyFormatter.formatDeadlineRu(deadline)}',
            ),
        ],
        if (controller.plan != null) ...[
          const SizedBox(height: 8),
          const _Feedback('Сохранение создаст новую версию плана'),
        ],
      ],
    );
  }

  Future<void> _pickDate(
    BuildContext context, {
    required bool isDeadline,
  }) async {
    final today = _asLocalCalendarDay(controller.today);
    final selected = isDeadline ? controller.deadline : controller.startDate;
    final localSelected = selected == null
        ? today
        : _asLocalCalendarDay(selected);
    final last = DateTime(
      today.year + GoalsController.maxDeadlineHorizonYears,
      today.month,
      today.day,
    );
    final first = localSelected.isBefore(today) ? localSelected : today;
    final initial = localSelected.isAfter(last) ? last : localSelected;
    final picked = await showDialog<DateTime>(
      context: context,
      animationStyle: _dialogAnimation(context),
      builder: (dialogContext) => Localizations.override(
        context: dialogContext,
        locale: const Locale('ru'),
        child: DatePickerDialog(
          currentDate: today,
          firstDate: first,
          initialDate: initial,
          lastDate: last,
          helpText: isDeadline ? 'Срок плана' : 'Начало плана',
          cancelText: 'Отмена',
          confirmText: 'Выбрать',
          fieldLabelText: 'Дата',
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    final date = SavingsGoal.normalizeDateOnly(picked);
    if (isDeadline) {
      controller.setDeadline(date);
    } else {
      controller.setStartDate(date);
    }
  }
}

DateTime _asLocalCalendarDay(DateTime date) =>
    DateTime(date.year, date.month, date.day);

class _DateField extends StatelessWidget {
  const _DateField({super.key, required this.label, this.value, this.onTap});

  final String label;
  final DateTime? value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      minimumSize: const Size(double.infinity, 48),
      foregroundColor: context.nexusColors.textPrimary,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      tapTargetSize: MaterialTapTargetSize.padded,
      shape: const RoundedRectangleBorder(borderRadius: NexusRadii.borderSm),
    ),
    child: Row(
      children: [
        Expanded(child: Text(label, style: context.nexusType.bodyMedium)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value == null
                ? 'Выбрать дату'
                : MoneyFormatter.formatDeadlineRu(value!),
            textAlign: TextAlign.end,
            style: context.nexusType.numericSmall,
          ),
        ),
        const SizedBox(width: 12),
        const Icon(Icons.calendar_today_outlined, size: 16),
      ],
    ),
  );
}

class _FrequencySelector extends StatelessWidget {
  const _FrequencySelector({required this.selected, required this.onSelected});

  final PlannerFrequencyDto selected;
  final ValueChanged<PlannerFrequencyDto>? onSelected;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.nexusColors.surface,
      border: Border.all(color: context.nexusColors.hairline),
      borderRadius: NexusRadii.borderMd,
    ),
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          for (final frequency in PlannerFrequencyDto.values)
            Expanded(
              child: Semantics(
                selected: frequency == selected,
                inMutuallyExclusiveGroup: true,
                child: AnimatedContainer(
                  duration: NexusMotion.resolve(context, NexusMotion.press),
                  curve: NexusMotion.curve,
                  decoration: BoxDecoration(
                    color: frequency == selected
                        ? context.nexusColors.surfaceHighlight
                        : Colors.transparent,
                    borderRadius: NexusRadii.borderSm,
                  ),
                  child: TextButton(
                    key: ValueKey('planner-frequency-${frequency.name}'),
                    onPressed: onSelected == null
                        ? null
                        : () => onSelected!(frequency),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      foregroundColor: frequency == selected
                          ? context.nexusColors.textPrimary
                          : context.nexusColors.textSecondary,
                      shape: const RoundedRectangleBorder(
                        borderRadius: NexusRadii.borderSm,
                      ),
                    ),
                    child: Text(
                      _frequencyLabel(frequency),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _Recommendation extends StatelessWidget {
  const _Recommendation({
    required this.isEditing,
    required this.currency,
    required this.frequency,
    required this.recommendation,
    required this.deadline,
    required this.deadlineHint,
  });

  final bool isEditing;
  final CurrencyDto currency;
  final PlannerFrequencyDto frequency;
  final PlannerRecommendationDto? recommendation;
  final DateTime? deadline;
  final String? deadlineHint;

  @override
  Widget build(BuildContext context) {
    final result = recommendation;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isEditing ? 'Рекомендация' : 'Обновлённая рекомендация',
            style: context.nexusType.sectionLabel,
          ),
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            container: true,
            child: AnimatedSwitcher(
              key: const ValueKey('planner-recommendation'),
              duration: NexusMotion.resolve(context, NexusMotion.pageEntrance),
              switchInCurve: NexusMotion.curve,
              switchOutCurve: Curves.easeOut,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topLeft,
                children: [...previous, ?current],
              ),
              child: _RecommendationValue(
                key: ValueKey((
                  result?.regularMinor,
                  result?.finalMinor,
                  result?.isComplete,
                  result?.isOverfunded,
                  result?.isDeadlinePassed,
                  result?.isFeasible,
                  frequency,
                )),
                result: result,
                currency: currency,
                frequency: frequency,
              ),
            ),
          ),
          if (!isEditing && deadline != null) ...[
            const SizedBox(height: 8),
            _Feedback('Срок: ${MoneyFormatter.formatDeadlineRu(deadline!)}'),
          ],
          if (deadlineHint case final hint?) ...[
            const SizedBox(height: 4),
            _Feedback(hint),
          ],
          if (result?.nextDate case final next?) ...[
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 8),
            _DetailRow(
              'Ближайший взнос',
              MoneyFormatter.formatDeadlineRu(plannerDateFromCode(next)),
            ),
            if (result!.nextMinor != result.regularMinor)
              _DetailRow(
                'Сумма взноса',
                _amount(result.nextMinor.toInt(), currency),
              ),
            _DetailRow('Осталось взносов', '${result.contributionCount}'),
            if (result.finalMinor != result.regularMinor) ...[
              const SizedBox(height: 4),
              if (result.finalMinor.toInt() == 0)
                _Feedback(
                  'Дат со взносом: ${result.regularCount} из ${result.contributionCount}',
                )
              else ...[
                _DetailRow(
                  'В начале',
                  '${result.regularCount} × ${_amount(result.regularMinor.toInt(), currency)}',
                ),
                _DetailRow(
                  'Затем',
                  '${result.contributionCount - result.regularCount} × '
                      '${_amount(result.finalMinor.toInt(), currency)}',
                ),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

class _RecommendationValue extends StatelessWidget {
  const _RecommendationValue({
    super.key,
    required this.result,
    required this.currency,
    required this.frequency,
  });

  final PlannerRecommendationDto? result;
  final CurrencyDto currency;
  final PlannerFrequencyDto frequency;

  @override
  Widget build(BuildContext context) {
    final value = result;
    if (value == null) {
      return const _Feedback('Выберите срок, чтобы рассчитать взносы');
    }
    if (value.isComplete) {
      return _Feedback(
        value.isOverfunded ? 'Цель перевыполнена' : 'Цель достигнута',
      );
    }
    if (value.isDeadlinePassed) {
      return const _Feedback('Срок прошёл. Выберите новую дату');
    }
    if (!value.isFeasible) {
      return const _Feedback(
        'В графике нет дат для взноса. Измените начало, срок или частоту',
      );
    }
    final number = MoneyFormatter.formatNumberOnly(
      value.regularMinor.toInt(),
      currency,
    );
    final varies = value.finalMinor != value.regularMinor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              if (varies)
                TextSpan(
                  text: 'до ',
                  style: context.nexusType.bodySmall.copyWith(fontSize: 16),
                ),
              TextSpan(text: number),
              TextSpan(
                text: ' ${MoneyFormatter.currencyCode(currency)}',
                style: context.nexusType.currencyTag.copyWith(
                  color: context.nexusColors.textSecondary,
                ),
              ),
            ],
          ),
          semanticsLabel:
              '${varies ? 'до ' : ''}${_amount(value.regularMinor.toInt(), currency)}',
          style: context.nexusType.displayAmount.copyWith(
            fontSize: number.length > 14 ? 26 : 40,
            letterSpacing: -0.7,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 2),
        _Feedback(_cadence(frequency)),
      ],
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({
    super.key,
    required this.progress,
    required this.today,
    required this.deadline,
    required this.currency,
    required this.hasActualTransactions,
  });

  final PlannerProgressDto progress;
  final DateTime today;
  final DateTime deadline;
  final CurrencyDto currency;
  final bool hasActualTransactions;

  @override
  Widget build(BuildContext context) {
    final difference = progress.differenceMinor.toInt();
    final (label, color, icon) = switch (progress.status) {
      PlannerStatusDto.onTrack => (
        difference < 0 ? 'По плану · взнос до конца дня' : 'По плану',
        context.nexusColors.textSecondary,
        Icons.check_rounded,
      ),
      PlannerStatusDto.ahead => (
        'С опережением',
        context.nexusColors.primary,
        Icons.trending_up_rounded,
      ),
      PlannerStatusDto.behind => (
        'Отставание',
        context.nexusColors.textSecondary,
        Icons.south_east_rounded,
      ),
      PlannerStatusDto.completed => (
        'Цель достигнута',
        context.nexusColors.primary,
        Icons.check_rounded,
      ),
      PlannerStatusDto.deadlinePassed => (
        'Срок плана прошёл',
        context.nexusColors.error,
        Icons.event_busy_outlined,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        const SizedBox(height: 12),
        Text('Ход накоплений', style: context.nexusType.titleMedium),
        const SizedBox(height: 4),
        Semantics(
          liveRegion: true,
          child: Row(
            key: const ValueKey('planner-status'),
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: context.nexusType.bodySmall.copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _DetailRow(
          'По плану к концу дня',
          _amount(progress.plannedMinor.toInt(), currency),
        ),
        _DetailRow(
          'Фактически накоплено',
          _amount(progress.actualMinor.toInt(), currency),
        ),
        _DetailRow(
          'Разница',
          // Matches the ledger: a true minus sign and an unsigned amount.
          '${difference > 0 ? '+' : (difference < 0 ? '−' : '')}'
              '${_amount(difference.abs(), currency)}',
        ),
        const SizedBox(height: 12),
        if (hasActualTransactions &&
            progress.planned.isNotEmpty &&
            progress.actual.isNotEmpty)
          SavingsTrajectory(
            progress: progress,
            today: today,
            deadline: deadline,
            currency: currency,
          )
        else
          const _Feedback(
            'График появится после первой операции по этому плану',
          ),
      ],
    );
  }
}

class _OriginalPlan extends StatelessWidget {
  const _OriginalPlan({required this.plan, required this.currencyChanged});

  final SavedSavingsPlan plan;
  final bool currencyChanged;

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('planner-original'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(),
      const SizedBox(height: 12),
      Text('Первоначальный план', style: context.nexusType.titleMedium),
      const SizedBox(height: 4),
      _Feedback(
        'Версия ${plan.revision} · ${MoneyFormatter.formatDeadlineRu(plan.baselineDate)}',
      ),
      if (currencyChanged) ...[
        const SizedBox(height: 4),
        const _Feedback(
          'Валюта цели изменилась. Для отслеживания накоплений создайте новый план',
        ),
      ],
      const SizedBox(height: 8),
      _DetailRow(
        'На момент сохранения',
        _amount(plan.baselineSavedMinor, plan.currency),
      ),
      _DetailRow(
        'Целевая сумма',
        _amount(plan.baselineTargetMinor, plan.currency),
      ),
      _DetailRow(
        'Взнос ${_cadence(plan.frequency)}',
        _amount(plan.originalRegularMinor, plan.currency),
      ),
      _DetailRow('Срок', MoneyFormatter.formatDeadlineRu(plan.deadline)),
    ],
  );
}

class _SaveBar extends StatelessWidget {
  const _SaveBar({required this.controller, required this.onSave});

  final SavingsPlannerController controller;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.nexusColors.background,
      border: Border(top: BorderSide(color: context.nexusColors.hairline)),
    ),
    child: SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (controller.error case final error?) ...[
                  _Feedback(error, isError: true),
                  const SizedBox(height: 8),
                ],
                FilledButton(
                  key: const ValueKey('planner-save'),
                  onPressed: controller.canSave && !controller.isSaving
                      ? onSave
                      : null,
                  child: controller.isSaving
                      ? const _LoadingIndicator(
                          label: 'Сохранение плана',
                          size: 18,
                        )
                      : const Text('Сохранить план'),
                ),
                if (controller.plan != null)
                  TextButton(
                    key: const ValueKey('planner-cancel-edit'),
                    onPressed: controller.isSaving
                        ? null
                        : controller.cancelEdit,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    child: const Text('Отменить изменения'),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _LoadingIndicator extends StatelessWidget {
  const _LoadingIndicator({required this.label, this.size = 24});

  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return Semantics(liveRegion: true, child: Text(label));
    }
    return SizedBox.square(
      dimension: size,
      child: CircularProgressIndicator(semanticsLabel: label, strokeWidth: 2),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label, style: context.nexusType.bodySmall)),
        const SizedBox(width: 12),
        Flexible(
          child: SizedBox(
            width: double.infinity,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: context.nexusType.numericSmall,
            ),
          ),
        ),
      ],
    ),
  );
}

class _Feedback extends StatelessWidget {
  const _Feedback(this.text, {this.isError = false});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: isError,
    child: Text(
      text,
      style: isError
          ? context.nexusType.bodySmall.copyWith(
              color: context.nexusColors.error,
            )
          : context.nexusType.bodySmall,
    ),
  );
}

String _amount(int minor, CurrencyDto currency) =>
    MoneyFormatter.formatAmount(minor, currency);

String _frequencyLabel(PlannerFrequencyDto frequency) => switch (frequency) {
  PlannerFrequencyDto.daily => 'День',
  PlannerFrequencyDto.weekly => 'Неделя',
  PlannerFrequencyDto.monthly => 'Месяц',
};

String _cadence(PlannerFrequencyDto frequency) => switch (frequency) {
  PlannerFrequencyDto.daily => 'в день',
  PlannerFrequencyDto.weekly => 'в неделю',
  PlannerFrequencyDto.monthly => 'в месяц',
};
