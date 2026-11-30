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

/// Ledger history across goals with search, filters and per-currency totals.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.controller,
    required this.goalsController,
    required this.onShowMessage,
  });

  /// Null when the app runs without local SQLite storage.
  final HistoryController? controller;
  final GoalsController goalsController;
  final ValueChanged<String> onShowMessage;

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
    if (notification.metrics.extentAfter < 480) {
      unawaited(widget.controller?.loadMore());
    }
    return false;
  }

  Future<void> _pickGoal(HistoryController controller) async {
    final goals = widget.goalsController.goals;
    final selected = await showModalBottomSheet<_GoalChoice>(
      context: context,
      backgroundColor: NexusColors.elevatedSurface,
      showDragHandle: true,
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
    if (selected != null) controller.setGoal(selected.goalId);
  }

  Future<void> _pickPeriod(HistoryController controller) async {
    final today = widget.goalsController.currentCalendarDate;
    final lastDate = DateTime(today.year, today.month, today.day);
    final filter = controller.filter;
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: lastDate,
      currentDate: lastDate,
      initialDateRange: filter.from != null && filter.to != null
          ? DateTimeRange(start: filter.from!, end: filter.to!)
          : null,
      helpText: 'Период операций',
      saveText: 'Применить',
      cancelText: 'Отмена',
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: NexusColors.primary,
            onPrimary: NexusColors.ctaForeground,
            surface: NexusColors.elevatedSurface,
            onSurface: NexusColors.textPrimary,
          ),
        ),
        child: child ?? const SizedBox.shrink(),
      ),
    );
    if (range != null) controller.setDateRange(range.start, range.end);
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
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _Header(subtitle: 'Нет локального хранилища'),
              Expanded(child: _EmptyHistory(filtered: false, onReset: null)),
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
        final rows = _buildRows(entries);
        final showEmpty = controller.hasLoaded && entries.isEmpty;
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
                              subtitle: controller.hasLoaded
                                  ? MoneyFormatter.formatTransactionCountRu(
                                      count,
                                    )
                                  : ' ',
                            ),
                            if (!controller.ledgerIsEmpty ||
                                !filter.isDefault) ...[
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
                                periodLabel: _periodLabel(filter),
                                hasGoal: filter.goalId != null,
                                hasPeriod: filter.hasDateRange,
                                onGoal: () => _pickGoal(controller),
                                onPeriod: () => _pickPeriod(controller),
                                onClearPeriod: () =>
                                    controller.setDateRange(null, null),
                                onReset: filter.isDefault
                                    ? null
                                    : () {
                                        _search.clear();
                                        controller.resetFilters();
                                      },
                              ),
                            ],
                            if (controller.summary.isNotEmpty) ...[
                              const SizedBox(height: NexusSpacing.xl),
                              _Summary(totals: controller.summary),
                            ],
                            if (controller.error != null) ...[
                              const SizedBox(height: NexusSpacing.md),
                              Text(
                                controller.error!,
                                style: NexusTypography.bodySmall.copyWith(
                                  color: NexusColors.error,
                                ),
                              ),
                            ],
                            const SizedBox(height: NexusSpacing.md),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (showEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _EmptyHistory(
                      filtered: !controller.ledgerIsEmpty,
                      onReset: filter.isDefault
                          ? null
                          : () {
                              _search.clear();
                              controller.resetFilters();
                            },
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: horizontal),
                    sliver: SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        final child = row.entry == null
                            ? _DayHeader(row.day!)
                            : _HistoryTile(
                                entry: row.entry!,
                                onTap: () => _openDetails(row.entry!),
                              );
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 520),
                            child: child,
                          ),
                        );
                      },
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 72,
                    child:
                        controller.isLoadingMore ||
                            (controller.isLoading && !controller.hasLoaded)
                        ? const Center(
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: NexusColors.textSecondary,
                              ),
                            ),
                          )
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
    return 'Все цели';
  }

  String _periodLabel(HistoryFilter filter) {
    final from = filter.from;
    final to = filter.to;
    if (from == null && to == null) return 'Весь период';
    if (from != null && to != null && from == to) {
      return MoneyFormatter.formatDeadlineRu(from);
    }
    final start = from == null ? '…' : MoneyFormatter.formatDeadlineRu(from);
    final end = to == null ? '…' : MoneyFormatter.formatDeadlineRu(to);
    return '$start – $end';
  }

  static List<_Row> _buildRows(List<HistoryEntry> entries) {
    final rows = <_Row>[];
    DateTime? currentDay;
    for (final entry in entries) {
      final local = entry.transaction.createdAt.toLocal();
      final day = DateTime(local.year, local.month, local.day);
      if (day != currentDay) {
        rows.add(_Row.day(day));
        currentDay = day;
      }
      rows.add(_Row.entry(entry));
    }
    return rows;
  }
}

class _Row {
  const _Row.day(DateTime this.day) : entry = null;
  const _Row.entry(HistoryEntry this.entry) : day = null;

  final DateTime? day;
  final HistoryEntry? entry;
}

class _GoalChoice {
  const _GoalChoice(this.goalId);
  final String? goalId;
}

class _Header extends StatelessWidget {
  const _Header({required this.subtitle});

  final String subtitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      const Text('История', style: NexusTypography.headlineMedium),
      const SizedBox(height: 2),
      Text(subtitle, style: NexusTypography.monoMeta),
    ],
  );
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    const border = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
      borderSide: BorderSide(color: NexusColors.hairline),
    );
    return TextField(
      key: const ValueKey<String>('history-search'),
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: NexusTypography.bodyMedium.copyWith(
        color: NexusColors.textPrimary,
      ),
      decoration: InputDecoration(
        hintText: 'Поиск по заметке или цели',
        hintStyle: NexusTypography.bodyMedium.copyWith(
          color: NexusColors.textMuted,
        ),
        prefixIcon: const Icon(
          Icons.search_rounded,
          size: 18,
          color: NexusColors.textSecondary,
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
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: NexusColors.textMuted,
                  ),
                ),
        ),
        filled: true,
        fillColor: NexusColors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: const BorderSide(color: NexusColors.primary, width: 1.2),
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
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: NexusColors.surface,
        borderRadius: NexusRadii.borderMd,
        border: Border.all(color: NexusColors.hairline),
      ),
      child: Row(
        children: <Widget>[
          for (final kind in HistoryKindFilter.values)
            Expanded(
              child: Semantics(
                selected: kind == selected,
                inMutuallyExclusiveGroup: true,
                button: true,
                child: InkWell(
                  key: ValueKey<String>('history-kind-${kind.name}'),
                  onTap: () => onSelected(kind),
                  borderRadius: NexusRadii.borderSm,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: kind == selected
                          ? NexusColors.surfaceHighlight
                          : Colors.transparent,
                      borderRadius: NexusRadii.borderSm,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _labels[kind]!,
                        maxLines: 1,
                        style: NexusTypography.bodySmall.copyWith(
                          color: kind == selected
                              ? NexusColors.textPrimary
                              : NexusColors.textSecondary,
                          fontWeight: kind == selected
                              ? FontWeight.w500
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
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
    required this.onClearPeriod,
    required this.onReset,
  });

  final String goalLabel;
  final String periodLabel;
  final bool hasGoal;
  final bool hasPeriod;
  final VoidCallback onGoal;
  final VoidCallback onPeriod;
  final VoidCallback onClearPeriod;
  final VoidCallback? onReset;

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
        if (onReset != null)
          TextButton(
            key: const ValueKey<String>('history-reset'),
            onPressed: onReset,
            style: TextButton.styleFrom(
              foregroundColor: NexusColors.textSecondary,
              minimumSize: const Size(48, 40),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('Сбросить'),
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
    final color = active ? NexusColors.textPrimary : NexusColors.textSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: NexusRadii.borderSm,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active ? NexusColors.surfaceHighlight : NexusColors.surface,
          borderRadius: NexusRadii.borderSm,
          border: Border.all(color: NexusColors.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NexusTypography.bodySmall.copyWith(color: color),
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
          ? const Icon(
              Icons.check_rounded,
              size: 18,
              color: NexusColors.primary,
            )
          : null,
    ),
    title: Text(
      label,
      style: NexusTypography.bodyMedium.copyWith(
        color: NexusColors.textPrimary,
      ),
    ),
    trailing: trailing == null
        ? null
        : Text(trailing!, style: NexusTypography.monoMeta),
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
        const Text('Изменение баланса', style: NexusTypography.sectionLabel),
        const SizedBox(height: NexusSpacing.xs),
        for (final currencyTotals in totals)
          _CurrencyTotals(totals: currencyTotals),
        if (single != null && single.months.length >= 2) ...[
          const SizedBox(height: NexusSpacing.xl),
          _MonthlyActivity(totals: single),
        ],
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
    final details =
        'внесено ${amount(totals.depositsMinor.toInt())} · '
        'снято ${amount(totals.withdrawalsMinor.toInt())} · '
        '${MoneyFormatter.formatTransactionCountRu(totals.count)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              signedAmount(totals.netMinor.toInt(), currency),
              style: NexusTypography.titleMedium.copyWith(
                fontSize: 22,
                fontFeatures: NexusTypography.tabularFeatures,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            details,
            style: NexusTypography.caption.copyWith(
              fontFeatures: NexusTypography.tabularFeatures,
            ),
          ),
        ],
      ),
    );
  }
}

/// The last six active months of one currency as thin paired bars.
class _MonthlyActivity extends StatelessWidget {
  const _MonthlyActivity({required this.totals});

  final CurrencyTotalsDto totals;

  @override
  Widget build(BuildContext context) {
    final months = totals.months.length > 6
        ? totals.months.sublist(totals.months.length - 6)
        : totals.months;
    var largest = 1;
    for (final month in months) {
      final deposits = month.depositsMinor.toInt();
      final withdrawals = month.withdrawalsMinor.toInt();
      if (deposits > largest) largest = deposits;
      if (withdrawals > largest) largest = withdrawals;
    }
    return Semantics(
      container: true,
      label: 'Активность по месяцам: зелёная полоса — внесено, серая — снято',
      child: Column(
        key: const ValueKey<String>('history-months'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text('По месяцам', style: NexusTypography.sectionLabel),
          const SizedBox(height: NexusSpacing.sm),
          for (final month in months.reversed)
            _MonthRow(
              month: month,
              largest: largest,
              currency: totals.currency,
            ),
        ],
      ),
    );
  }
}

class _MonthRow extends StatelessWidget {
  const _MonthRow({
    required this.month,
    required this.largest,
    required this.currency,
  });

  final MonthBucketDto month;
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
    final deposits = month.depositsMinor.toInt();
    final withdrawals = month.withdrawalsMinor.toInt();
    final label =
        '${_names[month.month % 100 - 1]} ${month.month ~/ 100 % 100}';
    // Bar lengths are layout only; amounts shown stay exact integers.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 52,
            child: Text(label, style: NexusTypography.monoMeta),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _Bar(fraction: deposits / largest, color: NexusColors.primary),
                const SizedBox(height: 3),
                _Bar(
                  fraction: withdrawals / largest,
                  color: NexusColors.textMuted,
                ),
              ],
            ),
          ),
          const SizedBox(width: NexusSpacing.md),
          SizedBox(
            width: 116,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                signedAmount(deposits - withdrawals, currency),
                style: NexusTypography.monoMeta.copyWith(
                  color: NexusColors.textPrimary,
                ),
              ),
            ),
          ),
        ],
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
    widthFactor: fraction == 0 ? 0.0 : fraction.clamp(0.02, 1.0),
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
  const _DayHeader(this.day);

  final DateTime day;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: NexusSpacing.lg, bottom: 4),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        header: true,
        child: Text(
          MoneyFormatter.formatDeadlineRu(day),
          style: NexusTypography.monoMeta,
        ),
      ),
    ),
  );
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
    final meta = <String>[entry.goalName, time];
    final origin = tx.isCrossCurrency
        ? '${entry.isDeposit ? 'из' : 'снято'} '
              '${MoneyFormatter.formatAmount(tx.originalAmountMinor!, tx.originalCurrency!)}'
        : null;
    final IconData glyph = entry.isReversal
        ? Icons.undo_rounded
        : entry.isDeposit
        ? Icons.south_west_rounded
        : Icons.north_east_rounded;
    final glyphColor = muted || entry.isReversal
        ? NexusColors.textMuted
        : entry.isDeposit
        ? NexusColors.primary
        : NexusColors.textSecondary;
    final signed = signedAmount(
      entry.isDeposit ? tx.amountMinor : -tx.amountMinor,
      tx.currency,
    );
    return Semantics(
      button: true,
      label:
          '${entry.typeLabel}, $signed, ${entry.goalName}'
          '${entry.isReversed ? ', отменено' : ''}',
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey<String>('history-entry-${tx.id}'),
        onTap: onTap,
        borderRadius: NexusRadii.borderSm,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: NexusColors.surface,
                  borderRadius: NexusRadii.borderSm,
                  border: Border.all(color: NexusColors.hairline),
                ),
                child: Icon(glyph, size: 16, color: glyphColor),
              ),
              const SizedBox(width: NexusSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            entry.typeLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: NexusTypography.bodyMedium.copyWith(
                              color: muted
                                  ? NexusColors.textSecondary
                                  : NexusColors.textPrimary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (entry.isReversed) ...[
                          const SizedBox(width: 6),
                          Text(
                            'отменено',
                            style: NexusTypography.monoMeta.copyWith(
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NexusTypography.caption,
                    ),
                    if (note != null && note.isNotEmpty)
                      Text(
                        note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NexusTypography.caption.copyWith(
                          color: NexusColors.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: NexusSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text(
                    signed,
                    style: NexusTypography.bodyMedium.copyWith(
                      color: muted
                          ? NexusColors.textMuted
                          : NexusColors.textPrimary,
                      fontFeatures: NexusTypography.tabularFeatures,
                      decoration: muted ? TextDecoration.lineThrough : null,
                      decorationColor: NexusColors.textMuted,
                    ),
                  ),
                  if (origin != null)
                    Text(
                      origin,
                      style: NexusTypography.caption.copyWith(
                        color: NexusColors.textMuted,
                        fontFeatures: NexusTypography.tabularFeatures,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory({required this.filtered, required this.onReset});

  final bool filtered;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: NexusSpacing.xl),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Text(
          filtered ? 'Ничего не найдено' : 'Операций пока нет',
          style: NexusTypography.titleMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: NexusSpacing.sm),
        Text(
          filtered ? 'Измените поиск или фильтры' : 'Пополнения и снятия появятся здесь после первой записи в копилку',
          style: NexusTypography.bodySmall,
          textAlign: TextAlign.center,
        ),
        if (filtered && onReset != null) ...[
          const SizedBox(height: NexusSpacing.lg),
          OutlinedButton(
            onPressed: onReset,
            style: OutlinedButton.styleFrom(
              foregroundColor: NexusColors.textPrimary,
              side: const BorderSide(color: NexusColors.hairline),
              minimumSize: const Size(0, 44),
            ),
            child: const Text('Сбросить фильтры'),
          ),
        ],
        const SizedBox(height: 96),
      ],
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
