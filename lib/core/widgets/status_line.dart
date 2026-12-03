import 'package:material_ui/material_ui.dart';

/// A one-line status such as `Цель 1 000 UZS · до 25 июн 2027`.
///
/// While the whole line fits at [minScale] or larger it stays a single [Text],
/// scaled down slightly if needed, as before. Larger amounts or large text
/// scaling move each `·` part to its own line at full size instead of
/// shrinking everything; a part is only scaled down when it alone is still
/// wider than the available space.
class StatusLine extends StatelessWidget {
  const StatusLine(this.parts, {super.key, required this.style});

  static const String separator = ' · ';

  /// Smallest shrink of a single line before it is split.
  static const double minScale = 0.85;

  final List<String> parts;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final text = parts.join(separator);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (parts.length <= 1 || _fits(context, text, constraints.maxWidth)) {
          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(text, style: style, maxLines: 1),
          );
        }
        return Semantics(
          label: text,
          excludeSemantics: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final part in parts)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(part, style: style, maxLines: 1),
                ),
            ],
          ),
        );
      },
    );
  }

  bool _fits(BuildContext context, String text, double maxWidth) {
    if (!maxWidth.isFinite) return true;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final fits = painter.width * minScale <= maxWidth;
    painter.dispose();
    return fits;
  }
}
