import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Smoothly animates an integer minor-unit monetary amount using tabular
/// figures, jumping immediately when reduced motion is enabled.
class AnimatedAmountText extends StatefulWidget {
  const AnimatedAmountText({
    super.key,
    required this.minorUnits,
    required this.currency,
    required this.style,
    this.prefix = '',
  });

  final int minorUnits;
  final CurrencyDto currency;
  final TextStyle style;
  final String prefix;

  @override
  State<AnimatedAmountText> createState() => _AnimatedAmountTextState();
}

class _AnimatedAmountTextState extends State<AnimatedAmountText> {
  late int _previousMinorUnits;

  @override
  void initState() {
    super.initState();
    _previousMinorUnits = widget.minorUnits;
  }

  @override
  void didUpdateWidget(covariant AnimatedAmountText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currency != widget.currency) {
      _previousMinorUnits = widget.minorUnits;
    } else if (oldWidget.minorUnits != widget.minorUnits) {
      _previousMinorUnits = oldWidget.minorUnits;
    }
  }

  @override
  Widget build(BuildContext context) {
    final duration = NexusMotion.resolveDecorative(
      context,
      const Duration(milliseconds: 420),
    );

    if (duration == Duration.zero) {
      return Text(
        '${widget.prefix}${MoneyFormatter.formatNumberOnly(widget.minorUnits, widget.currency)}',
        style: widget.style,
        maxLines: 1,
      );
    }

    return TweenAnimationBuilder<int>(
      tween: IntTween(begin: _previousMinorUnits, end: widget.minorUnits),
      duration: duration,
      curve: NexusMotion.curve,
      builder: (context, animatedMinor, _) {
        return Text(
          '${widget.prefix}${MoneyFormatter.formatNumberOnly(animatedMinor, widget.currency)}',
          style: widget.style,
          maxLines: 1,
        );
      },
    );
  }
}
