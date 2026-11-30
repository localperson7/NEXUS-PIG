import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/planner/presentation/savings_planner_screen.dart';
import 'package:nexus_pig/features/planner/state/savings_planner_controller.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';

class _TestApp {
  _TestApp(this.directory);

  final Directory directory;
  DateTime now = DateTime(2026, 4, 6, 12);
  late GoalsDatabase database;
  late GoalsController goals;
  late SqliteSavingsPlanRepository plans;

  Future<void> open() async {
    database = await GoalsDatabase.open(
      customPath: '${directory.path}/planner.db',
    );
    plans = SqliteSavingsPlanRepository(database);
    goals = GoalsController(
      repository: SqliteGoalsRepository(database),
      transactionsRepository: SqliteTransactionsRepository(database),
      imageStore: LocalGoalImageStore(baseDirectory: directory),
      engine: const RustSavingsEngine(),
      clock: () => now,
    );
    await goals.load();
  }

  Future<void> close() async {
    goals.dispose();
    await database.close();
  }

  Future<void> mount(WidgetTester tester, {int initialTab = 0}) async {
    await tester.pumpWidget(
      NexusPigApp(
        controller: goals,
        plannerRepository: plans,
        plannerClock: () => now,
        initialTabIndex: initialTab,
      ),
    );
    await tester.pumpAndSettle();
  }
}

final _screen = find.byType(SavingsPlannerScreen);

Finder _key(String label) => find.byKey(ValueKey(label));

SavingsPlannerController _planner(WidgetTester tester) =>
    tester.widget<SavingsPlannerScreen>(_screen).controller;

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 150; attempt++) {
    if (condition()) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  fail('Timed out waiting for planner or SQLite.');
}

Future<void> _tap(
  WidgetTester tester,
  Finder finder, {
  bool settle = true,
}) async {
  if (finder.evaluate().isEmpty && _screen.evaluate().isNotEmpty) {
    await _scrollInPlanner(tester, finder);
  }
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _scrollInPlanner(WidgetTester tester, Finder target) {
  final list = find.descendant(of: _screen, matching: find.byType(Scrollable));
  return tester.scrollUntilVisible(target, 220, scrollable: list.first);
}

Future<void> _openPlanner(WidgetTester tester, Finder entry) async {
  await tester.ensureVisible(entry);
  await tester.tap(entry);
  await tester.runAsync(() => tester.pump());
  await _waitFor(
    tester,
    () => _screen.evaluate().isNotEmpty && !_planner(tester).isLoading,
  );
  expect(_planner(tester).error, isNull);
}

Future<void> _closePlanner(WidgetTester tester) async {
  Navigator.of(tester.element(_screen)).pop();
  await tester.pumpAndSettle();
}

Future<void> _selectPickerDay(WidgetTester tester, String day) async {
  final picker = find.byType(DatePickerDialog);
  await _tap(tester, find.descendant(of: picker, matching: find.text(day)));
  await _tap(
    tester,
    find.descendant(of: picker, matching: find.text('Выбрать')),
  );
}

Future<void> _savingsStudio(
  WidgetTester tester, {
  required String amount,
  required bool deposit,
  required bool Function() committed,
}) async {
  final action = deposit ? 'Добавить деньги' : 'Забрать из копилки';
  await _tap(
    tester,
    find.descendant(of: find.byType(HomeScreen), matching: find.text(action)),
  );
  final sheet = find.byType(BottomSheet);
  await tester.enterText(
    find.descendant(of: sheet, matching: find.byType(TextFormField)).first,
    amount,
  );
  await tester.pumpAndSettle();
  await _tap(
    tester,
    find.descendant(
      of: sheet,
      matching: find.widgetWithText(
        FilledButton,
        deposit ? 'Пополнить' : 'Забрать из копилки',
      ),
    ),
    settle: false,
  );
  await _waitFor(tester, () => committed() && sheet.evaluate().isEmpty);
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    final library = Platform.isLinux
        ? 'libnexus_pig_core.so'
        : Platform.isMacOS
        ? 'libnexus_pig_core.dylib'
        : 'nexus_pig_core.dll';
    await RustLib.init(
      externalLibrary: ExternalLibrary.open('rust/target/debug/$library'),
    );
  });

  testWidgets('weekly plan survives real deposits, withdrawal and restart', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final app = (await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp(
        'nexus_plan_e2e_',
      );
      return _TestApp(directory)..now = DateTime(2026, 4, 6, 12);
    }))!;
    await tester.runAsync(app.open);
    addTearDown(() async {
      await tester.runAsync(() async {
        await app.close();
        await app.directory.delete(recursive: true);
      });
    });

    await app.mount(tester);
    expect(_key('home-open-planner'), findsNothing);
    await _tap(tester, find.text('Создать цель'));
    final studio = find.byType(GoalStudioScreen);
    final fields = find.descendant(
      of: studio,
      matching: find.byType(TextFormField),
    );
    await tester.enterText(fields.at(0), 'Резерв');
    await tester.enterText(fields.at(1), '1000');
    await _tap(tester, _key('goal-deadline-calendar'));
    await _selectPickerDay(tester, '27');
    await _tap(
      tester,
      find.descendant(
        of: studio,
        matching: find.widgetWithText(FilledButton, 'Создать цель'),
      ),
      settle: false,
    );
    await _waitFor(
      tester,
      () => app.goals.featuredGoal != null && studio.evaluate().isEmpty,
    );
    final goalId = app.goals.featuredGoal!.id;
    expect(app.goals.featuredGoal!.currency, CurrencyDto.uzs);
    expect(app.goals.featuredGoal!.deadline, DateTime.utc(2026, 4, 27));

    await _openPlanner(tester, _key('home-open-planner'));
    expect(_planner(tester).deadline, DateTime.utc(2026, 4, 27));
    await _tap(tester, _key('planner-frequency-daily'));
    expect(_planner(tester).recommendation!.contributionCount, 22);
    await _tap(tester, _key('planner-frequency-weekly'));
    expect(_planner(tester).recommendation!.regularMinor, 250);
    await _tap(tester, _key('planner-save'), settle: false);
    await _waitFor(tester, () => _planner(tester).plan != null);
    expect(_planner(tester).plan!.baselineSavedMinor, 0);
    expect(_planner(tester).plan!.originalRegularMinor, 250);
    expect(_planner(tester).hasActualTransactions, isFalse);
    expect(
      (await tester.runAsync(() => app.plans.load(goalId)))!.transactions,
      isEmpty,
    );
    await _closePlanner(tester);

    app.now = DateTime(2026, 4, 7, 12);
    await _savingsStudio(
      tester,
      amount: '400',
      deposit: true,
      committed: () => app.goals.featuredGoal?.savedMinor == 400,
    );
    await _openPlanner(tester, _key('home-open-planner'));
    expect(_planner(tester).recommendation!.regularMinor, 200);
    final progress = _planner(tester).progress!;
    expect(progress.status, PlannerStatusDto.ahead);
    expect(progress.plannedMinor, 250);
    expect(progress.actualMinor, 400);
    expect(progress.differenceMinor, 150);
    expect(_planner(tester).plan!.baselineSavedMinor, 0);
    await _scrollInPlanner(tester, _key('planner-trajectory'));
    expect(_key('planner-trajectory').hitTestable(), findsOneWidget);
    await _scrollInPlanner(tester, _key('planner-original'));
    expect(_key('planner-original'), findsOneWidget);
    expect(
      tester.getTopLeft(_key('planner-original')).dy,
      lessThan(tester.view.physicalSize.height),
    );
    await _closePlanner(tester);

    await _savingsStudio(
      tester,
      amount: '100',
      deposit: false,
      committed: () => app.goals.featuredGoal?.savedMinor == 300,
    );
    await _openPlanner(tester, _key('home-open-planner'));
    expect(_planner(tester).recommendation!.regularMinor, 234);
    expect(_planner(tester).recommendation!.finalMinor, 233);
    expect(_planner(tester).plan!.revision, 1);
    await _closePlanner(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await app.close();
      await app.open();
    });
    await app.mount(tester);
    await _openPlanner(tester, _key('home-open-planner'));
    expect(_planner(tester).plan!.baselineDate, DateTime.utc(2026, 4, 6));
    expect(_planner(tester).plan!.originalRegularMinor, 250);
    expect(_planner(tester).recommendation!.regularMinor, 234);
    expect(_planner(tester).progress!.actualMinor, 300);
    expect(
      app.goals.recentTransactionsForGoal(goalId).map((tx) => tx.amountMinor),
      const [100, 400],
    );
    await _closePlanner(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('independent native-currency plan and explicit deadline update', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    tester.platformDispatcher.textScaleFactorTestValue = 1.25;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = (await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp('nexus_plan_ui_');
      return _TestApp(directory);
    }))!;
    await tester.runAsync(app.open);
    addTearDown(() async {
      await tester.runAsync(() async {
        await app.close();
        await app.directory.delete(recursive: true);
      });
    });

    final goals = (await tester.runAsync(() async {
      final reserve = await app.goals.createGoal(
        rawName: 'Резерв',
        rawTargetAmount: '1000000',
        currency: CurrencyDto.uzs,
      );
      final headphones = await app.goals.createGoal(
        rawName: 'Наушники',
        rawTargetAmount: '99.99',
        currency: CurrencyDto.usd,
      );
      return (reserve: reserve, headphones: headphones);
    }))!;
    await app.mount(tester, initialTab: 1);
    await _openPlanner(
      tester,
      _key('goal-open-planner-${goals.headphones.id}'),
    );
    final initial = _planner(tester);
    expect(initial.goal!.currency, CurrencyDto.usd);
    expect(initial.deadline, isNull);
    expect(initial.remainingMinor, 9999);
    expect(initial.canSave, isFalse);
    expect(MediaQuery.disableAnimationsOf(tester.element(_screen)), isTrue);

    await _tap(tester, _key('planner-deadline'));
    await _selectPickerDay(tester, '27');
    await _tap(tester, _key('planner-frequency-monthly'));
    await _tap(tester, _key('planner-save'), settle: false);
    await _waitFor(tester, () => _planner(tester).plan != null);
    expect(_planner(tester).plan!.frequency, PlannerFrequencyDto.monthly);
    expect(_planner(tester).plan!.followsGoalDeadline, isFalse);
    expect(_planner(tester).goal!.deadline, isNull);

    await _tap(tester, _key('planner-edit'));
    await _tap(tester, _key('planner-deadline'));
    await _selectPickerDay(tester, '29');
    await _tap(tester, _key('planner-update-goal-deadline'));
    await _tap(tester, _key('planner-save'));
    expect(_key('planner-confirm-deadline'), findsOneWidget);
    expect(_planner(tester).goal!.deadline, isNull);
    await tester.runAsync(
      () => app.goals.updateGoal(
        existing: app.goals.goals.firstWhere(
          (goal) => goal.id == goals.headphones.id,
        ),
        rawName: goals.headphones.name,
        rawTargetAmount: '99.88',
        currency: CurrencyDto.usd,
      ),
    );
    await _waitFor(tester, () => _planner(tester).goal?.targetMinor == 9988);
    await _tap(tester, _key('planner-confirm-deadline'), settle: false);
    await _waitFor(
      tester,
      () => _planner(tester).error?.contains('подтвердите его снова') == true,
    );
    expect(_planner(tester).plan!.revision, 1);
    expect(_planner(tester).goal!.deadline, isNull);

    await _tap(tester, _key('planner-save'));
    await _tap(tester, _key('planner-confirm-deadline'), settle: false);
    await _waitFor(tester, () => _planner(tester).plan?.revision == 2);
    expect(_planner(tester).goal!.deadline, DateTime.utc(2026, 4, 29));
    final history = (await tester.runAsync(
      () => app.plans.history(goals.headphones.id),
    ))!;
    expect(history.map((plan) => plan.revision), [2, 1]);
    expect(history.last.deadline, DateTime.utc(2026, 4, 27));
    await tester.runAsync(
      () => app.goals.updateGoal(
        existing: app.goals.goals.firstWhere(
          (goal) => goal.id == goals.headphones.id,
        ),
        rawName: goals.headphones.name,
        rawTargetAmount: '150.00',
        currency: CurrencyDto.usd,
        deadline: DateTime.utc(2026, 5, 10),
      ),
    );
    await _waitFor(
      tester,
      () => _planner(tester).deadline == DateTime.utc(2026, 5, 10),
    );
    expect(_planner(tester).recommendation!.regularMinor, 7500);
    expect(_planner(tester).plan!.originalRegularMinor, 9988);
    expect(_planner(tester).plan!.deadline, DateTime.utc(2026, 4, 29));
    await _closePlanner(tester);

    await _openPlanner(tester, _key('goal-open-planner-${goals.reserve.id}'));
    expect(_planner(tester).goal!.currency, CurrencyDto.uzs);
    expect(_planner(tester).plan, isNull);
    expect(_planner(tester).remainingMinor, 1000000);
    await _closePlanner(tester);
    expect(tester.takeException(), isNull);
  });
}
