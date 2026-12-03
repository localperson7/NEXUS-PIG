import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/widgets/status_line.dart';

Widget _host(double width, {double scale = 1}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: const StatusLine(<String>[
            'Цель 4 000 000 000.00 RUB',
            'до 25 июн 2027',
          ], style: TextStyle(fontSize: 13)),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('a line that fits stays one unchanged text', (tester) async {
    await tester.pumpWidget(_host(1000));
    expect(
      find.text('Цель 4 000 000 000.00 RUB · до 25 июн 2027'),
      findsOneWidget,
    );
  });

  testWidgets('a line slightly too wide shrinks a little, as before', (
    tester,
  ) async {
    const joined = 'Цель 4 000 000 000.00 RUB · до 25 июн 2027';
    await tester.pumpWidget(_host(1000));
    final natural = tester.getSize(find.text(joined)).width;
    await tester.pumpWidget(_host(natural * 0.9));
    await tester.pump();
    expect(find.text(joined), findsOneWidget);
  });

  testWidgets('a long line splits at the separator without shrinking', (
    tester,
  ) async {
    await tester.pumpWidget(_host(240, scale: 1.5));
    expect(find.text('Цель 4 000 000 000.00 RUB'), findsOneWidget);
    expect(find.text('до 25 июн 2027'), findsOneWidget);
    final fitted = tester.widget<FittedBox>(
      find.ancestor(
        of: find.text('до 25 июн 2027'),
        matching: find.byType(FittedBox),
      ),
    );
    expect(fitted.fit, BoxFit.scaleDown);
    final size = tester.getSize(find.text('до 25 июн 2027'));
    expect(size.height, greaterThanOrEqualTo(13 * 1.5));
    expect(
      find.bySemanticsLabel('Цель 4 000 000 000.00 RUB · до 25 июн 2027'),
      findsOneWidget,
    );
  });
}
