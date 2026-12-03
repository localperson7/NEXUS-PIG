import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/preferences/app_preferences.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// The existing compact currency capsule, filtered by visible currency preferences.
///
/// The 36dp capsule is visually centered within 48dp touch targets.
class DisplayCurrencySelector extends StatelessWidget {
  const DisplayCurrencySelector({
    super.key,
    required this.selectedCurrency,
    required this.goalCurrency,
    required this.onSelected,
    this.enabled = true,
    this.includeGoalCurrency = false,
  });

  final CurrencyDto selectedCurrency;
  final CurrencyDto goalCurrency;
  final ValueChanged<CurrencyDto> onSelected;
  final bool enabled;

  /// Keep same-currency operations available for an existing hidden goal.
  final bool includeGoalCurrency;

  @override
  Widget build(BuildContext context) {
    final visible = AppPreferences.of(context).visibleCurrencies;
    final currencies = CurrencyDto.values.where(
      (currency) =>
          visible.contains(currency) ||
          (includeGoalCurrency && currency == goalCurrency),
    );
    final duration = NexusMotion.resolve(
      context,
      const Duration(milliseconds: 180),
    );

    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          top: 6,
          bottom: 6,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: context.nexusColors.surface,
              borderRadius: const BorderRadius.all(Radius.circular(9)),
              border: Border.all(color: context.nexusColors.hairline),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Material(
            type: MaterialType.transparency,
            child: Wrap(
              alignment: WrapAlignment.center,
              children: currencies.map((currency) {
                final code = MoneyFormatter.currencyCode(currency);
                final isSelected = currency == selectedCurrency;
                final isConvertedActive =
                    isSelected && currency != goalCurrency;

                return Semantics(
                  button: true,
                  selected: isSelected,
                  label: isConvertedActive
                      ? 'Отображать в $code (пересчёт)'
                      : includeGoalCurrency && !visible.contains(currency)
                      ? '$code (валюта цели)'
                      : 'Отображать в $code',
                  child: InkWell(
                    onTap: enabled ? () => onSelected(currency) : null,
                    borderRadius: const BorderRadius.all(Radius.circular(7)),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      child: Align(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: AnimatedContainer(
                          duration: duration,
                          curve: NexusMotion.curve,
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 30,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? context.nexusColors.surfaceHighlight
                                : Colors.transparent,
                            borderRadius: const BorderRadius.all(
                              Radius.circular(7),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              if (isConvertedActive) ...<Widget>[
                                Container(
                                  width: 4,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: context.nexusColors.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 4),
                              ],
                              Text(
                                code,
                                style: context.nexusType.monoMeta.copyWith(
                                  fontSize: 11,
                                  fontWeight: isSelected
                                      ? FontWeight.w500
                                      : FontWeight.w400,
                                  color: isSelected
                                      ? context.nexusColors.textPrimary
                                      : context.nexusColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}

/// Keeps the approved label/capsule row when they fit and stacks the same
/// controls for narrow surfaces or accessibility text sizes.
class CurrencySelectorLine extends StatelessWidget {
  const CurrencySelectorLine({
    super.key,
    required this.label,
    required this.selector,
  });

  final Widget label;
  final Widget selector;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final visible = AppPreferences.of(context).visibleCurrencies;
      final largeText = MediaQuery.textScalerOf(context).scale(11) > 14;
      if (largeText || (visible.length > 3 && bounds.maxWidth < 316)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label,
            const SizedBox(height: NexusSpacing.xs),
            Align(alignment: Alignment.centerRight, child: selector),
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: label),
          const SizedBox(width: NexusSpacing.sm),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: bounds.maxWidth * 0.8),
            child: selector,
          ),
        ],
      );
    },
  );
}
