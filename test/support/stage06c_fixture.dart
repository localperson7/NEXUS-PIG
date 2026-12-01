import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/features/celebration/presentation/goal_celebration.dart';
import 'package:nexus_pig/features/exchange/presentation/widgets/display_currency_selector.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';

import 'history_app_fixture.dart';

Finder stageKey(String key) => find.byKey(ValueKey(key));

Finder stageNav(String label) => find.descendant(
  of: find.byType(NexusBottomNavBar),
  matching: find.text(label),
);

Finder get celebration => find.byType(GoalCelebration);

Future<void> openGoalStudio(
  WidgetTester tester,
  String name,
  String target,
) async {
  await tapAndSettle(tester, find.text('Создать цель'));
  final fields = find.descendant(
    of: find.byType(GoalStudioScreen),
    matching: find.byType(TextFormField),
  );
  await tester.enterText(fields.at(0), name);
  await tester.enterText(fields.at(1), target);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  final scroll = find
      .descendant(
        of: find.byType(GoalStudioScreen),
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(
    stageKey('goal-future-me'),
    185,
    scrollable: scroll,
  );
  await tester.pumpAndSettle();
}

Future<void> prepareDeposit(
  WidgetTester tester,
  String amount, {
  bool usd = false,
}) async {
  await tapAndSettle(tester, find.text('Добавить деньги'));
  if (usd) {
    await tapAndSettle(
      tester,
      find.descendant(
        of: find.byType(DisplayCurrencySelector).last,
        matching: find.text('USD'),
      ),
    );
  }
  await tester.enterText(find.byType(TextFormField).first, amount);
  await tester.pumpAndSettle();
  final commit = find.widgetWithText(
    FilledButton,
    usd ? 'Подтвердить и пополнить' : 'Пополнить',
  );
  await tester.ensureVisible(commit);
  await tester.pumpAndSettle();
  await tester.tap(commit);
}

Future<void> waitForCelebrationStart(WidgetTester tester) async {
  for (var i = 0; i < 100 && celebration.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(celebration, findsOneWidget);
}
