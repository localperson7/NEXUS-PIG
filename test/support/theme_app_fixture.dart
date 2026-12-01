import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';
import 'package:nexus_pig/features/history/data/sqlite_history_repository.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/settings/data/sqlite_settings_repository.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import 'history_app_fixture.dart';

const themeTestAppInfo = AppInfo(
  version: '1.0.0',
  buildNumber: '1',
  rustCoreVersion: '0.1.0',
);

class ThemeAppFixture {
  ThemeAppFixture(this.ledger, this.settings);

  final Fixture ledger;
  SettingsController settings;

  Future<void> mount(WidgetTester tester, {int tab = 0}) async {
    await tester.pumpWidget(
      NexusPigApp(
        controller: ledger.goals,
        exchangeRateController: ledger.rates,
        settingsController: settings,
        plannerRepository: SqliteSavingsPlanRepository(ledger.db),
        historyRepository: SqliteHistoryRepository(ledger.db),
        plannerClock: () => ledger.now,
        appInfo: themeTestAppInfo,
        initialTabIndex: tab,
      ),
    );
    await settleWithIo(tester);
  }

  Future<void> reopen() async {
    settings.dispose();
    await ledger.close();
    await ledger.open();
    settings = SettingsController(
      repository: SqliteSettingsRepository(ledger.db),
    );
    await settings.load();
  }
}

Future<ThemeAppFixture> mountThemeApp(
  WidgetTester tester, {
  NexusThemeId theme = NexusThemeId.emerald,
  Size size = const Size(390, 844),
  double textScale = 1,
  bool systemReducedMotion = false,
  bool reducedMotion = false,
  bool seed = true,
  int tab = 0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: systemReducedMotion);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final app = (await tester.runAsync(() async {
    final directory = await Directory.systemTemp.createTemp('nexus_theme_');
    final ledger = Fixture(directory);
    await ledger.open();
    if (seed) {
      await _seedThemeLedger(ledger);
      await ledger.goals.load();
    }
    final settings = SettingsController(
      repository: SqliteSettingsRepository(ledger.db),
    );
    await settings.load();
    await settings.setColorTheme(theme);
    if (reducedMotion) await settings.setReduceMotion(true);
    return ThemeAppFixture(ledger, settings);
  }))!;
  addTearDown(
    () => tester.runAsync(() async {
      app.settings.dispose();
      await app.ledger.close();
      await app.ledger.dir.delete(recursive: true);
    }),
  );
  await app.mount(tester, tab: tab);
  return app;
}

Future<void> _seedThemeLedger(Fixture ledger) async {
  final deadline = DateTime(2027, 8, 20);
  final goal = await ledger.goals.createGoal(
    rawName: 'Большое путешествие по Узбекистану с семьёй',
    rawTargetAmount: '250 000 000',
    currency: CurrencyDto.uzs,
    deadline: deadline,
  );
  await ledger.record(
    goal.id,
    TransactionKindDto.deposit,
    '48 700 000',
    DateTime(2027, 1, 25, 10),
    note: 'Первый взнос',
  );
  await ledger.record(
    goal.id,
    TransactionKindDto.deposit,
    '47 000 000',
    DateTime(2027, 2, 25, 10),
    note: 'Часть зарплаты',
  );
  final plans = SqliteSavingsPlanRepository(ledger.db);
  final baseline = DateTime(2027, 3, 1);
  final expected = await plans.load(goal.id);
  const frequency = PlannerFrequencyDto.monthly;
  final recommendation = calculateSavingsPlanApi(
    input: PlannerInputDto(
      currency: goal.currency,
      targetMinor: expected.targetMinor,
      savedMinor: expected.savedMinor,
      today: plannerDateCode(baseline),
      startDate: plannerDateCode(baseline),
      deadline: plannerDateCode(deadline),
      frequency: frequency,
    ),
  );
  await plans.save(
    expected: expected,
    now: baseline,
    startDate: baseline,
    deadline: deadline,
    frequency: frequency,
    originalRegularMinor: recommendation.regularMinor,
    updateGoalDeadline: false,
  );
  await ledger.record(
    goal.id,
    TransactionKindDto.withdrawal,
    '10.00',
    DateTime(2027, 3, 10, 14),
    original: CurrencyDto.usd,
    note: 'Билеты',
  );
  await ledger.record(
    goal.id,
    TransactionKindDto.deposit,
    '25 000 000',
    DateTime(2027, 3, 11, 13),
    note: 'Взнос за март',
  );
}
