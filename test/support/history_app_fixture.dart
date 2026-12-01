import 'dart:io';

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
import 'package:nexus_pig/features/history/presentation/history_screen.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

const _engine = RustSavingsEngine();
final _ratesAt = DateTime.utc(2027, 3, 10, 6);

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

class Fixture {
  Fixture(this.dir);

  final Directory dir;
  final provider = CaptureRateProvider();
  DateTime now = DateTime(2027, 3, 12, 18);
  late GoalsDatabase db;
  late GoalsController goals;
  late ExchangeRateController rates;
  late SqliteTransactionsRepository ledger;

  Future<void> open() async {
    db = await GoalsDatabase.open(customPath: p.join(dir.path, 'g.db'));
    ledger = SqliteTransactionsRepository(db);
    goals = GoalsController(
      repository: SqliteGoalsRepository(db),
      transactionsRepository: ledger,
      imageStore: LocalGoalImageStore(baseDirectory: dir),
      engine: _engine,
      clock: () => now,
    );
    rates = ExchangeRateController(
      provider: provider,
      cache: SqliteExchangeRateCache(db),
      engine: _engine,
      clock: () => now,
    );
    await goals.load();
    await rates.loadCached();
    if (rates.rateFor(CurrencyDto.usd, CurrencyDto.uzs) == null) {
      await rates.refreshRates();
    }
  }

  Future<void> mount(WidgetTester tester, {int tab = 0}) async {
    await tester.pumpWidget(
      NexusPigApp(
        controller: goals,
        exchangeRateController: rates,
        plannerRepository: SqliteSavingsPlanRepository(db),
        historyRepository: SqliteHistoryRepository(db),
        plannerClock: () => now,
        initialTabIndex: tab,
      ),
    );
    await settleWithIo(tester);
  }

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
    goals.dispose();
    rates.dispose();
    await db.close();
  }
}

Future<Fixture> setUpFixture(
  WidgetTester tester,
  Size size, {
  double textScale = 1,
  bool reducedMotion = false,
  Future<void> Function(Fixture fixture)? seed,
  int tab = 0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reducedMotion);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final fixture = (await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('nexus_history_app_');
    final fixture = Fixture(dir);
    await fixture.open();
    if (seed != null) {
      await seed(fixture);
      await fixture.goals.load();
    }
    return fixture;
  }))!;
  addTearDown(
    () => tester.runAsync(() async {
      await fixture.close();
      await fixture.dir.delete(recursive: true);
    }),
  );
  await fixture.mount(tester, tab: tab);
  return fixture;
}

/// Lets SQLite work finish in the real async zone, then settles frames.
Future<void> settleWithIo(WidgetTester tester, {int rounds = 12}) async {
  for (var i = 0; i < 150; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    if (i < rounds - 1) continue;
    final history = find.byType(HistoryScreen);
    if (history.evaluate().isEmpty) break;
    final controller = tester.widget<HistoryScreen>(history).controller;
    if (controller == null ||
        !(controller.isLoading ||
            controller.isSummarizing ||
            controller.isLoadingMore)) {
      break;
    }
  }
  await tester.pumpAndSettle();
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

Future<void> initializeHistoryRust() async {
  final library = File('rust/target/debug/libnexus_pig_core.so').absolute.path;
  await RustLib.init(externalLibrary: ExternalLibrary.open(library));
  GoalsDatabase.ensurePlatformFactoryInitialized();
}

/// Small batched read-path fixture to avoid quadratic ledger replay on setup.
Future<void> seedLargeHistory(Fixture fixture) async {
  final goal = await fixture.goals.createGoal(
    rawName: 'Резерв на поездки и непредвиденные расходы',
    rawTargetAmount: '6 000 000',
    currency: CurrencyDto.uzs,
  );
  final batch = fixture.db.rawDatabase.batch();
  for (var i = 0; i < 3120; i++) {
    batch.insert('transactions', {
      'id': 'large-history-$i',
      'goal_id': goal.id,
      'kind': 'deposit',
      'amount_minor': 1000 + i,
      'currency': 'UZS',
      'note': i == 3119
          ? 'Отложил часть зарплаты на поездку после оплаты всех счетов и покупки билетов для семьи'
          : 'Перевод в резерв',
      'created_at_ms': DateTime(
        2027,
        3,
        12 - (3119 - i) ~/ 8,
        9,
      ).millisecondsSinceEpoch,
    });
  }
  await batch.commit(noResult: true);
}
