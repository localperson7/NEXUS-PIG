import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/history/data/sqlite_history_repository.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/history.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

const _engine = RustSavingsEngine();

/// Local wall-clock instants so date filters are timezone independent.
DateTime _at(int month, int day, [int hour = 12]) =>
    DateTime(2027, month, day, hour);

SavingsGoal _goal(String id, String name, CurrencyDto currency) => SavingsGoal(
  id: id,
  name: name,
  targetMinor: 900000000,
  currency: currency,
  isFeatured: false,
  createdAt: DateTime.utc(2027),
  updatedAt: DateTime.utc(2027),
);

ExchangeRateSnapshot _usdToUzs() {
  final pair = _engine
      .buildCbuRatePairs(usdToUzs: '12017.70', eurToUzs: '13179.81')
      .firstWhere(
        (pair) =>
            pair.sourceCurrency == CurrencyDto.usd &&
            pair.targetCurrency == CurrencyDto.uzs,
      );
  return ExchangeRateSnapshot(
    sourceCurrency: CurrencyDto.usd,
    targetCurrency: CurrencyDto.uzs,
    rateNumerator: pair.rateNumerator,
    rateDenominator: pair.rateDenominator,
    rateDisplay: pair.rateDisplay,
    providerId: 'test_fixture',
    providerLabel: 'Тестовый курс',
    isTestFixture: true,
    effectiveAt: DateTime.utc(2027, 3, 9),
    retrievedAt: DateTime.utc(2027, 3, 9, 8),
  );
}

void main() {
  late Directory folder;
  late GoalsDatabase db;
  late SqliteGoalsRepository goals;
  late SqliteTransactionsRepository ledger;
  late SqliteHistoryRepository history;
  var key = 0;

  Future<String> record(
    String goalId,
    TransactionKindDto kind,
    String amount,
    CurrencyDto currency,
    DateTime at, {
    String? note,
  }) async {
    final result = await ledger.recordTransaction(
      goalId: goalId,
      kind: kind,
      rawAmount: amount,
      requestedCurrency: currency,
      rawNote: note,
      idempotencyKey: 'k${key++}',
      engine: _engine,
      timestamp: at,
    );
    return result.transaction.id;
  }

  setUpAll(() async {
    final library = File('rust/target/debug/libnexus_pig_core.so').absolute;
    await RustLib.init(externalLibrary: ExternalLibrary.open(library.path));
    GoalsDatabase.ensurePlatformFactoryInitialized();
  });

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('nexus_history_');
    db = await GoalsDatabase.open(customPath: p.join(folder.path, 'h.db'));
    goals = SqliteGoalsRepository(db);
    ledger = SqliteTransactionsRepository(db);
    history = SqliteHistoryRepository(db);
  });

  tearDown(() async {
    await db.close();
    await folder.delete(recursive: true);
  });

  group('mixed ledger', () {
    late String salary;
    late String coffee;
    late String crossOut;
    late String reversal;

    setUp(() async {
      await goals.createGoal(_goal('trip', 'Отпуск', CurrencyDto.uzs));
      await goals.createGoal(_goal('pc', 'Игровой ПК', CurrencyDto.usd));
      salary = await record(
        'trip',
        TransactionKindDto.deposit,
        '1 000 000',
        CurrencyDto.uzs,
        _at(3, 1),
        note: 'Зарплата',
      );
      await record(
        'pc',
        TransactionKindDto.deposit,
        '50.00',
        CurrencyDto.usd,
        _at(3, 2),
        note: 'Подарок',
      );
      coffee = await record(
        'trip',
        TransactionKindDto.withdrawal,
        '30 000',
        CurrencyDto.uzs,
        _at(3, 5),
        note: 'Покупка кофе',
      );
      final cross = await ledger.recordCrossCurrencyTransaction(
        kind: TransactionKindDto.withdrawal,
        goalId: 'trip',
        rawAmount: '10.00',
        originalCurrency: CurrencyDto.usd,
        rateSnapshot: _usdToUzs(),
        rawNote: 'Билеты',
        idempotencyKey: 'cross',
        engine: _engine,
        timestamp: _at(3, 9),
      );
      crossOut = cross.transaction.id;
      final undo = await ledger.reverseTransaction(
        goalId: 'trip',
        targetTransactionId: coffee,
        idempotencyKey: 'undo',
        engine: _engine,
        timestamp: _at(3, 10),
      );
      reversal = undo.transaction.id;
    });

    Future<List<String>> ids(HistoryFilter filter) async =>
        (await history.loadPage(filter)).entries
            .map((e) => e.transaction.id)
            .toList();

    test('newest first, with goal names and reversal status', () async {
      final page = await history.loadPage(const HistoryFilter());
      expect(page.hasMore, isFalse);
      expect(page.entries.map((e) => e.transaction.id).toList(), [
        reversal,
        crossOut,
        coffee,
        page.entries[3].transaction.id,
        salary,
      ]);
      final byId = {for (final e in page.entries) e.transaction.id: e};
      expect(byId[coffee]!.isReversed, isTrue);
      expect(byId[coffee]!.reversedById, reversal);
      expect(byId[coffee]!.typeLabel, 'Снятие');
      expect(byId[reversal]!.isReversal, isTrue);
      expect(byId[reversal]!.typeLabel, 'Отмена снятия');
      expect(byId[reversal]!.canBeReversed, isFalse);
      expect(byId[salary]!.goalName, 'Отпуск');
      expect(byId[salary]!.canBeReversed, isTrue);

      final cross = byId[crossOut]!.transaction;
      expect(cross.amountMinor, 120177);
      expect(cross.currency, CurrencyDto.uzs);
      expect(cross.originalAmountMinor, 1000);
      expect(cross.originalCurrency, CurrencyDto.usd);
      expect(cross.rateDisplay, isNotEmpty);
      expect(cross.rateProvider, 'Тестовый курс');
    });

    test('kind filters separate originals from corrections', () async {
      expect(
        await ids(const HistoryFilter(kind: HistoryKindFilter.deposits)),
        hasLength(2),
      );
      expect(
        await ids(const HistoryFilter(kind: HistoryKindFilter.withdrawals)),
        [crossOut, coffee],
      );
      expect(
        await ids(const HistoryFilter(kind: HistoryKindFilter.corrections)),
        [reversal, coffee],
      );
    });

    test('goal, date range, search and their combination', () async {
      expect(await ids(const HistoryFilter(goalId: 'pc')), hasLength(1));
      expect(await ids(HistoryFilter(from: _at(3, 5), to: _at(3, 9))), [
        crossOut,
        coffee,
      ]);
      // Inclusive whole local days at both ends.
      expect(await ids(HistoryFilter(from: _at(3, 10), to: _at(3, 10))), [
        reversal,
      ]);
      // Cyrillic search ignores case and also matches goal names.
      expect(await ids(const HistoryFilter(query: 'ПОКУПКА')), [coffee]);
      expect(await ids(const HistoryFilter(query: 'игровой')), hasLength(1));
      expect(await ids(const HistoryFilter(query: '  билеты ')), [crossOut]);
      expect(await ids(const HistoryFilter(query: 'нет такого')), isEmpty);
      expect(
        await ids(
          HistoryFilter(
            kind: HistoryKindFilter.withdrawals,
            goalId: 'trip',
            from: _at(3, 6),
            query: 'бил',
          ),
        ),
        [crossOut],
      );
      expect(
        await ids(
          const HistoryFilter(kind: HistoryKindFilter.deposits, goalId: 'pc'),
        ),
        hasLength(1),
      );
    });

    test('summaries keep currencies apart and follow the filter', () async {
      final all = await history.summarize(const HistoryFilter());
      expect(all.map((t) => t.currency), [CurrencyDto.uzs, CurrencyDto.usd]);
      final uzs = all.first;
      // Deposits: 1 000 000 plus the 30 000 reversal of the withdrawal.
      expect(uzs.depositsMinor.toInt(), 1030000);
      expect(uzs.withdrawalsMinor.toInt(), 150177);
      expect(uzs.netMinor.toInt(), 879823);
      expect(uzs.count, 4);
      // The net change equals the balance actually stored for the goal.
      expect((await goals.getGoalById('trip'))!.savedMinor, 879823);
      expect(all.last.netMinor.toInt(), 5000);

      final pcOnly = await history.summarize(const HistoryFilter(goalId: 'pc'));
      expect(pcOnly.single.currency, CurrencyDto.usd);
      final searched = await history.summarize(
        const HistoryFilter(query: 'кофе'),
      );
      expect(searched.single.withdrawalsMinor.toInt(), 30000);
      expect(searched.single.count, 1);
      expect(
        await history.summarize(const HistoryFilter(query: 'нет такого')),
        isEmpty,
      );
    });

    test('reading history never changes the ledger', () async {
      Future<List<Map<String, Object?>>> snapshot() =>
          db.rawDatabase.query('transactions', orderBy: 'rowid');
      final before = await snapshot();
      await history.loadPage(const HistoryFilter(query: 'кофе'));
      await history.summarize(
        const HistoryFilter(kind: HistoryKindFilter.corrections),
      );
      await history.findEntry(coffee);
      expect(await snapshot(), before);
      expect((await history.findEntry(coffee))!.isReversed, isTrue);
      expect(await history.findEntry('missing'), isNull);
    });
  });

  test('keyset pages are stable for equal timestamps and bounded', () async {
    await goals.createGoal(_goal('trip', 'Отпуск', CurrencyDto.uzs));
    // Rows 0-74 share three timestamps; every fifth row has a findable note.
    for (var i = 0; i < 75; i++) {
      await record(
        'trip',
        TransactionKindDto.deposit,
        '${i + 1}',
        CurrencyDto.uzs,
        _at(4, 1 + i ~/ 25),
        note: i % 5 == 0 ? 'Метка $i' : 'Обычная',
      );
    }
    final seen = <String>[];
    HistoryCursor? cursor;
    final sizes = <int>[];
    while (true) {
      final page = await history.loadPage(
        const HistoryFilter(),
        cursor: cursor,
        pageSize: 30,
      );
      sizes.add(page.entries.length);
      seen.addAll(page.entries.map((e) => e.transaction.id));
      cursor = page.nextCursor;
      if (!page.hasMore) break;
    }
    expect(sizes, [30, 30, 15]);
    expect(seen.toSet(), hasLength(75));
    // Same order as a single full read: newest day first, then insertion
    // order reversed inside one timestamp.
    final amounts = <int>[];
    cursor = null;
    while (true) {
      final page = await history.loadPage(
        const HistoryFilter(),
        cursor: cursor,
        pageSize: 30,
      );
      amounts.addAll(page.entries.map((e) => e.transaction.amountMinor));
      cursor = page.nextCursor;
      if (!page.hasMore) break;
    }
    expect(amounts, [for (var i = 75; i >= 1; i--) i]);

    // A search that matches sparsely still fills pages across scan batches.
    final first = await history.loadPage(
      const HistoryFilter(query: 'метка'),
      pageSize: 10,
    );
    expect(first.entries, hasLength(10));
    expect(first.hasMore, isTrue);
    final rest = await history.loadPage(
      const HistoryFilter(query: 'метка'),
      cursor: first.nextCursor,
      pageSize: 10,
    );
    expect(rest.entries, hasLength(5));
    expect(rest.hasMore, isFalse);

    final total = await history.summarize(const HistoryFilter());
    expect(total.single.count, 75);
    expect(total.single.depositsMinor.toInt(), 75 * 76 ~/ 2);
    expect(total.single.months.single.month, 202704);
  });

  test('summary rejects corrupt amounts through Rust', () {
    expect(
      () => summarizeHistoryApi(
        previous: const [],
        movements: const [
          HistoryMovementDto(
            kind: TransactionKindDto.deposit,
            currency: CurrencyDto.uzs,
            amountMinor: 0,
            month: 202703,
          ),
        ],
      ),
      throwsA(anything),
    );
  });
}
