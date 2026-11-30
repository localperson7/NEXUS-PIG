// Captures Stage 06 screens with the real app, Rust engine and a temporary
// SQLite ledger:
// flutter test --update-goldens tool/capture_stage06_screenshots_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/exchange/data/sqlite_exchange_rate_cache.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/history/data/sqlite_history_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/features/settings/data/data_export_service.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

const _stage = String.fromEnvironment(
  'SCREENSHOT_STAGE',
  defaultValue: 'stage06_final',
);
const _engine = RustSavingsEngine();
final _ratesAt = DateTime.utc(2027, 3, 10, 6);
DateTime _now = DateTime(2027, 3, 12, 18);

class CaptureRateProvider implements ExchangeRateProvider {
  bool isOffline = false;

  @override
  String get providerId => 'cbu_fixture';

  @override
  String get providerLabel => 'ЦБ РУз · тестовые данные';

  @override
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  ) async {
    if (isOffline) {
      throw const ExchangeRateFetchException('Нет подключения к интернету.');
    }
    return engine
        .buildCbuRatePairs(usdToUzs: '12017.70', eurToUzs: '13179.81')
        .map(
          (pair) => ExchangeRateSnapshot(
            sourceCurrency: pair.sourceCurrency,
            targetCurrency: pair.targetCurrency,
            rateNumerator: pair.rateNumerator,
            rateDenominator: pair.rateDenominator,
            rateDisplay: pair.rateDisplay,
            providerId: providerId,
            providerLabel: providerLabel,
            isTestFixture: true,
            effectiveAt: _ratesAt,
            retrievedAt: _ratesAt,
          ),
        )
        .toList(growable: false);
  }
}

const appInfo = AppInfo(
  version: '1.0.0',
  buildNumber: '1',
  rustCoreVersion: '0.1.0',
);

class TempPicker implements ExportLocationPicker {
  TempPicker(this.dir);
  final Directory dir;

  @override
  Future<String?> pickSavePath(String suggestedName) async =>
      p.join(dir.path, suggestedName);
}

class Fixture {
  Fixture(this.dir, this.db, this.goals, this.rates, this.provider);

  final SettingsController settings = SettingsController(
    repository: InMemorySettingsRepository(),
  );
  final Directory dir;
  final GoalsDatabase db;
  final GoalsController goals;
  final ExchangeRateController rates;
  final CaptureRateProvider provider;
  late final SqliteTransactionsRepository ledger = SqliteTransactionsRepository(
    db,
  );
  var _key = 0;

  Future<String> record(
    String goalId,
    TransactionKindDto kind,
    String amount,
    DateTime at, {
    String? note,
    CurrencyDto? original,
  }) async {
    final goal = goals.goals.firstWhere((g) => g.id == goalId);
    if (original != null && original != goal.currency) {
      final snapshot = rates.rateFor(original, goal.currency)!;
      final result = await ledger.recordCrossCurrencyTransaction(
        kind: kind,
        goalId: goalId,
        rawAmount: amount,
        originalCurrency: original,
        rateSnapshot: snapshot,
        rawNote: note,
        idempotencyKey: 'seed-${_key++}',
        engine: _engine,
        timestamp: at,
      );
      return result.transaction.id;
    }
    final result = await ledger.recordTransaction(
      goalId: goalId,
      kind: kind,
      rawAmount: amount,
      requestedCurrency: goal.currency,
      rawNote: note,
      idempotencyKey: 'seed-${_key++}',
      engine: _engine,
      timestamp: at,
    );
    return result.transaction.id;
  }

  Future<void> close() async {
    settings.dispose();
    goals.dispose();
    rates.dispose();
    await db.close();
    await dir.delete(recursive: true);
  }
}

Future<Fixture> setUpFixture(
  WidgetTester tester,
  Size size, {
  double textScale = 1,
  Future<void> Function(Fixture fixture)? seed,
  int tab = 0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  _now = DateTime(2027, 3, 12, 18);
  final fixture = (await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('nexus_stage06_');
    final db = await GoalsDatabase.open(customPath: p.join(dir.path, 'g.db'));
    final provider = CaptureRateProvider();
    final goals = GoalsController(
      repository: SqliteGoalsRepository(db),
      transactionsRepository: SqliteTransactionsRepository(db),
      imageStore: LocalGoalImageStore(baseDirectory: dir),
      engine: _engine,
      clock: () => _now,
    );
    final rates = ExchangeRateController(
      provider: provider,
      cache: SqliteExchangeRateCache(db),
      engine: _engine,
      clock: () => _now,
    );
    await goals.load();
    await rates.loadCached();
    await rates.refreshRates();
    final fixture = Fixture(dir, db, goals, rates, provider);
    if (seed != null) {
      await seed(fixture);
      await goals.load();
    }
    return fixture;
  }))!;
  addTearDown(() => tester.runAsync(fixture.close));
  await tester.pumpWidget(
    NexusPigApp(
      controller: fixture.goals,
      exchangeRateController: fixture.rates,
      plannerRepository: SqliteSavingsPlanRepository(fixture.db),
      historyRepository: SqliteHistoryRepository(fixture.db),
      settingsController: fixture.settings,
      appInfo: appInfo,
      exportService: DataExportService(
        fixture.db,
        appInfo: appInfo,
        clock: () => _now,
      ),
      exportPicker: TempPicker(fixture.dir),
      plannerClock: () => _now,
      initialTabIndex: tab,
    ),
  );
  await settleWithIo(tester);
  return fixture;
}

/// Lets SQLite work finish in the real async zone, then settles frames.
Future<void> settleWithIo(WidgetTester tester, {int rounds = 12}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpAndSettle();
}

Future<void> capture(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(NexusPigApp),
    matchesGoldenFile('../docs/screenshots/$_stage/$name.png'),
  );
}

Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await settleWithIo(tester);
}

/// Two goals in different currencies with a realistic month of activity.
Future<void> seedLedger(Fixture f) async {
  final trip = await f.goals.createGoal(
    rawName: 'Отпуск в Самарканде',
    rawTargetAmount: '6 000 000',
    currency: CurrencyDto.uzs,
  );
  final pc = await f.goals.createGoal(
    rawName: 'Ноутбук для учёбы',
    rawTargetAmount: '1 200.00',
    currency: CurrencyDto.usd,
  );
  await f.record(
    trip.id,
    TransactionKindDto.deposit,
    '1 500 000',
    DateTime(2027, 1, 25, 10, 5),
    note: 'Зарплата',
  );
  await f.record(
    pc.id,
    TransactionKindDto.deposit,
    '300.00',
    DateTime(2027, 2, 3, 19, 40),
    note: 'Подарок на день рождения',
  );
  await f.record(
    trip.id,
    TransactionKindDto.deposit,
    '800 000',
    DateTime(2027, 2, 25, 9, 30),
    note: 'Зарплата',
  );
  final coffee = await f.record(
    trip.id,
    TransactionKindDto.withdrawal,
    '45 000',
    DateTime(2027, 3, 2, 8, 15),
    note: 'Ошибочная запись',
  );
  await f.ledger.reverseTransaction(
    goalId: trip.id,
    targetTransactionId: coffee,
    idempotencyKey: 'undo-coffee',
    engine: _engine,
    timestamp: DateTime(2027, 3, 2, 8, 20),
  );
  await f.record(
    pc.id,
    TransactionKindDto.deposit,
    '50.00',
    DateTime(2027, 3, 8, 21, 0),
    original: CurrencyDto.eur,
    note: 'Обмен остатка',
  );
  await f.record(
    trip.id,
    TransactionKindDto.withdrawal,
    '10.00',
    DateTime(2027, 3, 10, 14, 32),
    original: CurrencyDto.usd,
    note: 'Покупка билетов',
  );
  await f.record(
    trip.id,
    TransactionKindDto.deposit,
    '250 000',
    DateTime(2027, 3, 11, 12, 0),
  );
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
    GoalsDatabase.ensurePlatformFactoryInitialized();
    await _loadFonts();
    await Directory('docs/screenshots/$_stage').create(recursive: true);
  });

  const sizes = [
    ('360x800', Size(360, 800)),
    ('390x844', Size(390, 844)),
    ('430x932', Size(430, 932)),
  ];

  Future<void> scrollSettingsTo(WidgetTester tester, Finder target) async {
    final scrollable = find
        .descendant(
          of: find.byKey(const PageStorageKey<String>('settings-list')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(target, 160, scrollable: scrollable);
    await tester.pumpAndSettle();
  }

  group('Settings', () {
    for (final (label, size) in sizes) {
      testWidgets('overview at $label', (tester) async {
        await setUpFixture(tester, size, seed: seedLedger, tab: 3);
        expect(find.text('Настройки'), findsWidgets);
        await capture(tester, 's01_settings_overview_$label');
      });
    }

    testWidgets('appearance, rates, privacy, export, about', (tester) async {
      final fixture = await setUpFixture(
        tester,
        const Size(390, 844),
        seed: seedLedger,
        tab: 3,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('settings-animations')),
      );
      await tester.tap(find.byKey(const ValueKey<String>('settings-haptics')));
      await tester.tap(
        find.byKey(const ValueKey<String>('settings-currency-usd')),
      );
      await settleWithIo(tester);
      await capture(tester, 's02_settings_appearance_390x844');

      fixture.provider.isOffline = true;
      await scrollSettingsTo(
        tester,
        find.byKey(const ValueKey<String>('settings-refresh-rates')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('settings-refresh-rates')),
      );
      await settleWithIo(tester);
      await capture(tester, 's03_settings_rates_offline_390x844');

      await scrollSettingsTo(
        tester,
        find.byKey(const ValueKey<String>('settings-export')),
      );
      await tester.tap(find.byKey(const ValueKey<String>('settings-export')));
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (find
            .byKey(const ValueKey<String>('settings-export-message'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Сохранено: nexus-pig-export'),
        findsOneWidget,
      );
      await capture(tester, 's04_settings_privacy_export_390x844');

      await scrollSettingsTo(tester, find.text('Ядро Rust'));
      await capture(tester, 's05_settings_about_390x844');
    });

    testWidgets('large text', (tester) async {
      await setUpFixture(tester, const Size(360, 800), textScale: 1.3, tab: 3);
      await capture(tester, 's06_settings_360x800_text130');
    });
  });

  group('History', () {
    for (final (label, size) in sizes) {
      testWidgets('populated at $label', (tester) async {
        await setUpFixture(tester, size, seed: seedLedger, tab: 2);
        expect(find.text('История'), findsWidgets);
        await capture(tester, 'h01_history_populated_$label');
      });
    }

    testWidgets('empty', (tester) async {
      await setUpFixture(tester, const Size(390, 844), tab: 2);
      expect(find.text('Операций пока нет'), findsOneWidget);
      await capture(tester, 'h02_history_empty_390x844');
    });

    testWidgets('filters and details', (tester) async {
      await setUpFixture(
        tester,
        const Size(390, 844),
        seed: seedLedger,
        tab: 2,
      );
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey<String>('history-kind-deposits')),
      );
      await capture(tester, 'h03_history_deposits_390x844');
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey<String>('history-kind-withdrawals')),
      );
      await capture(tester, 'h04_history_withdrawals_390x844');

      await tapAndSettle(tester, find.text('Покупка билетов'));
      expect(find.text('120 177 UZS'), findsWidgets);
      await capture(tester, 'h05_history_cross_detail_390x844');
      Navigator.of(tester.element(find.text('Конвертация'))).pop();
      await tester.pumpAndSettle();

      await tapAndSettle(
        tester,
        find.byKey(const ValueKey<String>('history-kind-corrections')),
      );
      await capture(tester, 'h06_history_corrections_390x844');
      await tapAndSettle(tester, find.text('Ошибочная запись').first);
      await capture(tester, 'h07_history_reversed_detail_390x844');
    });

    testWidgets('one goal with monthly activity', (tester) async {
      await setUpFixture(
        tester,
        const Size(390, 844),
        seed: seedLedger,
        tab: 2,
      );
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey<String>('history-goal')),
      );
      await tapAndSettle(
        tester,
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Отпуск в Самарканде'),
        ),
      );
      expect(
        find.byKey(const ValueKey<String>('history-months')),
        findsOneWidget,
      );
      await capture(tester, 'h09_history_goal_months_390x844');
    });

    testWidgets('long list at large text', (tester) async {
      await setUpFixture(
        tester,
        const Size(360, 800),
        textScale: 1.3,
        tab: 2,
        seed: (f) async {
          await seedLedger(f);
          final trip = f.goals.goals.firstWhere(
            (g) => g.name == 'Отпуск в Самарканде',
          );
          for (var i = 0; i < 40; i++) {
            await f.record(
              trip.id,
              TransactionKindDto.deposit,
              '${10 + i} 000',
              DateTime(2026, 10 + i ~/ 14, 1 + i % 14, 9),
              note: i.isEven ? 'Мелочь из кошелька' : null,
            );
          }
        },
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await settleWithIo(tester);
      await capture(tester, 'h08_history_long_list_360x800_text130');
    });
  });
}
