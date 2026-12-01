import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/planner/presentation/savings_planner_screen.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

const _stage = String.fromEnvironment(
  'SCREENSHOT_STAGE',
  defaultValue: 'stage06b1_final/regression/stage05',
);

/// Isolated screenshots use the real app, Rust engine, and a temporary ledger.
class _Fixture {
  _Fixture(this.dir, this.database) {
    goals = GoalsController(
      repository: SqliteGoalsRepository(database),
      transactionsRepository: SqliteTransactionsRepository(database),
      imageStore: LocalGoalImageStore(baseDirectory: dir),
      engine: const RustSavingsEngine(),
      clock: () => now,
    );
  }

  final Directory dir;
  final GoalsDatabase database;
  late final GoalsController goals;
  late final plans = SqliteSavingsPlanRepository(database);
  DateTime now = DateTime(2028, 1, 31, 12);

  Future<SavingsGoal> createGoal({
    String name = 'Камера для путешествий',
    String target = '6 400 000',
    CurrencyDto currency = CurrencyDto.uzs,
    DateTime? deadline,
  }) => goals.createGoal(
    rawName: name,
    rawTargetAmount: target,
    currency: currency,
    deadline: deadline,
  );

  Future<void> acceptPlan(
    SavingsGoal goal,
    PlannerFrequencyDto frequency,
  ) async {
    final context = await plans.load(goal.id);
    final recommendation = calculateSavingsPlanApi(
      input: PlannerInputDto(
        currency: goal.currency,
        targetMinor: context.targetMinor,
        savedMinor: context.savedMinor,
        today: plannerDateCode(now),
        startDate: plannerDateCode(now),
        deadline: plannerDateCode(goal.deadline!),
        frequency: frequency,
      ),
    );
    await plans.save(
      expected: context,
      now: now,
      startDate: now,
      deadline: goal.deadline!,
      frequency: frequency,
      originalRegularMinor: recommendation.regularMinor.toInt(),
      updateGoalDeadline: false,
    );
  }

  Widget buildApp() => NexusPigApp(
    controller: goals,
    plannerRepository: plans,
    plannerClock: () => now,
  );

  Future<void> close() async {
    goals.dispose();
    await database.close();
    await dir.delete(recursive: true);
  }
}

Future<_Fixture> _setUpFixture(
  WidgetTester tester, {
  required Size logicalSize,
  double textScale = 1,
  bool reducedMotion = false,
}) async {
  const pixelRatio = 2.0;
  tester.view.devicePixelRatio = pixelRatio;
  tester.view.physicalSize = logicalSize * pixelRatio;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reducedMotion);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final fixture = (await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp(
      'nexus_pig_planner_shot_',
    );
    final database = await GoalsDatabase.open(
      customPath: p.join(dir.path, 'savings.sqlite'),
    );
    final fixture = _Fixture(dir, database);
    await fixture.goals.load();
    return fixture;
  }))!;
  addTearDown(() => tester.runAsync(fixture.close));
  return fixture;
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _enterPlanner(WidgetTester tester, _Fixture fixture) async {
  await tester.pumpWidget(fixture.buildApp());
  await tester.pumpAndSettle();
  final openButton = _key('home-open-planner');
  await tester.ensureVisible(openButton);
  await tester.pumpAndSettle();
  await tester.tap(openButton);

  // Construct the route and let SQLite finish in the real async zone.
  await tester.runAsync(() => tester.pump());
  final recommendation = _key('planner-recommendation');
  for (var attempt = 0; attempt < 80; attempt++) {
    if (recommendation.evaluate().isNotEmpty) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump();
  }
  expect(recommendation, findsOneWidget);
  await tester.pumpAndSettle();
  expect(find.byType(SavingsPlannerScreen), findsOneWidget);
}

Future<void> _capture(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(NexusPigApp),
    matchesGoldenFile('../docs/screenshots/$_stage/$name.png'),
  );
}

Future<void> _showSection(WidgetTester tester, Finder target) async {
  final scrollable = find.descendant(
    of: find.byType(SavingsPlannerScreen),
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(target, 220, scrollable: scrollable.first);
  await Scrollable.ensureVisible(
    tester.element(target),
    alignment: 0.45,
    duration: Duration.zero,
  );
  await tester.pumpAndSettle();
}

Future<void> _loadFonts() async {
  const fontAssets = {
    'NotoSans': [
      'assets/fonts/NotoSans-Regular.ttf',
      'assets/fonts/NotoSans-Medium.ttf',
      'assets/fonts/NotoSans-Bold.ttf',
    ],
    'JetBrainsMono': [
      'assets/fonts/JetBrainsMono-Regular.ttf',
      'assets/fonts/JetBrainsMono-Medium.ttf',
      'assets/fonts/JetBrainsMono-SemiBold.ttf',
    ],
    'MaterialIcons': ['fonts/MaterialIcons-Regular.otf'],
  };
  for (final entry in fontAssets.entries) {
    final loader = FontLoader(entry.key);
    for (final asset in entry.value) {
      loader.addFont(rootBundle.load(asset));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(() async {
    final library = File('rust/target/debug/libnexus_pig_core.so')
        .absolute
        .path;
    await RustLib.init(externalLibrary: ExternalLibrary.open(library));
    await _loadFonts();
    await Directory('docs/screenshots/$_stage').create(recursive: true);
  });

  const sizes = [
    ('360x800', Size(360, 800)),
    ('390x844', Size(390, 844)),
    ('430x932', Size(430, 932)),
  ];
  for (final (label, size) in sizes) {
    testWidgets('weekly planning draft at $label', (tester) async {
      final fixture = await _setUpFixture(tester, logicalSize: size);
      await tester.runAsync(() async {
        final goal = await fixture.createGoal(deadline: DateTime(2028, 3, 14));
        await fixture.goals.recordDeposit(
          goalId: goal.id,
          rawAmount: '1 500 000',
        );
      });
      await _enterPlanner(tester, fixture);
      expect(_key('planner-save'), findsOneWidget);
      final screen = tester.widget<SavingsPlannerScreen>(
        find.byType(SavingsPlannerScreen),
      );
      expect(screen.controller.recommendation?.regularMinor, 700000);
      await _capture(tester, '01_weekly_draft_$label');
      if (size.width == 390) {
        await tester.tap(_key('planner-frequency-daily'));
        await tester.pumpAndSettle();
        final daily = screen.controller.recommendation!;
        expect(daily.contributionCount, 44);
        expect(daily.regularCount, 28);
        expect(daily.regularMinor, 111364);
        expect(daily.finalMinor, 111363);
        await _showSection(tester, find.text('Затем'));
        await _capture(tester, '07_daily_rounding_390x844');
      }
    });
  }

  testWidgets('no deadline, Russian calendar and manual keyboard', (
    tester,
  ) async {
    final fixture = await _setUpFixture(
      tester,
      logicalSize: const Size(360, 800),
    );
    await tester.runAsync(() => fixture.createGoal());
    await _enterPlanner(tester, fixture);
    await _capture(tester, '02_no_deadline_360x800');

    final deadline = _key('planner-deadline');
    await tester.ensureVisible(deadline);
    await tester.tap(deadline);
    await tester.pumpAndSettle();
    expect(find.text('Срок плана'), findsOneWidget);
    await _capture(tester, '03_calendar_360x800');

    await tester.tap(find.byTooltip('Переключиться на ручной ввод'));
    await tester.pumpAndSettle();
    final input = find.byType(EditableText);
    await tester.tap(input);
    await tester.enterText(input, '29.02.2028');
    const keyboardHeight = 271.0;
    final pixelRatio = tester.view.devicePixelRatio;
    tester.view.viewInsets = FakeViewPadding(
      bottom: keyboardHeight * pixelRatio,
    );
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    final confirmation = find.text('Выбрать');
    final visibleHeight =
        tester.view.physicalSize.height / pixelRatio - keyboardHeight;
    expect(tester.getBottomRight(confirmation).dy, lessThan(visibleHeight));
    await _capture(tester, '04_manual_date_keyboard_360x800');
    await tester.tap(confirmation);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('29 фев 2028'), findsWidgets);
    final updateGoalDeadline = _key('planner-update-goal-deadline');
    await _showSection(tester, updateGoalDeadline);
    await tester.tap(updateGoalDeadline);
    await tester.pumpAndSettle();
    await tester.tap(_key('planner-save'));
    await tester.pumpAndSettle();
    expect(_key('planner-confirm-deadline'), findsOneWidget);
    await _capture(tester, '11_confirm_goal_deadline_360x800');
  });

  testWidgets('saved weekly plan with real ledger changes', (tester) async {
    final fixture = await _setUpFixture(
      tester,
      logicalSize: const Size(390, 844),
    );
    await tester.runAsync(() async {
      final goal = await fixture.createGoal(deadline: DateTime(2028, 3, 14));
      await fixture.goals.recordDeposit(
        goalId: goal.id,
        rawAmount: '1 500 000',
      );
      await fixture.acceptPlan(goal, PlannerFrequencyDto.weekly);
      fixture.now = DateTime(2028, 2, 4, 12);
      await fixture.goals.recordDeposit(goalId: goal.id, rawAmount: '450 000');
      fixture.now = DateTime(2028, 2, 9, 12);
      await fixture.goals.recordDeposit(
        goalId: goal.id,
        rawAmount: '1 300 000',
      );
      fixture.now = DateTime(2028, 2, 13, 12);
      await fixture.goals.recordWithdrawal(
        goalId: goal.id,
        rawAmount: '180 000',
      );
      fixture.now = DateTime(2028, 2, 17, 12);
      await fixture.goals.recordDeposit(goalId: goal.id, rawAmount: '840 000');
      fixture.now = DateTime(2028, 2, 21, 12);
    });
    await _enterPlanner(tester, fixture);
    await _capture(tester, '05_updated_recommendation_390x844');
    await _showSection(tester, _key('planner-trajectory'));
    expect(_key('planner-original'), findsOneWidget);
    expect(tester.getBottomRight(_key('planner-original')).dy, lessThan(844));
    await _capture(tester, '06_saved_trajectory_390x844');
    final nextPoint = find.byTooltip('Следующая точка графика');
    await tester.ensureVisible(nextPoint);
    await tester.tap(nextPoint);
    await tester.pumpAndSettle();
    expect(find.text('На 28 фев 2028'), findsOneWidget);
    expect(find.textContaining('Факт · '), findsNothing);
    await _capture(tester, '12_future_schedule_point_390x844');
  });

  testWidgets('completed USD plan in reduced motion', (tester) async {
    final fixture = await _setUpFixture(
      tester,
      logicalSize: const Size(430, 932),
      reducedMotion: true,
    );
    await tester.runAsync(() async {
      final goal = await fixture.createGoal(
        name: 'Компьютер для учёбы',
        target: '1200.00',
        currency: CurrencyDto.usd,
        deadline: DateTime(2028, 2, 29),
      );
      await fixture.goals.recordDeposit(goalId: goal.id, rawAmount: '700.00');
      await fixture.acceptPlan(goal, PlannerFrequencyDto.monthly);
      fixture.now = DateTime(2028, 2, 18, 12);
      await fixture.goals.recordDeposit(goalId: goal.id, rawAmount: '500.00');
    });
    await _enterPlanner(tester, fixture);
    expect(
      MediaQuery.disableAnimationsOf(
        tester.element(find.byType(SavingsPlannerScreen)),
      ),
      isTrue,
    );
    expect(find.text('Цель достигнута'), findsWidgets);
    await _capture(tester, '08_completed_usd_reduced_motion_430x932');
  });

  testWidgets('long UZS amount at larger text scale', (tester) async {
    final fixture = await _setUpFixture(
      tester,
      logicalSize: const Size(360, 800),
      textScale: 1.35,
    );
    await tester.runAsync(
      () => fixture.createGoal(
        name: 'Долгосрочная цель с длинным названием',
        target: '900 000 000 000 000',
        deadline: DateTime(2028, 1, 31),
      ),
    );
    await _enterPlanner(tester, fixture);
    await _showSection(tester, _key('planner-recommendation'));
    await _capture(tester, '09_long_uzs_large_text_360x800');
  });

  testWidgets('EUR monthly month-end projection', (tester) async {
    final fixture = await _setUpFixture(
      tester,
      logicalSize: const Size(430, 932),
    );
    await tester.runAsync(() async {
      final goal = await fixture.createGoal(
        name: 'Поездка к морю',
        target: '1800.00',
        currency: CurrencyDto.eur,
        deadline: DateTime(2028, 6, 30),
      );
      await fixture.goals.recordDeposit(goalId: goal.id, rawAmount: '300.00');
      await fixture.acceptPlan(goal, PlannerFrequencyDto.monthly);
      fixture.now = DateTime(2028, 2, 15, 12);
    });
    await _enterPlanner(tester, fixture);
    await _capture(tester, '10_monthly_eur_month_end_430x932');
  });
}
