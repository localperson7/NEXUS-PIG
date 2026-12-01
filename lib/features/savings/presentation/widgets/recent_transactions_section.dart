import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show TransactionKindDto;

/// Compact Stage 03 recent transactions preview for the active featured goal.
///
/// Displays up to 5 recent ledger entries inside a single graphite container
/// with subtle hairline dividers and auditable undo confirmation dialogs.
class RecentTransactionsSection extends StatelessWidget {
  const RecentTransactionsSection({
    super.key,
    required this.transactions,
    required this.isTransactionReversed,
    required this.onReverseTransaction,
    this.maxVisible = 5,
  });

  final List<SavingsTransaction> transactions;
  final bool Function(String transactionId) isTransactionReversed;
  final Future<void> Function(SavingsTransaction transaction)
  onReverseTransaction;
  final int maxVisible;

  Future<void> _confirmReverse(
    BuildContext context,
    SavingsTransaction tx,
  ) async {
    final amountText = MoneyFormatter.formatAmount(tx.amountMinor, tx.currency);
    final kindLabel = tx.kind == TransactionKindDto.deposit
        ? 'пополнение'
        : 'снятие';
    final String bodyText;
    if (tx.isCrossCurrency) {
      final originalText = MoneyFormatter.formatAmount(
        tx.originalAmountMinor!,
        tx.originalCurrency!,
      );
      final origin = tx.kind == TransactionKindDto.deposit
          ? 'из $originalText'
          : 'снято $originalText';
      bodyText =
          'Будет отменена зафиксированная сумма $amountText ($origin по историческому курсу), независимо от текущего курса.';
    } else {
      bodyText =
          'Будет добавлена компенсирующая запись для $kindLabel на $amountText. Исходная запись сохранится в истории для точности учёта.';
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: context.nexusColors.elevatedSurface,
          shape: RoundedRectangleBorder(
            borderRadius: NexusRadii.borderMd,
            side: BorderSide(color: context.nexusColors.hairline),
          ),
          title: Text(
            'Отменить операцию?',
            style: context.nexusType.headlineMedium,
          ),
          content: Text(bodyText, style: context.nexusType.bodyMedium),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(
                'Не отменять',
                style: TextStyle(color: context.nexusColors.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(
                'Отменить операцию',
                style: TextStyle(
                  color: context.nexusColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    await onReverseTransaction(tx);
  }

  @override
  Widget build(BuildContext context) {
    final visible = transactions.take(maxVisible).toList(growable: false);
    final countLabel = transactions.length >= 20
        ? '20+ записей'
        : MoneyFormatter.formatTransactionCountRu(transactions.length);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Flexible(
              child: Text(
                'Последние операции',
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
                child: Text(
                  countLabel,
                  style: context.nexusType.monoMeta,
                  maxLines: 1,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: NexusSpacing.sm),
        if (visible.isEmpty)
          Container(
            padding: const EdgeInsets.all(NexusSpacing.lg),
            decoration: BoxDecoration(
              color: context.nexusColors.surface,
              borderRadius: const BorderRadius.all(Radius.circular(14)),
              border: Border.all(color: context.nexusColors.hairline),
            ),
            child: Text(
              'Операций пока нет — пополните копилку, и запись появится здесь',
              style: context.nexusType.bodySmall,
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: context.nexusColors.surface,
              borderRadius: const BorderRadius.all(Radius.circular(14)),
              border: Border.all(color: context.nexusColors.hairline),
            ),
            child: Column(
              children: List<Widget>.generate(visible.length, (index) {
                final tx = visible[index];
                final reversed = isTransactionReversed(tx.id);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _TransactionRow(
                      transaction: tx,
                      isReversed: reversed,
                      onUndoTap: (!reversed && !tx.isReversal)
                          ? () => _confirmReverse(context, tx)
                          : null,
                    ),
                    if (index < visible.length - 1)
                      const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: NexusSpacing.lg,
                        ),
                        child: Divider(),
                      ),
                  ],
                );
              }),
            ),
          ),
      ],
    );
  }
}

class _TransactionRow extends StatelessWidget {
  const _TransactionRow({
    required this.transaction,
    required this.isReversed,
    this.onUndoTap,
  });

  final SavingsTransaction transaction;
  final bool isReversed;
  final VoidCallback? onUndoTap;

  @override
  Widget build(BuildContext context) {
    final isDeposit = transaction.kind == TransactionKindDto.deposit;
    final sign = isDeposit ? '+' : '−';
    final amountFormatted = MoneyFormatter.formatAmount(
      transaction.amountMinor,
      transaction.currency,
    );
    final dateText = MoneyFormatter.formatTransactionDateTimeRu(
      transaction.createdAt,
    );
    final note = transaction.note?.trim();
    final parts = <String>[dateText];
    if (transaction.isCrossCurrency) {
      final originalFormatted = MoneyFormatter.formatAmount(
        transaction.originalAmountMinor!,
        transaction.originalCurrency!,
      );
      parts.add(
        isDeposit ? 'из $originalFormatted' : 'снято $originalFormatted',
      );
      final provider = transaction.rateProvider?.trim();
      if (provider != null && provider.isNotEmpty) {
        parts.add(provider);
      }
    }
    if (note != null && note.isNotEmpty) {
      parts.add(note);
    }
    final secondaryText = parts.join(' · ');

    final Color glyphColor;
    if (isReversed) {
      glyphColor = context.nexusColors.textMuted;
    } else if (isDeposit) {
      glyphColor = context.nexusColors.primary;
    } else {
      glyphColor = context.nexusColors.error;
    }

    final amountColor = isReversed
        ? context.nexusColors.textMuted
        : context.nexusColors.textPrimary;

    final String? inlineTag = isReversed
        ? 'Отменено'
        : transaction.isReversal
        ? 'Исправление'
        : null;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        NexusSpacing.lg,
        NexusSpacing.md,
        onUndoTap != null ? NexusSpacing.xs : NexusSpacing.lg,
        NexusSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          // Leading direction glyph.
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.nexusColors.elevatedSurface,
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              border: Border.all(color: context.nexusColors.hairline),
            ),
            child: Text(
              sign,
              style: TextStyle(
                fontFamily: NexusTypography.monoFamily,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: glyphColor,
              ),
            ),
          ),
          const SizedBox(width: NexusSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Wrap(
                  spacing: NexusSpacing.sm,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      '$sign$amountFormatted',
                      style: context.nexusType.numericSmall.copyWith(
                        fontSize: 14,
                        color: amountColor,
                        decoration: isReversed
                            ? TextDecoration.lineThrough
                            : TextDecoration.none,
                        decorationColor: context.nexusColors.textMuted,
                      ),
                    ),
                    if (inlineTag != null)
                      Text(
                        inlineTag,
                        style: context.nexusType.monoMeta.copyWith(
                          fontSize: 11,
                          color: context.nexusColors.textMuted,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  secondaryText,
                  style: context.nexusType.caption.copyWith(
                    fontSize: 12,
                    color: context.nexusColors.textMuted,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (onUndoTap != null)
            SizedBox(
              width: 48,
              height: 48,
              child: IconButton(
                tooltip: 'Отменить операцию',
                onPressed: onUndoTap,
                icon: Icon(
                  Icons.undo_rounded,
                  size: 18,
                  color: context.nexusColors.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
