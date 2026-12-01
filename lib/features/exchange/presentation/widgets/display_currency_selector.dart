import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Compact 3-segment display currency selector (`UZS` / `USD` / `EUR`).
///
/// The 36dp capsule is visually centered within 48dp touch targets.
class DisplayCurrencySelector extends StatelessWidget {
  const DisplayCurrencySelector({
    super.key,
    required this.selectedCurrency,
    required this.goalCurrency,
    required this.onSelected,
    this.enabled = true,
  });

  final CurrencyDto selectedCurrency;
  final CurrencyDto goalCurrency;
  final ValueChanged<CurrencyDto> onSelected;
  final bool enabled;

  static const List<CurrencyDto> _currencies = <CurrencyDto>[
    CurrencyDto.uzs,
    CurrencyDto.usd,
    CurrencyDto.eur,
  ];

  @override
  Widget build(BuildContext context) {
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
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: _currencies.map((currency) {
                final code = MoneyFormatter.currencyCode(currency);
                final isSelected = currency == selectedCurrency;
                final isConvertedActive =
                    isSelected && currency != goalCurrency;

                return Semantics(
                  button: true,
                  selected: isSelected,
                  label: isConvertedActive
                      ? 'Отображать в $code (пересчёт)'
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
