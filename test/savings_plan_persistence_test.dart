import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;

final _now = DateTime.utc(2028, 2, 22, 9);
final _weeklyDeadline = DateTime.utc(2028, 3, 14);
const _engine = RustSavingsEngine();

void main() {
  setUpAll(() async {
    final libraryName = Platform.isWindows
        ? 'nexus_pig_core.dll'
        : Platform.isMacOS
        ? 'libnexus_pig_core.dylib'
        : 'libnexus_pig_core.so';
    final libraryPath = File(p.join('rust', 'target', 'debug', libraryName));
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(libraryPath.absolute.path),
    );
    GoalsDatabase.ensurePlatformFactoryInitialized();
  });

  late Directory folder;
  late String path;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('nexus_savings_plan_');
    path = p.join(folder.path, 'goals.db');
    addTearDown(() => folder.delete(recursive: true));
  });

  test(
    'v3 to current schema preserves goal, converted ledger row and rate cache',
    () async {
      final v3 = await _createV3Fixture(path);
      final goals = await v3.query('goals');
      final ledger = await v3.query('transactions');
      final rates = await v3.query('exchange_rates');
      await v3.close();

      final v4 = await GoalsDatabase.open(customPath: path);
      addTearDown(v4.close);
      final db = v4.rawDatabase;

      expect(
        sqflite.Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')),
        GoalsDatabase.schemaVersion,
      );
      // v5 adds indices while preserving the v4 plan and ledger.
      final indices = await db.rawQuery('PRAGMA index_list(transactions)');
      expect(
        indices.map((row) => row['name']),
        containsAll([
          GoalsDatabase.transactionsCreatedIndex,
          GoalsDatabase.transactionsGoalIndex,
        ]),
      );
      expect(await db.query('goals'), goals);
      expect(await db.query('transactions'), ledger);
      expect(await db.query('exchange_rates'), rates);
      expect(await db.query(GoalsDatabase.savingsPlansTable), isEmpty);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);

      final state = await SqliteSavingsPlanRepository(v4).load('v3-pixel');
      expect(state.savedMinor, 600885);
      expect(state.currency, CurrencyDto.uzs);
      expect(state.goalDeadline, _weeklyDeadline);
      expect(state.plan, isNull);
    },
  );

  test(
    'persists original baseline, native ledger and independent revisions',
    () async {
      var db = await GoalsDatabase.open(customPath: path);
      addTearDown(() => db.close());
      final goals = SqliteGoalsRepository(db);
      final ledger = SqliteTransactionsRepository(db);
      var repository = SqliteSavingsPlanRepository(db);
      await goals.createGoal(_goal('pixel'));
      await goals.createGoal(_goal('pc', currency: CurrencyDto.usd));
      await _record(ledger, 'pixel', 'initial', '100');

      final preview = await repository.load('pixel');
      final original = await _save(repository, preview);
      final pc = await _save(repository, await repository.load('pc'));
      expect(original.baselineSavedMinor, 100);
      expect(original.baselineTargetMinor, 1000000);
      expect(original.originalRegularMinor, 249975);
      expect(original.followsGoalDeadline, isFalse);
      expect(pc.currency, CurrencyDto.usd);
      expect((await goals.getGoalById('pixel'))?.deadline, isNull);
      expect(await ledger.listChronologicalForGoal('pixel'), hasLength(1));

      final cross = await ledger.recordCrossCurrencyDeposit(
        goalId: 'pixel',
        rawAmount: '50.00',
        originalCurrency: CurrencyDto.usd,
        rateSnapshot: ExchangeRateSnapshot(
          sourceCurrency: CurrencyDto.usd,
          targetCurrency: CurrencyDto.uzs,
          rateNumerator: 120177,
          rateDenominator: 10,
          rateDisplay: '1 USD = 12 017.70 UZS',
          providerId: 'test-fixture',
          providerLabel: 'Тестовый курс',
          isTestFixture: true,
          effectiveAt: _now,
          retrievedAt: _now,
        ),
        idempotencyKey: 'cross',
        engine: _engine,
        timestamp: _now,
      );
      final depositState = await repository.load('pixel');
      expect(depositState.savedMinor, 600985);
      expect(depositState.transactions.single.deltaMinor, 600885);
      // An entry committed after the plan may share its exact persisted time.
      expect(depositState.transactions.single.createdAt, original.createdAt);
      expect(depositState.plan!.baselineSavedMinor, 100);

      await _record(
        ledger,
        'pixel',
        'withdraw',
        '40',
        kind: TransactionKindDto.withdrawal,
        timestamp: _now.add(const Duration(days: 1)),
      );
      await ledger.reverseTransaction(
        goalId: 'pixel',
        targetTransactionId: cross.transaction.id,
        idempotencyKey: 'reverse-cross',
        engine: _engine,
        timestamp: _now.add(const Duration(days: 2)),
      );
      final afterReversal = await repository.load('pixel');
      expect(afterReversal.savedMinor, 60);
      expect(afterReversal.transactions.map((event) => event.deltaMinor), [
        600885,
        -40,
        -600885,
      ]);
      expect(afterReversal.plan!.id, original.id);
      expect((await repository.load('pc')).transactions, isEmpty);

      final newDeadline = DateTime.utc(2028, 4, 30);
      final replacement = await _save(
        repository,
        afterReversal,
        start: DateTime.utc(2028, 3, 31),
        deadline: newDeadline,
        frequency: PlannerFrequencyDto.monthly,
        updateGoalDeadline: true,
      );
      expect(replacement.revision, 2);
      expect(replacement.baselineSavedMinor, 60);
      expect(replacement.originalRegularMinor, 499970);
      expect(replacement.followsGoalDeadline, isTrue);
      expect((await goals.getGoalById('pixel'))?.deadline, newDeadline);
      expect(await ledger.listChronologicalForGoal('pixel'), hasLength(4));

      await db.close();
      db = await GoalsDatabase.open(customPath: path);
      repository = SqliteSavingsPlanRepository(db);
      final reloaded = await repository.load('pixel');
      final history = await repository.history('pixel');
      expect(reloaded.plan!.id, replacement.id);
      expect(reloaded.goalDeadline, newDeadline);
      expect(reloaded.savedMinor, 60);
      expect(reloaded.transactions, isEmpty);
      expect(history.map((plan) => plan.revision), [2, 1]);
      expect(history.last.id, original.id);
      expect(history.last.deadline, _weeklyDeadline);
      expect(history.last.baselineSavedMinor, 100);
      expect((await repository.load('pc')).plan!.id, pc.id);
      expect(
        await SqliteTransactionsRepository(db)
            .listChronologicalForGoal('pixel'),
        hasLength(4),
      );

      await SqliteGoalsRepository(db).deleteGoal('pixel');
      expect(await repository.history('pixel'), isEmpty);
      await expectLater(
        repository.load('pixel'),
        throwsA(isA<SavingsPlanGoalNotFoundException>()),
      );
      expect(await repository.history('pc'), hasLength(1));
    },
  );

  test('stale previews and concurrent saves leave at most one revision', () async {
    final db = await GoalsDatabase.open(customPath: path);
    addTearDown(db.close);
    final goals = SqliteGoalsRepository(db);
    final ledger = SqliteTransactionsRepository(db);
    final repository = SqliteSavingsPlanRepository(db);
    await goals.createGoal(_goal('pixel'));
    final stale = await repository.load('pixel');

    // A net-zero pair leaves money and timestamp equal but changes the ledger.
    await _record(ledger, 'pixel', 'deposit', '5');
    await _record(
      ledger,
      'pixel',
      'withdraw',
      '5',
      kind: TransactionKindDto.withdrawal,
    );
    await expectLater(
      _save(repository, stale, updateGoalDeadline: true),
      throwsA(isA<SavingsPlanConflictException>()),
    );
    expect((await goals.getGoalById('pixel'))?.deadline, isNull);

    final expected = await repository.load('pixel');
    final first = _save(repository, expected);
    final second = _save(repository, expected, updateGoalDeadline: true);
    await expectLater(second, throwsA(isA<SavingsPlanConflictException>()));
    final accepted = await first;
    expect((await repository.history('pixel')).single.id, accepted.id);
    expect((await goals.getGoalById('pixel'))?.deadline, isNull);
  });

  test(
    'a failed revision insert rolls back its optional goal deadline edit',
    () async {
      final db = await GoalsDatabase.open(customPath: path);
      addTearDown(db.close);
      final goals = SqliteGoalsRepository(db);
      final repository = SqliteSavingsPlanRepository(db);
      await goals.createGoal(_goal('pixel'));
      final preview = await repository.load('pixel');
      await db.rawDatabase.execute('''
      CREATE TRIGGER reject_plan BEFORE INSERT ON savings_plans
      BEGIN SELECT RAISE(ABORT, 'test rejects plan'); END;
    ''');
      await expectLater(
        _save(repository, preview, updateGoalDeadline: true),
        throwsA(isA<sqflite.DatabaseException>()),
      );

      expect((await goals.getGoalById('pixel'))?.deadline, isNull);
      expect(await repository.history('pixel'), isEmpty);
    },
  );

  test(
    'goal currency changes never mix with an accepted plan currency',
    () async {
      final db = await GoalsDatabase.open(customPath: path);
      addTearDown(db.close);
      final goals = SqliteGoalsRepository(db);
      final ledger = SqliteTransactionsRepository(db);
      final repository = SqliteSavingsPlanRepository(db);
      final goal = await goals.createGoal(_goal('headphones'));
      final original = await _save(repository, await repository.load(goal.id));
      await goals.updateGoal(goal.copyWith(currency: CurrencyDto.eur));
      await _record(
        ledger,
        goal.id,
        'euros',
        '5.00',
        currency: CurrencyDto.eur,
      );

      final current = await repository.load(goal.id);
      expect(current.currency, CurrencyDto.eur);
      expect(current.savedMinor, 500);
      expect(current.plan!.currency, CurrencyDto.uzs);
      expect(current.transactions, isEmpty);

      final replacement = await _save(repository, current);
      expect(replacement.currency, CurrencyDto.eur);
      expect(replacement.baselineSavedMinor, 500);
      expect((await repository.history(goal.id)).last.id, original.id);
    },
  );
}

SavingsGoal _goal(String id, {CurrencyDto currency = CurrencyDto.uzs}) {
  return SavingsGoal(
    id: id,
    name: id,
    targetMinor: 1000000,
    currency: currency,
    isFeatured: false,
    createdAt: _now,
    updatedAt: _now,
  );
}

Future<SavedSavingsPlan> _save(
  SqliteSavingsPlanRepository repository,
  SavingsPlanContext context, {
  DateTime? start,
  DateTime? deadline,
  PlannerFrequencyDto frequency = PlannerFrequencyDto.weekly,
  bool updateGoalDeadline = false,
}) {
  final startDate = start ?? _now;
  final endDate = deadline ?? _weeklyDeadline;
  final recommendation = calculateSavingsPlanApi(
    input: PlannerInputDto(
      targetMinor: context.targetMinor,
      savedMinor: context.savedMinor,
      currency: context.currency,
      today: plannerDateCode(_now),
      startDate: plannerDateCode(startDate),
      deadline: plannerDateCode(endDate),
      frequency: frequency,
    ),
  );
  return repository.save(
    expected: context,
    now: _now,
    startDate: startDate,
    deadline: endDate,
    frequency: frequency,
    originalRegularMinor: recommendation.regularMinor,
    updateGoalDeadline: updateGoalDeadline,
  );
}

Future<void> _record(
  SqliteTransactionsRepository repository,
  String goalId,
  String key,
  String amount, {
  TransactionKindDto kind = TransactionKindDto.deposit,
  CurrencyDto currency = CurrencyDto.uzs,
  DateTime? timestamp,
}) async {
  await repository.recordTransaction(
    goalId: goalId,
    kind: kind,
    rawAmount: amount,
    requestedCurrency: currency,
    idempotencyKey: key,
    engine: _engine,
    timestamp: timestamp ?? _now,
  );
}

Future<sqflite.Database> _createV3Fixture(String path) async {
  final db = await sqflite.openDatabase(
    path,
    version: 3,
    onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
    onCreate: (db, _) async {
      await db.execute('''
        CREATE TABLE goals (
          id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL,
          target_minor INTEGER NOT NULL, saved_minor INTEGER NOT NULL,
          currency TEXT NOT NULL, deadline_iso TEXT, image_ref TEXT,
          is_featured INTEGER NOT NULL, created_at_ms INTEGER NOT NULL,
          updated_at_ms INTEGER NOT NULL
        );
      ''');
      await db.execute('''
        CREATE TABLE transactions (
          id TEXT PRIMARY KEY NOT NULL,
          goal_id TEXT NOT NULL REFERENCES goals(id) ON DELETE CASCADE,
          kind TEXT NOT NULL, amount_minor INTEGER NOT NULL, currency TEXT NOT NULL,
          note TEXT, created_at_ms INTEGER NOT NULL,
          reversed_transaction_id TEXT REFERENCES transactions(id),
          idempotency_key TEXT UNIQUE,
          original_amount_minor INTEGER, original_currency TEXT,
          rate_numerator INTEGER, rate_denominator INTEGER, rate_display TEXT,
          rate_provider TEXT, rate_effective_at_ms INTEGER, rate_retrieved_at_ms INTEGER
        );
      ''');
      await db.execute('''
        CREATE TABLE exchange_rates (
          source_currency TEXT NOT NULL, target_currency TEXT NOT NULL,
          rate_numerator INTEGER NOT NULL, rate_denominator INTEGER NOT NULL,
          rate_display TEXT NOT NULL, provider_id TEXT NOT NULL,
          provider_label TEXT NOT NULL, is_test_fixture INTEGER NOT NULL DEFAULT 0,
          effective_at_ms INTEGER NOT NULL, retrieved_at_ms INTEGER NOT NULL,
          PRIMARY KEY (source_currency, target_currency)
        );
      ''');
    },
  );
  final stamp = _now.millisecondsSinceEpoch;
  await db.insert('goals', {
    'id': 'v3-pixel',
    'name': 'Pixel',
    'target_minor': 1000000,
    'saved_minor': 600885,
    'currency': 'UZS',
    'deadline_iso': '2028-03-14',
    'image_ref': 'pixel.png',
    'is_featured': 1,
    'created_at_ms': stamp,
    'updated_at_ms': stamp,
  });
  await db.insert('transactions', {
    'id': 'v3-cross-currency',
    'goal_id': 'v3-pixel',
    'kind': 'deposit',
    'amount_minor': 600885,
    'currency': 'UZS',
    'note': 'Из USD',
    'created_at_ms': stamp,
    'idempotency_key': 'v3-deposit',
    'original_amount_minor': 5000,
    'original_currency': 'USD',
    'rate_numerator': 120177,
    'rate_denominator': 10,
    'rate_display': '1 USD = 12 017.70 UZS',
    'rate_provider': 'test-fixture',
    'rate_effective_at_ms': stamp,
    'rate_retrieved_at_ms': stamp,
  });
  await db.insert('exchange_rates', {
    'source_currency': 'USD',
    'target_currency': 'UZS',
    'rate_numerator': 120177,
    'rate_denominator': 10,
    'rate_display': '1 USD = 12 017.70 UZS',
    'provider_id': 'test-fixture',
    'provider_label': 'Тестовый курс',
    'is_test_fixture': 1,
    'effective_at_ms': stamp,
    'retrieved_at_ms': stamp,
  });
  return db;
}
