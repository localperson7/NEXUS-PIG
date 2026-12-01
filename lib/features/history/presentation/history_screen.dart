import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/features/history/presentation/transaction_detail_sheet.dart';
import 'package:nexus_pig/features/history/state/history_controller.dart';
import 'package:nexus_pig/src/rust/api/history.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

TextStyle _historyCaption(BuildContext context) => context.nexusType.caption
    .copyWith(fontSize: 12, color: context.nexusColors.textSecondary);

/// Ledger history across goals with search, filters and per-currency totals.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.controller,
    required this.goalsController,
    required this.onShowMessage,
    required this.onOpenGoals,
  });

  /// Null when the app runs without local SQLite storage.
  final HistoryController? controller;
  final GoalsController goalsController;
  final ValueChanged<String> onShowMessage;
  final VoidCallback onOpenGoals;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    _search.text = controller?.filter.query ?? '';
    if (controller != null && !controller.hasLoaded) {
      unawaited(controller.refresh());
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification &&
        notification.metrics.extentAfter < 480) {
      unawaited(widget.controller?.loadMore());
    }
    return false;
  }

  Future<void> _pickGoal(HistoryController controller) async {
    final goals = widget.goalsController.goals;
    final selected = await showModalBottomSheet<_GoalChoice>(
      context: context,
      backgroundColor: context.nexusColors.elevatedSurface,
      showDragHandle: true,
      sheetAnimationStyle: _sheetMotion(context),
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            _GoalOption(
              label: 'Все цели',
              trailing: null,
              selected: controller.filter.goalId == null,
              onTap: () => Navigator.pop(context, const _GoalChoice(null)),
            ),
            for (final goal in goals)
              _GoalOption(
                label: goal.name,
                trailing: MoneyFormatter.currencyCode(goal.currency),
                selected: controller.filter.goalId == goal.id,
                onTap: () => Navigator.pop(context, _GoalChoice(goal.id)),
              ),
          ],
        ),
      ),
    );
    if (mounted && selected != null) controller.setGoal(selected.goalId);
  }

  Future<void> _pickPeriod(HistoryController controller) async {
    final selected = await showModalBottomSheet<HistoryPeriod>(
      context: context,
      backgroundColor: context.nexusColors.elevatedSurface,
      showDragHandle: true,
      sheetAnimationStyle: _sheetMotion(context),
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            for (final period in HistoryPeriod.values)
              _GoalOption(
                label: period.label,
                trailing: null,
                selected: period == controller.period,
                onTap: () => Navigator.pop(context, period),
              ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    if (selected != HistoryPeriod.custom) {
      controller.setPeriod(selected);
      return;
    }

    final today = widget.goalsController.currentCalendarDate;
    final lastDate = DateTime(today.year, today.month, today.day);
    final filter = controller.filter;
    final range = await showDateRangePicker(
      context: context,
      locale: const Locale('ru'),
      firstDate: DateTime(1900),
      lastDate: lastDate,
      currentDate: lastDate,
      initialDateRange: filter.from != null && filter.to != null
          ? DateTimeRange(start: filter.from!, end: filter.to!)
          : null,
      helpText: 'Период операций',
      switchToInputEntryModeIcon: const Icon(Icons.edit_outlined),
      saveText: 'Применить',
      confirmText: 'Применить',
      cancelText: 'Отмена',
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: context.nexusColors.primary,
            onPrimary: context.nexusColors.ctaForeground,
            surface: context.nexusColors.elevatedSurface,
            onSurface: context.nexusColors.textPrimary,
          ),
        ),
        child: child ?? const SizedBox.shrink(),
      ),
    );
    if (mounted && range != null) {
      controller.setCustomRange(range.start, range.end);
    }
  }

  AnimationStyle? _sheetMotion(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null;

  void _reset(HistoryController controller) {
    _search.clear();
    controller.resetFilters();
  }

  Future<void> _openDetails(HistoryEntry entry) {
    return showTransactionDetailSheet(
      context: context,
      entry: entry,
      historyController: widget.controller!,
      goalsController: widget.goalsController,
      onShowMessage: widget.onShowMessage,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final width = MediaQuery.sizeOf(context).width;
    final horizontal = width >= 390 ? NexusSpacing.xl : NexusSpacing.lg;
    if (controller == null) {
      return SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            NexusSpacing.md,
            horizontal,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _Header(subtitle: 'Нет локального хранилища'),
              Expanded(
                child: Center(
                  child: Text(
                    'История недоступна',
                    style: context.nexusType.titleMedium,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final filter = controller.filter;
        final entries = controller.entries;
        final count = controller.summary.fold<int>(
          0,
          (sum, t) => sum + t.count,
        );
        final showEmpty =
            controller.hasLoaded && !controller.isLoading && entries.isEmpty;
        final today = widget.goalsController.currentCalendarDate;
        return SafeArea(
          bottom: false,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: CustomScrollView(
              key: const PageStorageKey<String>('history-list'),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: <Widget>[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    horizontal,
                    NexusSpacing.md,
                    horizontal,
                    0,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _Header(
                              subtitle:
                                  controller.hasLoaded &&
                                      !controller.isSummarizing &&
                                      controller.error == null
                                  ? MoneyFormatter.formatTransactionCountRu(
                                      count,
                                    )
                                  : null,
                              onReset: filter.isDefault
                                  ? null
                                  : () => _reset(controller),
                            ),
                            if (!controller.ledgerIsEmpty ||
                                !filter.isDefault ||
                                controller.isLoading) ...[
                              const SizedBox(height: NexusSpacing.lg),
                              _SearchField(
                                controller: _search,
                                onChanged: controller.setQuery,
                              ),
                              const SizedBox(height: NexusSpacing.md),
                              _KindFilter(
                                selected: filter.kind,
                                onSelected: controller.setKind,
                              ),
                              const SizedBox(height: NexusSpacing.sm),
                              _ScopeRow(
                                goalLabel: _goalLabel(filter.goalId),
                                periodLabel: _periodLabel(controller),
                                hasGoal: filter.goalId != null,
                                hasPeriod: filter.hasDateRange,
                                onGoal: () => _pickGoal(controller),
                                onPeriod: () => _pickPeriod(controller),
                              ),
                            ],
                            if (controller.summary.isNotEmpty) ...[
                              const SizedBox(height: NexusSpacing.xl),
                              _Summary(totals: controller.summary),
                            ],
                            if (controller.error != null) ...[
                              const SizedBox(height: NexusSpacing.lg),
                              _LoadError(
                                message: controller.error!,
                                onRetry: controller.refresh,
                              ),
                            ],
                            const SizedBox(height: NexusSpacing.md),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (showEmpty && controller.error == null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _EmptyHistory(
                      ledgerIsEmpty: controller.ledgerIsEmpty,
                      hasQuery: filter.query.trim().isNotEmpty,
                      onReset: () => _reset(controller),
                      onOpenGoals: widget.onOpenGoals,
                    ),
                  ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: horizontal),
                  sliver: SliverList.builder(
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final day = _operationDay(entry);
                      final startOfGroup =
                          index == 0 ||
                          _operationDay(entries[index - 1]) != day;
                      return Center(
                        key: ValueKey(entry.transaction.id),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 520),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (startOfGroup) _DayHeader(day, today: today),
                              _HistoryTile(
                                entry: entry,
                                onTap: () => _openDetails(entry),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(NexusSpacing.lg),
                    child: controller.nextPageError != null
                        ? _LoadError(
                            message: controller.nextPageError!,
                            onRetry: () => controller.loadMore(retry: true),
                          )
                        : controller.isLoadingMore ||
                              controller.isLoading ||
                              controller.isSummarizing
                        ? const Center(child: _HistoryProgress())
                        : null,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _goalLabel(String? goalId) {
    if (goalId == null) return 'Все цели';
    for (final goal in widget.goalsController.goals) {
      if (goal.id == goalId) return goal.name;
    }
    return 'Цель удалена';
  }

  String _periodLabel(HistoryController controller) {
    if (controller.period != HistoryPeriod.custom) {
      return controller.period.label;
    }
    final from = controller.filter.from!;
    final to = controller.filter.to!;
    final start = MoneyFormatter.formatDeadlineRu(from);
    return from == to
        ? start
        : '$start – ${MoneyFormatter.formatDeadlineRu(to)}';
  }

  static DateTime _operationDay(HistoryEntry entry) {
    final local = entry.transaction.createdAt.toLocal();
    return DateTime(local.year, local.month, local.day);
  }
}

class _GoalChoice {
  const _GoalChoice(this.goalId);
  final String? goalId;
}

class _Header extends StatelessWidget {
  const _Header({required this.subtitle, this.onReset});

  final String? subtitle;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('История', style: context.nexusType.headlineMedium),
            if (subtitle case final label?) ...[
              const SizedBox(height: 4),
              Text(
                label,
                style: context.nexusType.monoMeta.copyWith(
                  color: context.nexusColors.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
      if (onReset != null)
        TextButton(
          key: const ValueKey<String>('history-reset'),
          onPressed: onReset,
          style: TextButton.styleFrom(
            foregroundColor: context.nexusColors.textSecondary,
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          child: const Text('Сбросить'),
        ),
    ],
  );
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
      borderSide: BorderSide(color: context.nexusColors.hairline),
    );
    return TextField(
      key: const ValueKey<String>('history-search'),
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: context.nexusType.bodyMedium.copyWith(
        color: context.nexusColors.textPrimary,
      ),
      decoration: InputDecoration(
        labelText: 'Заметка или цель',
        floatingLabelBehavior: FloatingLabelBehavior.never,
        labelStyle: context.nexusType.bodyMedium.copyWith(
          color: context.nexusColors.textSecondary,
        ),
        prefixIcon: Icon(
          Icons.search_rounded,
          size: 18,
          color: context.nexusColors.textSecondary,
        ),
        suffixIcon: ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) => value.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: 'Очистить поиск',
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: context.nexusColors.textSecondary,
                  ),
                ),
        ),
        filled: true,
        fillColor: context.nexusColors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(
            color: context.nexusColors.primary,
            width: 1.2,
          ),
        ),
      ),
    );
  }
}

class _KindFilter extends StatelessWidget {
  const _KindFilter({required this.selected, required this.onSelected});

  final HistoryKindFilter selected;
  final ValueChanged<HistoryKindFilter> onSelected;

  static const _labels = <HistoryKindFilter, String>{
    HistoryKindFilter.all: 'Все',
    HistoryKindFilter.deposits: 'Пополнения',
    HistoryKindFilter.withdrawals: 'Снятия',
    HistoryKindFilter.corrections: 'Отмены',
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final twoColumns =
              MediaQuery.textScalerOf(context).scale(13) > 16 ||
              constraints.maxWidth < 300;
          final unit = constraints.maxWidth / (twoColumns ? 2 : 10);
          return Wrap(
            children: [
              for (final kind in HistoryKindFilter.values)
                SizedBox(
                  width: twoColumns
                      ? unit
                      : unit *
                            switch (kind) {
                              HistoryKindFilter.deposits => 3.4,
                              HistoryKindFilter.all => 1.6,
                              _ => 2.5,
                            },
                  child: Semantics(
                    selected: kind == selected,
                    inMutuallyExclusiveGroup: true,
                    button: true,
                    child: InkWell(
                      key: ValueKey<String>('history-kind-${kind.name}'),
                      onTap: () => onSelected(kind),
                      borderRadius: NexusRadii.borderSm,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: kind == selected
                              ? context.nexusColors.surfaceHighlight
                              : Colors.transparent,
                          borderRadius: NexusRadii.borderSm,
                        ),
                        child: Text(
                          _labels[kind]!,
                          textAlign: TextAlign.center,
                          style: context.nexusType.bodySmall.copyWith(
                            color: kind == selected
                                ? context.nexusColors.textPrimary
                                : context.nexusColors.textSecondary,
                            fontWeight: kind == selected
                                ? FontWeight.w500
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ScopeRow extends StatelessWidget {
  const _ScopeRow({
    required this.goalLabel,
    required this.periodLabel,
    required this.hasGoal,
    required this.hasPeriod,
    required this.onGoal,
    required this.onPeriod,
  });

  final String goalLabel;
  final String periodLabel;
  final bool hasGoal;
  final bool hasPeriod;
  final VoidCallback onGoal;
  final VoidCallback onPeriod;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: NexusSpacing.sm,
      runSpacing: NexusSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        _ScopeChip(
          key: const ValueKey<String>('history-goal'),
          icon: Icons.track_changes_rounded,
          label: goalLabel,
          active: hasGoal,
          onTap: onGoal,
        ),
        _ScopeChip(
          key: const ValueKey<String>('history-period'),
          icon: Icons.calendar_today_outlined,
          label: periodLabel,
          active: hasPeriod,
          onTap: onPeriod,
        ),
      ],
    );
  }
}

class _ScopeChip extends StatelessWidget {
  const _ScopeChip({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active
        ? context.nexusColors.textPrimary
        : context.nexusColors.textSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: NexusRadii.borderSm,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active
              ? context.nexusColors.surfaceHighlight
              : context.nexusColors.surface,
          borderRadius: NexusRadii.borderSm,
          border: Border.all(color: context.nexusColors.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 216),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.nexusType.bodySmall.copyWith(color: color),
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.expand_more_rounded, size: 16, color: color),
          ],
        ),
      ),
    );
  }
}

class _GoalOption extends StatelessWidget {
  const _GoalOption({
    required this.label,
    required this.trailing,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String? trailing;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    onTap: onTap,
    minTileHeight: 52,
    leading: SizedBox(
      width: 20,
      child: selected
          ? Icon(
              Icons.check_rounded,
              size: 18,
              color: context.nexusColors.primary,
            )
          : null,
    ),
    title: Text(
      label,
      style: context.nexusType.bodyMedium.copyWith(
        color: context.nexusColors.textPrimary,
      ),
    ),
    selected: selected,
    trailing: trailing == null
        ? null
        : Text(trailing!, style: context.nexusType.monoMeta),
  );
}

/// Totals per currency. Different currencies are listed separately and never
/// added together.
class _Summary extends StatelessWidget {
  const _Summary({required this.totals});

  final List<CurrencyTotalsDto> totals;

  @override
  Widget build(BuildContext context) {
    final single = totals.length == 1 ? totals.single : null;
    return Column(
      key: const ValueKey<String>('history-summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text('Итоги без отмен', style: context.nexusType.sectionLabel),
        const SizedBox(height: 4),
        for (final currencyTotals in totals)
          _CurrencyTotals(totals: currencyTotals),
        if (single != null && single.months.length >= 2)
          ExpansionTile(
            key: const PageStorageKey<String>('history-chart-toggle'),
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
                ? AnimationStyle.noAnimation
                : null,
            title: Text('По месяцам', style: context.nexusType.bodyMedium),
            children: [_MonthlyActivity(totals: single)],
          ),
      ],
    );
  }
}

class _CurrencyTotals extends StatelessWidget {
  const _CurrencyTotals({required this.totals});

  final CurrencyTotalsDto totals;

  @override
  Widget build(BuildContext context) {
    final currency = totals.currency;
    String amount(int minor) => MoneyFormatter.formatAmount(minor, currency);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Semantics(
            label:
                'Чистое изменение: ${signedAmount(totals.netMinor.toInt(), currency)}',
            excludeSemantics: true,
            child: Text(
              signedAmount(totals.netMinor.toInt(), currency),
              style: context.nexusType.titleMedium.copyWith(
                fontSize: 22,
                fontFeatures: NexusTypography.tabularFeatures,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                'Внесено ${amount(totals.depositsMinor.toInt())}',
                style: _historyCaption(context),
              ),
              Text(
                'Снято ${amount(totals.withdrawalsMinor.toInt())}',
                style: _historyCaption(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Up to six consecutive months ending with the latest matching activity.
class _MonthlyActivity extends StatelessWidget {
  const _MonthlyActivity({required this.totals});

  final CurrencyTotalsDto totals;

  @override
  Widget build(BuildContext context) {
    final byMonth = {for (final month in totals.months) month.month: month};
    int monthIndex(int month) => (month ~/ 100) * 12 + month % 100 - 1;
    final first = monthIndex(totals.months.first.month);
    final last = monthIndex(totals.months.last.month);
    final months = <(int, int, int)>[];
    var largest = 1;
    for (var at = last; at >= first && at > last - 6; at--) {
      final key = (at ~/ 12) * 100 + at % 12 + 1;
      final bucket = byMonth[key];
      final deposits = bucket?.depositsMinor.toInt() ?? 0;
      final withdrawals = bucket?.withdrawalsMinor.toInt() ?? 0;
      if (deposits > largest) largest = deposits;
      if (withdrawals > largest) largest = withdrawals;
      months.add((key, deposits, withdrawals));
    }
    return Column(
      key: const ValueKey<String>('history-months'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '${MoneyFormatter.currencyCode(totals.currency)} · верхняя полоса — внесено, нижняя — снято',
          style: _historyCaption(context),
        ),
        const SizedBox(height: NexusSpacing.sm),
        for (final (month, deposits, withdrawals) in months)
          _MonthRow(
            month: month,
            deposits: deposits,
            withdrawals: withdrawals,
            largest: largest,
            currency: totals.currency,
          ),
      ],
    );
  }
}

class _MonthRow extends StatelessWidget {
  const _MonthRow({
    required this.month,
    required this.deposits,
    required this.withdrawals,
    required this.largest,
    required this.currency,
  });

  final int month;
  final int deposits;
  final int withdrawals;
  final int largest;
  final CurrencyDto currency;

  static const _names = <String>[
    'янв',
    'фев',
    'мар',
    'апр',
    'май',
    'июн',
    'июл',
    'авг',
    'сен',
    'окт',
    'ноя',
    'дек',
  ];

  @override
  Widget build(BuildContext context) {
    final label = '${_names[month % 100 - 1]} ${month ~/ 100 % 100}';
    final description =
        '$label: внесено ${MoneyFormatter.formatAmount(deposits, currency)}, '
        'снято ${MoneyFormatter.formatAmount(withdrawals, currency)}';
    // Ratios affect drawing only. Text and accessibility use exact amounts.
    return Semantics(
      label: description,
      excludeSemantics: true,
      child: Tooltip(
        message: description,
        excludeFromSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: <Widget>[
              Flexible(
                flex: 2,
                child: Text(
                  label,
                  style: context.nexusType.monoMeta.copyWith(
                    color: context.nexusColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _Bar(
                      fraction: deposits / largest,
                      color: context.nexusColors.primary,
                    ),
                    const SizedBox(height: 4),
                    _Bar(
                      fraction: withdrawals / largest,
                      color: context.nexusColors.textSecondary,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                flex: 4,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (deposits == 0 && withdrawals == 0)
                        Text(
                          'Нет операций',
                          style: context.nexusType.bodySmall,
                        ),
                      if (deposits > 0)
                        Text(
                          signedAmount(deposits, currency),
                          textAlign: TextAlign.end,
                          style: context.nexusType.bodySmall,
                        ),
                      if (withdrawals > 0)
                        Text(
                          signedAmount(-withdrawals, currency),
                          textAlign: TextAlign.end,
                          style: context.nexusType.bodySmall,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.fraction, required this.color});

  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    widthFactor: fraction,
    alignment: Alignment.centerLeft,
    child: Container(
      height: 4,
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.all(Radius.circular(2)),
      ),
    ),
  );
}

class _DayHeader extends StatelessWidget {
  const _DayHeader(this.day, {required this.today});

  final DateTime day;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final localToday = DateTime(today.year, today.month, today.day);
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final label = day == localToday
        ? 'Сегодня'
        : day == yesterday
        ? 'Вчера'
        : MoneyFormatter.formatDeadlineRu(day);
    return Padding(
      padding: const EdgeInsets.only(top: NexusSpacing.lg, bottom: 4),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: context.nexusType.monoMeta.copyWith(
            color: context.nexusColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.entry, required this.onTap});

  final HistoryEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tx = entry.transaction;
    final muted = entry.isReversed;
    final local = tx.createdAt.toLocal();
    final time =
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    final note = tx.note?.trim();
    final origin = tx.isCrossCurrency
        ? MoneyFormatter.formatAmount(
            tx.originalAmountMinor!,
            tx.originalCurrency!,
          )
        : null;
    final IconData glyph = entry.isReversal
        ? Icons.undo_rounded
        : entry.isDeposit
        ? Icons.south_west_rounded
        : Icons.north_east_rounded;
    final glyphColor = muted || entry.isReversal
        ? context.nexusColors.textMuted
        : entry.isDeposit
        ? context.nexusColors.primary
        : context.nexusColors.textSecondary;
    final signed = signedAmount(
      entry.isDeposit ? tx.amountMinor : -tx.amountMinor,
      tx.currency,
    );
    final title = Text(
      entry.typeLabel,
      style: context.nexusType.bodyMedium.copyWith(
        color: muted
            ? context.nexusColors.textSecondary
            : context.nexusColors.textPrimary,
        fontWeight: FontWeight.w500,
      ),
    );
    return Semantics(
      button: true,
      onTap: onTap,
      label: [
        entry.typeLabel,
        signed,
        if (origin != null) 'Исходная сумма $origin',
        entry.goalName,
        MoneyFormatter.formatDeadlineRu(local),
        time,
        if (entry.isReversed) 'отменено',
        if (note != null && note.isNotEmpty) note,
      ].join(', '),
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey<String>('history-entry-${tx.id}'),
        onTap: onTap,
        excludeFromSemantics: true,
        borderRadius: NexusRadii.borderSm,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: context.nexusColors.surface,
                    borderRadius: NexusRadii.borderSm,
                  ),
                  child: Icon(glyph, size: 16, color: glyphColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          title,
                          if (entry.isReversed)
                            Text('отменено', style: _historyCaption(context)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        entry.goalName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _historyCaption(context),
                      ),
                      if (note != null && note.isNotEmpty)
                        Text(
                          note,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _historyCaption(context),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.46,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        signed,
                        textAlign: TextAlign.end,
                        style: context.nexusType.bodyMedium.copyWith(
                          color: muted
                              ? context.nexusColors.textSecondary
                              : context.nexusColors.textPrimary,
                          fontFeatures: NexusTypography.tabularFeatures,
                          decoration: muted ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      if (origin != null)
                        Text(
                          origin,
                          textAlign: TextAlign.end,
                          style: _historyCaption(context),
                        ),
                    ],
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

class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory({
    required this.ledgerIsEmpty,
    required this.hasQuery,
    required this.onReset,
    required this.onOpenGoals,
  });

  final bool ledgerIsEmpty;
  final bool hasQuery;
  final VoidCallback onReset;
  final VoidCallback onOpenGoals;

  @override
  Widget build(BuildContext context) {
    final title = ledgerIsEmpty
        ? 'Операций пока нет'
        : hasQuery
        ? 'Поиск ничего не нашёл'
        : 'Нет операций по этим фильтрам';
    final description = ledgerIsEmpty
        ? 'Здесь появятся пополнения и снятия по вашим целям'
        : hasQuery
        ? 'Попробуйте другое слово из заметки или названия цели'
        : 'Выберите другую цель, тип операции или период';
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 64),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            title,
            style: context.nexusType.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: context.nexusType.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: ledgerIsEmpty ? onOpenGoals : onReset,
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
            child: Text(ledgerIsEmpty ? 'Перейти к целям' : 'Сбросить фильтры'),
          ),
        ],
      ),
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Column(
      children: [
        Text(
          message,
          style: context.nexusType.bodyMedium,
          textAlign: TextAlign.center,
        ),
        TextButton(onPressed: onRetry, child: const Text('Повторить')),
      ],
    ),
  );
}

class _HistoryProgress extends StatelessWidget {
  const _HistoryProgress();

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? Text('Загрузка…', style: context.nexusType.bodySmall)
      : SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(
            semanticsLabel: 'Загрузка истории',
            strokeWidth: 2,
            color: context.nexusColors.textSecondary,
          ),
        );
}

/// `+500 000 UZS`, `−120 177 UZS` or `0 UZS`, using a true minus sign.
String signedAmount(int minor, CurrencyDto currency) {
  final text = MoneyFormatter.formatAmount(minor.abs(), currency);
  if (minor > 0) return '+$text';
  if (minor < 0) return '−$text';
  return text;
}
