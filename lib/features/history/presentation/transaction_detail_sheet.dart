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
    backgroundColor: NexusColors.elevatedSurface,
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
      builder: (dialogContext) => AlertDialog(
        backgroundColor: NexusColors.elevatedSurface,
        title: const Text(
          'Отменить операцию?',
          style: NexusTypography.headlineMedium,
        ),
        content: Text(
          'В журнал добавится обратная запись на $amount. '
          'Исходная операция останется в истории.',
          style: NexusTypography.bodyMedium,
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
                color: NexusColors.textMuted.withValues(alpha: 0.45),
                borderRadius: NexusRadii.borderPill,
              ),
            ),
          ),
          const SizedBox(height: NexusSpacing.lg),
          Text(entry.typeLabel, style: NexusTypography.sectionLabel),
          const SizedBox(height: NexusSpacing.xs),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              signed,
              key: const ValueKey<String>('history-detail-amount'),
              style: NexusTypography.displayAmount.copyWith(
                fontSize: 34,
                color: entry.isReversed
                    ? NexusColors.textSecondary
                    : NexusColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: NexusSpacing.xs),
          Text(
            _statusLine(entry),
            style: NexusTypography.bodySmall.copyWith(
              color: entry.isReversed || entry.isReversal
                  ? NexusColors.textSecondary
                  : NexusColors.primary,
            ),
          ),
          if (tx.isCrossCurrency) ...[
            const SizedBox(height: NexusSpacing.xl),
            const Text('Конвертация', style: NexusTypography.sectionLabel),
            const SizedBox(height: NexusSpacing.sm),
            _Detail(
              label: entry.isDeposit ? 'Внесено' : 'Снято',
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
              _Detail(label: 'Курс', value: tx.rateDisplay!, mono: true),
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
              'Сумма зафиксирована по курсу на момент операции '
              'и не пересчитывается',
              style: NexusTypography.caption.copyWith(
                color: NexusColors.textMuted,
              ),
            ),
          ],
          const SizedBox(height: NexusSpacing.xl),
          const Text('Операция', style: NexusTypography.sectionLabel),
          const SizedBox(height: NexusSpacing.sm),
          _Detail(label: 'Цель', value: entry.goalName),
          _Detail(
            label: 'Валюта цели',
            value: MoneyFormatter.currencyCode(entry.goalCurrency),
          ),
          _Detail(label: 'Дата и время', value: _dateTime(local)),
          if (note != null && note.isNotEmpty)
            _Detail(label: 'Заметка', value: note),
          if (entry.isReversal)
            _Detail(
              label: 'Отменяет',
              value: _shortId(tx.reversedTransactionId!),
              mono: true,
            ),
          if (entry.isReversed)
            _Detail(
              label: 'Отменена записью',
              value: _shortId(entry.reversedById!),
              mono: true,
            ),
          _IdRow(id: tx.id),
          if (_error != null) ...[
            const SizedBox(height: NexusSpacing.md),
            Text(
              _error!,
              style: NexusTypography.bodySmall.copyWith(
                color: NexusColors.error,
              ),
            ),
          ],
          if (entry.canBeReversed) ...[
            const SizedBox(height: NexusSpacing.xl),
            OutlinedButton(
              key: const ValueKey<String>('history-reverse'),
              onPressed: _reversing ? null : _reverse,
              style: OutlinedButton.styleFrom(
                foregroundColor: NexusColors.textPrimary,
                side: const BorderSide(color: NexusColors.hairline),
                minimumSize: const Size(double.infinity, 48),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                ),
              ),
              child: _reversing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Отменить операцию'),
            ),
            const SizedBox(height: NexusSpacing.xs),
            Text(
              'Добавит обратную запись. Историю изменить нельзя',
              textAlign: TextAlign.center,
              style: NexusTypography.caption.copyWith(
                color: NexusColors.textMuted,
              ),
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

  static String _shortId(String id) => id.length > 8 ? id.substring(0, 8) : id;

  static String _dateTime(DateTime local) {
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${MoneyFormatter.formatDeadlineRu(local)}, $hh:$mm';
  }
}

class _Detail extends StatelessWidget {
  const _Detail({
    required this.label,
    required this.value,
    this.emphasize = false,
    this.mono = false,
  });

  final String label;
  final String value;
  final bool emphasize;
  final bool mono;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 132,
          child: Text(label, style: NexusTypography.bodySmall),
        ),
        const SizedBox(width: NexusSpacing.md),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: (mono ? NexusTypography.monoMeta : NexusTypography.bodySmall)
                .copyWith(
                  color: NexusColors.textPrimary,
                  fontWeight: emphasize ? FontWeight.w600 : null,
                  fontFeatures: NexusTypography.tabularFeatures,
                ),
          ),
        ),
      ],
    ),
  );
}

class _IdRow extends StatelessWidget {
  const _IdRow({required this.id});

  final String id;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: <Widget>[
      const SizedBox(
        width: 132,
        child: Text('ID операции', style: NexusTypography.bodySmall),
      ),
      const SizedBox(width: NexusSpacing.md),
      Expanded(
        child: SelectableText(
          id,
          textAlign: TextAlign.right,
          style: NexusTypography.monoMeta.copyWith(fontSize: 11),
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
        icon: const Icon(
          Icons.copy_rounded,
          size: 16,
          color: NexusColors.textSecondary,
        ),
      ),
    ],
  );
}
