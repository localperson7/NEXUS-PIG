import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

int _dayNumber(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

class SavingsTrajectory extends StatefulWidget {
  const SavingsTrajectory({
    super.key,
    required this.progress,
    required this.today,
    required this.deadline,
    required this.currency,
  });

  final PlannerProgressDto progress;
  final DateTime today;
  final DateTime deadline;
  final CurrencyDto currency;

  @override
  State<SavingsTrajectory> createState() => _SavingsTrajectoryState();
}

class _SavingsTrajectoryState extends State<SavingsTrajectory> {
  int? _selected;

  @override
  Widget build(BuildContext context) {
    final today = plannerDateCode(widget.today);
    final deadline = plannerDateCode(widget.deadline);
    final progress = widget.progress;
    final planned = {
      for (final point in progress.planned) point.date: point.amountMinor.toInt(),
    };
    final actual = {
      for (final point in progress.actual) point.date: point.amountMinor.toInt(),
    };
    final dates = {today, deadline, ...planned.keys, ...actual.keys}.toList()
      ..sort();
    final selected = dates.indexOf(_selected ?? today);
    final index = selected == -1 ? dates.indexOf(today) : selected;
    final focus = dates[index];
    final planAtFocus = focus == today
        ? progress.plannedMinor.toInt()
        : planned[focus];
    final actualAtFocus = focus == today
        ? progress.actualMinor.toInt()
        : actual[focus];
    final scale = _TimeScale(first: dates.first, last: dates.last);
    String? formatAmount(int? amount) => amount == null
        ? null
        : MoneyFormatter.formatAmount(amount, widget.currency);
    return Column(
      key: const ValueKey('planner-trajectory'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 20,
          runSpacing: 6,
          children: [
            _LegendItem(
              'По плану',
              color: context.nexusColors.textSecondary,
              dashed: true,
            ),
            _LegendItem('По операциям', color: context.nexusColors.primary),
          ],
        ),
        const SizedBox(height: 8),
        Semantics(
          label: 'Траектория накоплений. Пунктиром показан план, сплошной линией — баланс по операциям. Выберите точку на графике или стрелками под ним.',
          child: LayoutBuilder(
            builder: (context, constraints) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) {
                final width = constraints.maxWidth;
                final fraction =
                    ((details.localPosition.dx - _plotInset) /
                            math.max(1, width - _plotInset * 2))
                        .clamp(0.0, 1.0);
                final nearest = dates.reduce(
                  (a, b) =>
                      (scale.fraction(a) - fraction).abs() <=
                          (scale.fraction(b) - fraction).abs()
                      ? a
                      : b,
                );
                setState(() => _selected = nearest);
              },
              child: RepaintBoundary(
                child: CustomPaint(
                  size: const Size(double.infinity, 132),
                  painter: _TrajectoryPainter(
                    colors: context.nexusColors,
                    planned: progress.planned,
                    actual: progress.actual,
                    today: today,
                    deadline: deadline,
                    focus: focus,
                    planAtFocus: planAtFocus,
                    actualAtFocus: actualAtFocus,
                    scale: scale,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _DateMarker('Сегодня', widget.today)),
            const SizedBox(width: 8),
            Expanded(
              child: _DateMarker(
                'Срок плана',
                widget.deadline,
                alignRight: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            IconButton(
              tooltip: 'Предыдущая точка графика',
              icon: const Icon(Icons.chevron_left_rounded, size: 20),
              onPressed: index == 0
                  ? null
                  : () => setState(() => _selected = dates[index - 1]),
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            ),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Column(
                  children: [
                    Text(
                      'На ${MoneyFormatter.formatDeadlineRu(plannerDateFromCode(focus))}',
                      textAlign: TextAlign.center,
                      style: context.nexusType.numericSmall,
                    ),
                    if (formatAmount(planAtFocus) case final value?)
                      _PointValue('План', value),
                    if (formatAmount(actualAtFocus) case final value?)
                      _PointValue('Факт', value),
                    if (actualAtFocus == null && planAtFocus == null)
                      Text(
                        'На эту дату нет точки графика',
                        textAlign: TextAlign.center,
                        style: context.nexusType.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Следующая точка графика',
              icon: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: index == dates.length - 1
                  ? null
                  : () => setState(() => _selected = dates[index + 1]),
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            ),
          ],
        ),
      ],
    );
  }
}

class _PointValue extends StatelessWidget {
  const _PointValue(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Text(
    '$label · $value',
    textAlign: TextAlign.center,
    style: context.nexusType.bodySmall,
  );
}

class _LegendItem extends StatelessWidget {
  const _LegendItem(this.label, {required this.color, this.dashed = false});

  final String label;
  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (dashed) ...[
        Container(width: 6, height: 2, color: color),
        const SizedBox(width: 4),
        Container(width: 6, height: 2, color: color),
      ] else
        Container(width: 16, height: 2, color: color),
      const SizedBox(width: 8),
      Text(label, style: context.nexusType.bodySmall),
    ],
  );
}

class _DateMarker extends StatelessWidget {
  const _DateMarker(this.label, this.date, {this.alignRight = false});

  final String label;
  final DateTime date;
  final bool alignRight;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: alignRight
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start,
    children: [
      Text(label, style: context.nexusType.bodySmall),
      Text(
        MoneyFormatter.formatDeadlineRu(date),
        style: context.nexusType.numericSmall,
      ),
    ],
  );
}

const _plotInset = 8.0;

class _TimeScale {
  _TimeScale({required int first, required int last})
    : startDay = _dayNumber(plannerDateFromCode(first)),
      endDay = _dayNumber(plannerDateFromCode(last));

  final int startDay;
  final int endDay;

  double fraction(int date) => endDay == startDay
      ? 0.5
      : (_dayNumber(plannerDateFromCode(date)) - startDay) /
            (endDay - startDay);
}

class _TrajectoryPainter extends CustomPainter {
  const _TrajectoryPainter({
    required this.colors,
    required this.planned,
    required this.actual,
    required this.today,
    required this.deadline,
    required this.focus,
    required this.planAtFocus,
    required this.actualAtFocus,
    required this.scale,
  });

  final NexusColors colors;
  final List<PlannerPointDto> planned;
  final List<PlannerPointDto> actual;
  final int today;
  final int deadline;
  final int focus;
  final int? planAtFocus;
  final int? actualAtFocus;
  final _TimeScale scale;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTRB(
      _plotInset,
      _plotInset,
      size.width - _plotInset,
      size.height - _plotInset,
    );
    final maxAmount = [
      for (final point in planned) point.amountMinor.toInt(),
      for (final point in actual) point.amountMinor.toInt(),
      1,
    ].reduce(math.max);
    double x(int date) => plot.left + scale.fraction(date) * plot.width;
    double y(int amount) =>
        plot.bottom - (amount / maxAmount).clamp(0.0, 1.0) * plot.height;
    Offset offset(PlannerPointDto point) =>
        Offset(x(point.date), y(point.amountMinor.toInt()));
    final guide = Paint()..color = colors.hairline;
    for (var step = 0; step < 3; step++) {
      final ordinate = plot.top + step * plot.height / 2;
      canvas.drawLine(
        Offset(plot.left, ordinate),
        Offset(plot.right, ordinate),
        guide,
      );
    }
    final todayX = x(today);
    final deadlineX = x(deadline);
    final neutral = Paint()
      ..color = colors.textSecondary.withValues(alpha: 0.55);
    _drawDashes(
      canvas,
      Path()
        ..moveTo(deadlineX, plot.top)
        ..lineTo(deadlineX, plot.bottom),
      neutral,
    );
    canvas.drawLine(
      Offset(todayX, plot.top),
      Offset(todayX, plot.bottom),
      neutral,
    );
    if (focus != today && focus != deadline) {
      final focusX = x(focus);
      canvas.drawLine(
        Offset(focusX, plot.top),
        Offset(focusX, plot.bottom),
        guide,
      );
    }
    final planBrush = Paint()
      ..color = colors.textSecondary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final actualBrush = Paint()
      ..color = colors.primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    _drawDashes(canvas, _stepPath(planned.map(offset)), planBrush);
    final actualPath = _stepPath(actual.map(offset));
    if (actual.isNotEmpty && actual.last.date < today) {
      actualPath.lineTo(todayX, y(actual.last.amountMinor.toInt()));
    }
    canvas.drawPath(actualPath, actualBrush);
    if (planAtFocus case final amount?) {
      canvas.drawCircle(
        Offset(x(focus), y(amount)),
        4,
        Paint()..color = colors.textSecondary,
      );
    }
    if (actualAtFocus case final amount?) {
      canvas.drawCircle(
        Offset(x(focus), y(amount)),
        3,
        Paint()..color = colors.primary,
      );
    }
  }

  Path _stepPath(Iterable<Offset> points) {
    final path = Path();
    Offset? previous;
    for (final point in points) {
      if (previous == null) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, previous.dy);
        path.lineTo(point.dx, point.dy);
      }
      previous = point;
    }
    return path;
  }

  void _drawDashes(Canvas canvas, Path path, Paint brush) {
    for (final metric in path.computeMetrics()) {
      for (double start = 0; start < metric.length; start += 9) {
        canvas.drawPath(
          metric.extractPath(start, math.min(start + 5, metric.length)),
          brush,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrajectoryPainter oldDelegate) =>
      oldDelegate.colors != colors ||
      oldDelegate.planned != planned ||
      oldDelegate.actual != actual ||
      oldDelegate.today != today ||
      oldDelegate.deadline != deadline ||
      oldDelegate.focus != focus ||
      oldDelegate.planAtFocus != planAtFocus ||
      oldDelegate.actualAtFocus != actualAtFocus;
}
