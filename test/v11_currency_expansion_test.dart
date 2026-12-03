import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/platform/platform_int.dart';
import 'package:nexus_pig/features/exchange/data/cbu_exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/data/sqlite_exchange_rate_cache.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/history/data/sqlite_history_repository.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/planner/domain/savings_planner_engine.dart';
import 'package:nexus_pig/features/settings/data/data_export_service.dart';
import 'package:nexus_pig/features/settings/data/sqlite_settings_repository.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/features/web/web_exchange_rate_provider.dart';
import 'package:nexus_pig/features/web/web_savings_engine.dart';
import 'package:nexus_pig/features/web/web_savings_planner_engine.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

import 'support/history_app_fixture.dart';

const _rust = RustSavingsEngine();
const _web = WebSavingsEngine();
const _quotes = '''
[
  {"Ccy":"USD","Nominal":"1","Rate":"12000.00","Date":"02.12.2026"},
  {"Ccy":"EUR","Nominal":"1","Rate":"13000.00","Date":"02.12.2026"},
  {"Ccy":"RUB","Nominal":"100","Rate":"15000.00","Date":"02.12.2026"},
  {"Ccy":"BYN","Nominal":"10","Rate":"40000.00","Date":"01.12.2026"}
]
''';
final _retrieved = DateTime.utc(2026, 12, 2, 15);
final _native = CbuExchangeRateProvider(
  rawJsonFetcher: () async => _quotes,
  clock: () => _retrieved,
);
final _browser = WebCbuExchangeRateProvider(
  rawJsonFetcher: () async => _quotes,
  clock: () => _retrieved,
);

void main() {
  setUpAll(initializeHistoryRust);

  test(
    'RUB and BYN precision, completion, CBU nominals and all pairs match Rust',
    () async {
      for (final currency in [CurrencyDto.rub, CurrencyDto.byn]) {
        expect(
          MoneyFormatter.formatAmount(123456, currency),
          '1 234.56 ${currency.name.toUpperCase()}',
        );
        for (final engine in [_rust, _web]) {
          expect(engine.currencyMetadata(currency).decimalPlaces, 2);
          expect(engine.parseTargetAmount('1 234,56', currency), 123456);
          expect(
            () => engine.parseTargetAmount('1,234', currency),
            throwsA(isA<GoalValidationException>()),
          );
          final progress = engine.computeGoalProgress(
            savedMinor: 123456,
            targetMinor: 123456,
            currency: currency,
          );
          expect(progress.isCompleted, isTrue);
        }
      }

      final native = await _native.fetchAllPairs(_rust);
      final browser = await _browser.fetchAllPairs(_web);
      expect(native, hasLength(20));
      expect(browser, unorderedEquals(native));

      for (final (from, to, amount, wanted) in [
        (CurrencyDto.rub, CurrencyDto.uzs, 10000, 15000),
        (CurrencyDto.uzs, CurrencyDto.rub, 15000, 10000),
        (CurrencyDto.byn, CurrencyDto.uzs, 10000, 400000),
        (CurrencyDto.uzs, CurrencyDto.byn, 400000, 10000),
        (CurrencyDto.rub, CurrencyDto.byn, 10000, 375),
        (CurrencyDto.byn, CurrencyDto.rub, 375, 10000),
        (CurrencyDto.usd, CurrencyDto.rub, 100, 8000),
        (CurrencyDto.rub, CurrencyDto.usd, 8000, 100),
        (CurrencyDto.eur, CurrencyDto.byn, 100, 325),
        (CurrencyDto.byn, CurrencyDto.eur, 325, 100),
        // One RUB minor unit is 1.5 UZS and rounds half up to two.
        (CurrencyDto.rub, CurrencyDto.uzs, 1, 2),
      ]) {
        final rate = native.singleWhere(
          (s) => s.sourceCurrency == from && s.targetCurrency == to,
        );
        if (from == CurrencyDto.byn || to == CurrencyDto.byn) {
          expect(rate.effectiveAt, DateTime.utc(2026, 12, 1));
        }
        for (final engine in [_rust, _web]) {
          expect(
            engine.convertMinorAmount(
              amountMinor: amount,
              sourceCurrency: from,
              targetCurrency: to,
              rateNumerator: rate.rateNumerator,
              rateDenominator: rate.rateDenominator,
            ),
            wanted,
            reason: '$amount minor units of ${from.name} in ${to.name}',
          );
        }
      }
    },
  );

  test('daily, weekly and monthly RUB/BYN plans agree with Rust', () {
    for (final currency in [CurrencyDto.rub, CurrencyDto.byn]) {
      for (final frequency in PlannerFrequencyDto.values) {
        final input = PlannerInputDto(
          currency: currency,
          targetMinor: toPlatformInt64(90123),
          savedMinor: toPlatformInt64(12345),
          today: 20261202,
          startDate: 20261202,
          deadline: 20270501,
          frequency: frequency,
        );
        final r = const RustSavingsPlannerEngine().calculatePlan(input);
        final w = const WebSavingsPlannerEngine().calculatePlan(input);
        expect(w.schedule, r.schedule);
        expect(w.regularMinor, r.regularMinor);
        expect(w.finalMinor, r.finalMinor);
      }
    }
  });

  test('visibility is deterministic and survives restart without altering accounting', () async {
    final folder = await Directory.systemTemp.createTemp('nexus-v11-ledger-');
    final f = Fixture(folder);
    await f.open();
    addTearDown(() async {
      await f.close();
      await folder.delete(recursive: true);
    });
    final rates = await _native.fetchAllPairs(_rust);
    await SqliteExchangeRateCache(f.db).saveAll(rates);
    await f.rates.loadCached();
    final goal = await f.goals.createGoal(
      rawName: 'Резерв',
      rawTargetAmount: '100.00',
      currency: CurrencyDto.rub,
      makeFeatured: true,
      futureMe: const FutureMeEdit('Демонстрационное письмо.'),
    );
    final next = await f.goals.createGoal(
      rawName: 'Поездка',
      rawTargetAmount: '500.00',
      currency: CurrencyDto.byn,
    );
    Future<int> saved(String id) async =>
        (await f.goals.repository.getGoalById(id))!.savedMinor;

    final usdRate = f.rates.rateFor(CurrencyDto.usd, CurrencyDto.rub)!;
    final deposit = await f.goals.recordCrossCurrencyTransaction(
      kind: TransactionKindDto.deposit,
      goalId: goal.id,
      rawAmount: '1.25',
      originalCurrency: CurrencyDto.usd,
      rateSnapshot: usdRate,
    );
    expect(await saved(goal.id), 10000);
    expect(f.goals.featuredGoal!.id, next.id);

    final eurRate = f.rates.rateFor(CurrencyDto.eur, CurrencyDto.byn)!;
    await f.goals.recordCrossCurrencyTransaction(
      kind: TransactionKindDto.deposit,
      goalId: next.id,
      rawAmount: '2.00',
      originalCurrency: CurrencyDto.eur,
      rateSnapshot: eurRate,
    );
    final withdrawal = await f.goals.recordCrossCurrencyTransaction(
      kind: TransactionKindDto.withdrawal,
      goalId: next.id,
      rawAmount: '1.00',
      originalCurrency: CurrencyDto.eur,
      rateSnapshot: eurRate,
    );
    expect(await saved(next.id), 325);
    await expectLater(
      f.goals.recordCrossCurrencyTransaction(
        kind: TransactionKindDto.withdrawal,
        goalId: next.id,
        rawAmount: '1.01',
        originalCurrency: CurrencyDto.eur,
        rateSnapshot: eurRate,
      ),
      throwsA(isA<GoalValidationException>()),
    );
    final reversed = await f.goals.reverseTransaction(
      goalId: next.id,
      targetTransactionId: withdrawal.transaction.id,
    );
    expect(await saved(next.id), 650);
    expect(
      reversed.transaction.rateNumerator,
      withdrawal.transaction.rateNumerator,
    );
    expect(
      reversed.transaction.rateDenominator,
      withdrawal.transaction.rateDenominator,
    );
    expect(reversed.transaction.amountMinor, 325);
    expect(deposit.transaction.originalAmountMinor, 125);

    final plans = SqliteSavingsPlanRepository(f.db);
    final expected = await plans.load(next.id);
    final deadline = f.now.add(const Duration(days: 31));
    final calc = calculateSavingsPlanApi(
      input: PlannerInputDto(
        currency: next.currency,
        targetMinor: expected.targetMinor,
        savedMinor: expected.savedMinor,
        today: plannerDateCode(f.now),
        startDate: plannerDateCode(f.now),
        deadline: plannerDateCode(deadline),
        frequency: PlannerFrequencyDto.weekly,
      ),
    );
    await plans.save(
      expected: expected,
      now: f.now,
      startDate: f.now,
      deadline: deadline,
      frequency: PlannerFrequencyDto.weekly,
      originalRegularMinor: calc.regularMinor,
      updateGoalDeadline: false,
    );

    var settings = SettingsController(
      repository: SqliteSettingsRepository(f.db),
    );
    await settings.load();
    await settings.setDisplayCurrency(CurrencyDto.byn);
    await settings.setCurrencyVisible(CurrencyDto.uzs, false);
    await settings.setCurrencyVisible(CurrencyDto.rub, false);
    await settings.setCurrencyVisible(CurrencyDto.byn, false);
    expect(settings.settings.displayCurrency, CurrencyDto.usd);
    await settings.setDisplayCurrency(CurrencyDto.eur);
    await settings.setCurrencyVisible(CurrencyDto.usd, false);
    await settings.setCurrencyVisible(CurrencyDto.eur, false);
    expect(settings.settings.visibleCurrencies, [CurrencyDto.eur]);
    await settings.setDisplayCurrency(CurrencyDto.byn);
    expect(settings.settings.displayCurrency, CurrencyDto.eur);
    settings.dispose();

    await f.close();
    await f.open();
    settings = SettingsController(repository: SqliteSettingsRepository(f.db));
    addTearDown(settings.dispose);
    await settings.load();
    expect(settings.settings.visibleCurrencies, [CurrencyDto.eur]);
    expect(settings.settings.displayCurrency, CurrencyDto.eur);
    expect(
      f.goals.goals.map((g) => g.currency),
      unorderedEquals([CurrencyDto.rub, CurrencyDto.byn]),
    );
    final history = SqliteHistoryRepository(f.db);
    final historyFilter = HistoryFilter();
    expect((await history.loadPage(historyFilter)).entries, hasLength(4));
    expect(
      (await history.summarize(historyFilter)).map((total) => total.currency),
      unorderedEquals([CurrencyDto.rub, CurrencyDto.byn]),
    );
    final json = await DataExportService(
      f.db,
      appInfo: const AppInfo(
        version: '1.1.0',
        buildNumber: '2',
        rustCoreVersion: '0.1.0',
      ),
    ).buildDocument();
    expect(json['schema_version'], 2);
    expect(json['currencies'], MoneyFormatter.currencyMinorDigits);
    expect(
      json['preferences'],
      containsPair(AppSettings.visibleCurrenciesKey, ['EUR']),
    );
    expect(json['transactions'], hasLength(4));
    expect(json['savings_plans'], hasLength(1));
    expect(json['future_me_letters'], hasLength(1));
    expect(await f.db.database.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test('v7 constraints migrate without changing rowids, foreign keys or indexes', () async {
    final folder = await Directory.systemTemp.createTemp(
      'nexus-v11-migration-',
    );
    addTearDown(() => folder.delete(recursive: true));
    final fresh = await GoalsDatabase.open(customPath: ':memory:');
    final definitions = await fresh.rawDatabase.rawQuery(
      "SELECT sql FROM sqlite_master WHERE sql IS NOT NULL AND type IN ('table','index') ORDER BY type DESC",
    );
    await fresh.close();

    final path = '${folder.path}/before_v8.db';
    final legacy = await sqflite.openDatabase(
      path,
      version: 7,
      onCreate: (db, _) async {
        for (final row in definitions) {
          await db.execute(
            (row['sql'] as String).replaceAll(", 'RUB', 'BYN'", ''),
          );
        }
      },
    );
    final now = _retrieved.millisecondsSinceEpoch;
    await legacy.execute(
      "INSERT INTO goals VALUES ('g','Резерв',10000,700,'USD',NULL,NULL,1,?,?)",
      [now, now],
    );
    await legacy.execute(
      '''
      INSERT INTO transactions (rowid,id,goal_id,kind,amount_minor,currency,created_at_ms,idempotency_key)
      VALUES (41,'t','g','deposit',700,'USD',?,'key')
    ''',
      [now],
    );
    await legacy.execute(
      "INSERT INTO future_me_letters VALUES ('g','Тест',?,?,NULL)",
      [now, now],
    );
    await legacy.execute(
      "INSERT INTO app_settings VALUES ('display_currency','EUR',?)",
      [now],
    );
    await legacy.execute(
      '''
      INSERT INTO savings_plans VALUES
      ('p','g',1,?,'2026-12-02',10000,700,'USD','2026-12-02','2026-12-05','daily',1,2325,0,'t')
    ''',
      [now],
    );
    await legacy.execute(
      '''
      INSERT INTO exchange_rates VALUES ('USD','UZS',12000,1,'Курс','cbu_uz','ЦБ РУз',0,?,?)
    ''',
      [now, now],
    );
    const tables = [
      'goals',
      'transactions',
      'future_me_letters',
      'app_settings',
      'savings_plans',
      'exchange_rates',
    ];
    final before = {
      for (final table in tables)
        table: await legacy.rawQuery(
          'SELECT rowid, * FROM $table ORDER BY rowid',
        ),
    };
    final beforeIndexes = await legacy.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='index' ORDER BY name",
    );
    await expectLater(
      legacy.execute("UPDATE goals SET currency='RUB'"),
      throwsA(isA<sqflite.DatabaseException>()),
    );
    await legacy.close();

    final migrated = await GoalsDatabase.open(customPath: path);
    addTearDown(migrated.close);
    for (final table in tables) {
      expect(
        await migrated.rawDatabase.rawQuery(
          'SELECT rowid, * FROM $table ORDER BY rowid',
        ),
        before[table],
      );
    }
    expect(
      await migrated.rawDatabase.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='index' ORDER BY name",
      ),
      beforeIndexes,
    );
    expect(
      await migrated.rawDatabase.rawQuery('PRAGMA foreign_key_check'),
      isEmpty,
    );
    expect(await migrated.rawDatabase.rawQuery('PRAGMA foreign_keys'), [
      {'foreign_keys': 1},
    ]);
    expect(
      await migrated.rawDatabase.getVersion(),
      GoalsDatabase.schemaVersion,
    );
    await migrated.rawDatabase.execute(
      "UPDATE goals SET currency='RUB' WHERE id='g'",
    );
    await migrated.rawDatabase.execute(
      "UPDATE goals SET currency='BYN' WHERE id='g'",
    );
    await expectLater(
      migrated.rawDatabase.execute("UPDATE goals SET currency='XXX'"),
      throwsA(isA<sqflite.DatabaseException>()),
    );
    await migrated.rawDatabase.delete(
      'goals',
      where: 'id = ?',
      whereArgs: ['g'],
    );
    expect(await migrated.rawDatabase.query('future_me_letters'), isEmpty);
    expect(await migrated.rawDatabase.query('transactions'), isEmpty);
    expect(await migrated.rawDatabase.query('savings_plans'), isEmpty);
  });
}
