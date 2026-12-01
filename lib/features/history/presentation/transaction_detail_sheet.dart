import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/features/history/presentation/history_screen.dart'
    show signedAmount;
import 'package:nexus_pig/features/history/state/history_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';

/// Shows every recorded detail of one ledger row. History is read-only here;
/// the only action appends a compensating entry through the ledger.
Future<void> showTransactionDetailSheet({
  required BuildContext context,
  required HistoryEntry entry,
  required HistoryController historyController,
  required GoalsController goalsController,
  required ValueChanged<String> onShowMessage,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    backgroundColor: context.nexusColors.elevatedSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _TransactionDetailSheet(
      initial: entry,
      historyController: historyController,
      goalsController: goalsController,
      onShowMessage: onShowMessage,
    ),
  );
}

class _TransactionDetailSheet extends StatefulWidget {
  const _TransactionDetailSheet({
    required this.initial,
    required this.historyController,
    required this.goalsController,
    required this.onShowMessage,
  });

  final HistoryEntry initial;
  final HistoryController historyController;
  final GoalsController goalsController;
  final ValueChanged<String> onShowMessage;

  @override
  State<_TransactionDetailSheet> createState() =>
      _TransactionDetailSheetState();
}

class _TransactionDetailSheetState extends State<_TransactionDetailSheet> {
  late HistoryEntry _entry = widget.initial;
  bool _reversing = false;
  String? _error;

  Future<void> _reverse() async {
    final tx = _entry.transaction;
    final amount = MoneyFormatter.formatAmount(tx.amountMinor, tx.currency);
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: context.nexusColors.elevatedSurface,
        title: Text(
          'Отменить операцию?',
          style: context.nexusType.headlineMedium,
        ),
        content: Text(
          'В журнал добавится обратная запись на $amount. '
          'Исходная операция останется в истории.',
          style: context.nexusType.bodyMedium,
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Не отменять'),
          ),
          TextButton(
            key: const ValueKey<String>('history-confirm-reverse'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Отменить операцию'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _reversing = true;
      _error = null;
    });
    try {
      await widget.goalsController.reverseTransaction(
        goalId: tx.goalId,
        targetTransactionId: tx.id,
        idempotencyKey: 'history-reverse:${tx.id}',
      );
      final updated = await widget.historyController.repository.findEntry(
        tx.id,
      );
      if (!mounted) return;
      setState(() {
        _reversing = false;
        if (updated != null) _entry = updated;
      });
      widget.onShowMessage('Операция отменена');
    } on GoalValidationException catch (error) {
      if (!mounted) return;
      setState(() {
        _reversing = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _reversing = false;
        _error = 'Не удалось отменить операцию';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = _entry;
    final tx = entry.transaction;
    final local = tx.createdAt.toLocal();
    final note = tx.note?.trim();
    final signed = signedAmount(
      entry.isDeposit ? tx.amountMinor : -tx.amountMinor,
      tx.currency,
    );
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(
          NexusSpacing.xl,
          NexusSpacing.md,
          NexusSpacing.xl,
          NexusSpacing.xxl,
        ),
        children: <Widget>[
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: context.nexusColors.textMuted.withValues(alpha: 0.45),
                borderRadius: NexusRadii.borderPill,
              ),
            ),
          ),
          const SizedBox(height: NexusSpacing.lg),
          Text(entry.typeLabel, style: context.nexusType.sectionLabel),
          const SizedBox(height: NexusSpacing.xs),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              signed,
              key: const ValueKey<String>('history-detail-amount'),
              style: context.nexusType.displayAmount.copyWith(
                fontSize: 34,
                color: entry.isReversed
                    ? context.nexusColors.textSecondary
                    : context.nexusColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: NexusSpacing.xs),
          Text(
            _statusLine(entry),
            style: context.nexusType.bodySmall.copyWith(
              color: entry.isReversed || entry.isReversal
                  ? context.nexusColors.textSecondary
                  : context.nexusColors.primary,
            ),
          ),
          if (tx.isCrossCurrency) ...[
            const SizedBox(height: NexusSpacing.xl),
            Text('Конвертация', style: context.nexusType.sectionLabel),
            const SizedBox(height: NexusSpacing.sm),
            _Detail(
              label: 'Исходная сумма',
              value: MoneyFormatter.formatAmount(
                tx.originalAmountMinor!,
                tx.originalCurrency!,
              ),
            ),
            _Detail(
              label: entry.isDeposit ? 'Зачислено в цель' : 'Списано с цели',
              value: MoneyFormatter.formatAmount(tx.amountMinor, tx.currency),
              emphasize: true,
            ),
            if (tx.rateDisplay != null)
              _Detail(
                label: 'Курс операции',
                value: tx.rateDisplay!,
                mono: true,
              ),
            if (tx.rateProvider != null)
              _Detail(label: 'Источник', value: tx.rateProvider!),
            if (tx.rateEffectiveAt != null)
              _Detail(
                label: 'Курс на дату',
                value: MoneyFormatter.formatDeadlineRu(
                  tx.rateEffectiveAt!.toLocal(),
                ),
              ),
            if (tx.rateRetrievedAt != null)
              _Detail(
                label: 'Курс получен',
                value: _dateTime(tx.rateRetrievedAt!.toLocal()),
              ),
            const SizedBox(height: NexusSpacing.xs),
            Text(
              'Исторический курс сохранён вместе с операцией',
              style: context.nexusType.caption.copyWith(
                color: context.nexusColors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: NexusSpacing.xl),
          Text('Операция', style: context.nexusType.sectionLabel),
          const SizedBox(height: NexusSpacing.sm),
          _Detail(
            label: 'Цель',
            value: entry.goalName,
            preferFullWidth: entry.goalName.length > 32,
          ),
          _Detail(
            label: 'Валюта цели',
            value: MoneyFormatter.currencyCode(entry.goalCurrency),
          ),
          _Detail(
            label: 'Дата и время',
            value: _dateTime(local, seconds: true),
          ),
          if (note != null && note.isNotEmpty)
            _Detail(
              label: 'Заметка',
              value: note,
              preferFullWidth: note.length > 32,
            ),
          if (entry.isReversal || entry.isReversed)
            TextButton(
              onPressed: () =>
                  _openRelated(tx.reversedTransactionId ?? entry.reversedById!),
              child: Text(
                entry.isReversal ? 'Исходная операция' : 'Запись об отмене',
              ),
            ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
                ? AnimationStyle.noAnimation
                : null,
            title: Text('Данные записи', style: context.nexusType.bodySmall),
            children: [
              _Detail(
                label: 'Время UTC',
                value: tx.createdAt.toUtc().toIso8601String(),
              ),
              _IdRow(id: tx.id),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: NexusSpacing.md),
            Text(
              _error!,
              style: context.nexusType.bodySmall.copyWith(
                color: context.nexusColors.error,
              ),
            ),
          ],
          if (entry.canBeReversed) ...[
            const SizedBox(height: NexusSpacing.xl),
            OutlinedButton(
              key: const ValueKey<String>('history-reverse'),
              onPressed: _reversing ? null : _reverse,
              style: OutlinedButton.styleFrom(
                foregroundColor: context.nexusColors.textPrimary,
                side: BorderSide(color: context.nexusColors.hairline),
                minimumSize: const Size(double.infinity, 48),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                ),
              ),
              child: _reversing
                  ? const Text('Отмена операции…')
                  : const Text('Отменить операцию'),
            ),
          ],
        ],
      ),
    );
  }

  static String _statusLine(HistoryEntry entry) {
    if (entry.isReversal) return 'Исправление ранее записанной операции';
    if (entry.isReversed) return 'Отменена обратной записью';
    return 'Учтена в балансе цели';
  }

  Future<void> _openRelated(String id) async {
    try {
      final related = await widget.historyController.repository.findEntry(id);
      if (!mounted) return;
      if (related == null) {
        widget.onShowMessage('Запись не найдена');
        return;
      }
      await showTransactionDetailSheet(
        context: context,
        entry: related,
        historyController: widget.historyController,
        goalsController: widget.goalsController,
        onShowMessage: widget.onShowMessage,
      );
    } catch (_) {
      if (mounted) widget.onShowMessage('Не удалось открыть запись');
    }
  }

  static String _dateTime(DateTime local, {bool seconds = false}) {
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    final time = '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
    final suffix = seconds ? ':${twoDigits(local.second)}' : '';
    return '${MoneyFormatter.formatDeadlineRu(local)}, $time$suffix';
  }
}

class _Detail extends StatelessWidget {
  const _Detail({
    required this.label,
    required this.value,
    this.emphasize = false,
    this.mono = false,
    this.preferFullWidth = false,
  });

  final String label;
  final String value;
  final bool emphasize;
  final bool mono;
  final bool preferFullWidth;

  @override
  Widget build(BuildContext context) {
    final labelText = Text(label, style: context.nexusType.bodySmall);
    final valueText = Text(
      value,
      textAlign: preferFullWidth ? TextAlign.start : TextAlign.end,
      style: (mono ? context.nexusType.monoMeta : context.nexusType.bodySmall)
          .copyWith(
            color: context.nexusColors.textPrimary,
            fontWeight: emphasize ? FontWeight.w600 : null,
            fontFeatures: NexusTypography.tabularFeatures,
          ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: preferFullWidth
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [labelText, const SizedBox(height: 4), valueText],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 2, child: labelText),
                const SizedBox(width: NexusSpacing.md),
                Expanded(flex: 3, child: valueText),
              ],
            ),
    );
  }
}

class _IdRow extends StatelessWidget {
  const _IdRow({required this.id});

  final String id;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: <Widget>[
      Flexible(child: Text('ID операции', style: context.nexusType.bodySmall)),
      const SizedBox(width: NexusSpacing.md),
      Expanded(
        child: SelectableText(
          id,
          textAlign: TextAlign.right,
          style: context.nexusType.monoMeta.copyWith(fontSize: 11),
        ),
      ),
      IconButton(
        tooltip: 'Скопировать ID',
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: id));
          if (context.mounted) {
            ScaffoldMessenger.maybeOf(context)
                ?.showSnackBar(const SnackBar(content: Text('ID скопирован')));
          }
        },
        icon: Icon(
          Icons.copy_rounded,
          size: 16,
          color: context.nexusColors.textSecondary,
        ),
      ),
    ],
  );
}
