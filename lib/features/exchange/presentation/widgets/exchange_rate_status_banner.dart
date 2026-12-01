import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Calm, restrained inline exchange-rate status bar shown when the user views
/// a goal in a display currency different from its native accounting currency.
class ExchangeRateStatusBanner extends StatelessWidget {
  const ExchangeRateStatusBanner({
    super.key,
    required this.goalCurrency,
    required this.displayCurrency,
    required this.snapshot,
    required this.freshness,
    required this.isRefreshing,
    required this.onRefresh,
    required this.onResetToNative,
    this.lastError,
  });

  final CurrencyDto goalCurrency;
  final CurrencyDto displayCurrency;
  final ExchangeRateSnapshot? snapshot;
  final RateFreshness freshness;
  final bool isRefreshing;
  final VoidCallback onRefresh;
  final VoidCallback onResetToNative;
  final String? lastError;

  @override
  Widget build(BuildContext context) {
    final goalCode = MoneyFormatter.currencyCode(goalCurrency);
    final displayCode = MoneyFormatter.currencyCode(displayCurrency);

    if (snapshot == null) {
      return Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(NexusSpacing.md),
          decoration: BoxDecoration(
            color: context.nexusColors.surface,
            borderRadius: const BorderRadius.all(Radius.circular(12)),
            border: Border.all(color: context.nexusColors.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Курс $goalCode → $displayCode недоступен',
                style: context.nexusType.numericSmall.copyWith(
                  color: context.nexusColors.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                lastError ?? 'Нет подключения и сохранённого кэша',
                style: context.nexusType.caption.copyWith(
                  fontSize: 12,
                  color: context.nexusColors.textSecondary,
                ),
              ),
              const SizedBox(height: NexusSpacing.sm),
              Wrap(
                spacing: NexusSpacing.sm,
                runSpacing: NexusSpacing.xs,
                children: <Widget>[
                  ExchangeRateActionButton(
                    label: isRefreshing ? 'Обновление...' : 'Повторить',
                    onTap: isRefreshing ? null : onRefresh,
                    isEmphasized: true,
                  ),
                  ExchangeRateActionButton(
                    label: 'Показать в $goalCode',
                    onTap: onResetToNative,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final rate = snapshot!;
    final freshnessText = _freshnessLabel(freshness);
    final effectiveText = MoneyFormatter.formatDeadlineRu(rate.effectiveAt);
    final freshnessColor = freshness == RateFreshness.stale
        ? context.nexusColors.warning
        : freshness == RateFreshness.fresh
        ? context.nexusColors.primary
        : context.nexusColors.textSecondary;

    return Container(
      padding: const EdgeInsets.fromLTRB(
        NexusSpacing.md,
        6,
        NexusSpacing.xs,
        6,
      ),
      decoration: BoxDecoration(
        color: context.nexusColors.surface,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        border: Border.all(color: context.nexusColors.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      rate.rateDisplay,
                      style: context.nexusType.monoMeta.copyWith(
                        color: context.nexusColors.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      freshnessText,
                      style: context.nexusType.monoMeta.copyWith(
                        fontSize: 11,
                        color: freshnessColor,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${rate.providerLabel} · $effectiveText · Учёт в $goalCode',
                  style: context.nexusType.caption.copyWith(
                    fontSize: 11,
                    color: context.nexusColors.textMuted,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          SizedBox(
            width: 48,
            height: 48,
            child: IconButton(
              tooltip: 'Обновить курс',
              onPressed: isRefreshing ? null : onRefresh,
              icon: isRefreshing
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: context.nexusColors.textSecondary,
                      ),
                    )
                  : Icon(
                      Icons.refresh_rounded,
                      size: 18,
                      color: context.nexusColors.textSecondary,
                    ),
            ),
          ),
        ],
      ),
    );
  }

  static String _freshnessLabel(RateFreshness freshness) {
    switch (freshness) {
      case RateFreshness.fresh:
        return 'Актуально';
      case RateFreshness.cached:
        return 'Кэш';
      case RateFreshness.stale:
        return 'Устарел';
      case RateFreshness.unavailable:
        return 'Недоступно';
    }
  }
}

/// Text action with a compact surface and a full-size hit area.
class ExchangeRateActionButton extends StatelessWidget {
  const ExchangeRateActionButton({
    super.key,
    required this.label,
    required this.onTap,
    this.isEmphasized = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool isEmphasized;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.all(Radius.circular(8)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Align(
          widthFactor: 1,
          heightFactor: 1,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: isEmphasized
                  ? context.nexusColors.surfaceHighlight
                  : context.nexusColors.background,
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              border: Border.all(color: context.nexusColors.hairline),
            ),
            child: Text(
              label,
              style: context.nexusType.caption.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: onTap == null
                    ? context.nexusColors.textMuted
                    : context.nexusColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
