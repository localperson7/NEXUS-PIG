import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/web/web_local_persistence.dart';
import 'package:nexus_pig/features/web/web_savings_engine.dart';
import 'package:nexus_pig/features/web/web_storage_bridge_stub.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

void main() {
  group('Stage 09 Web Local Persistence & Repositories', () {
    late PlatformWebStorage storage;
    late WebLocalStore store;
    late WebGoalsRepository goalsRepo;
    late WebTransactionsRepository txRepo;
    late WebHistoryRepository historyRepo;
    late WebExportService exportService;
    late WebSavingsEngine engine;

    setUp(() async {
      storage = PlatformWebStorage();
      store = await WebLocalStore.open(storage: storage);
      goalsRepo = WebGoalsRepository(store);
      txRepo = WebTransactionsRepository(store);
      historyRepo = WebHistoryRepository(store);
      exportService = WebExportService(
        store,
        appInfo: const AppInfo(
          version: '1.0.0',
          buildNumber: '1',
          rustCoreVersion: 'web-dart-bigint-1.0.0',
        ),
      );
      engine = WebSavingsEngine();
    });

    test('persists goals, Future Me letters, and rotates featured goal', () async {
      final now = DateTime.utc(2026, 12, 1, 10);
      final goalA = SavingsGoal(
        id: 'goal-a',
        name: 'MacBook',
        targetMinor: 100000, // $1,000.00
        savedMinor: 0,
        currency: CurrencyDto.usd,
        isFeatured: true,
        createdAt: now,
        updatedAt: now,
      );
      final goalB = SavingsGoal(
        id: 'goal-b',
        name: 'Отпуск',
        targetMinor: 200000, // $2,000.00
        savedMinor: 0,
        currency: CurrencyDto.usd,
        isFeatured: false,
        createdAt: now.add(const Duration(minutes: 1)),
        updatedAt: now.add(const Duration(minutes: 1)),
      );

      await goalsRepo.createGoalWithLetter(
        goalA,
        const FutureMeEdit('Поздравляю с покупкой!'),
      );
      await goalsRepo.createGoal(goalB);

      // Deposit $500 to goalB (25%) and $1,000 to goalA (100%).
      await txRepo.recordTransaction(
        goalId: 'goal-b',
        kind: TransactionKindDto.deposit,
        rawAmount: '500',
        requestedCurrency: CurrencyDto.usd,
        idempotencyKey: 'k-b-1',
        engine: engine,
        timestamp: now.add(const Duration(minutes: 2)),
      );
      final completeResult = await txRepo.recordTransaction(
        goalId: 'goal-a',
        kind: TransactionKindDto.deposit,
        rawAmount: '1000',
        requestedCurrency: CurrencyDto.usd,
        idempotencyKey: 'k-a-1',
        engine: engine,
        timestamp: now.add(const Duration(minutes: 3)),
      );
      expect(completeResult.reachedGoal, isTrue);

      // Reconcile should promote goalB because goalA is completed.
      final nextFeatured = await goalsRepo.reconcileFeaturedGoal(today: now);
      expect(nextFeatured, 'goal-b');

      // Reveal Future Me letter and verify reload from raw PlatformWebStorage.
      final revealed = await goalsRepo.revealLetter(
        'goal-a',
        now.add(const Duration(minutes: 4)),
      );
      expect(revealed, isNotNull);
      expect(revealed!.body, 'Поздравляю с покупкой!');
      expect(revealed.revealedAt, isNotNull);

      final reloadedStore = await WebLocalStore.open(storage: storage);
      final reloadedGoals = await WebGoalsRepository(reloadedStore).listGoals();
      expect(reloadedGoals.length, 2);
      expect(reloadedGoals.first.id, 'goal-b');
      expect(reloadedGoals.first.isFeatured, isTrue);
      final reloadedA = reloadedGoals.firstWhere((g) => g.id == 'goal-a');
      expect(reloadedA.savedMinor, 100000);
      expect(reloadedA.futureMe?.revealedAt, isNotNull);
    });

    test('supports cross-currency deposit, idempotency, reversal, history, and export', () async {
      final now = DateTime.utc(2026, 12, 1, 12);
      final goal = SavingsGoal(
        id: 'goal-uzs',
        name: 'Резерв',
        targetMinor: 20000000, // 20,000,000 UZS
        savedMinor: 0,
        currency: CurrencyDto.uzs,
        isFeatured: true,
        createdAt: now,
        updatedAt: now,
      );
      await goalsRepo.createGoal(goal);

      final rateSnapshot = ExchangeRateSnapshot(
        sourceCurrency: CurrencyDto.usd,
        targetCurrency: CurrencyDto.uzs,
        rateNumerator: 12850,
        rateDenominator: 1,
        rateDisplay: '1 USD = 12 850 UZS',
        providerId: 'cbu_uz',
        providerLabel: 'ЦБ Узбекистана',
        isOfficial: true,
        isTestFixture: false,
        effectiveAt: now,
        retrievedAt: now,
      );

      final deposit = await txRepo.recordCrossCurrencyDeposit(
        goalId: 'goal-uzs',
        rawAmount: '100',
        originalCurrency: CurrencyDto.usd,
        rateSnapshot: rateSnapshot,
        rawNote: 'Сотка в резерв',
        idempotencyKey: 'idem-usd-1',
        engine: engine,
        timestamp: now.add(const Duration(minutes: 1)),
      );
      expect(deposit.wasDuplicate, isFalse);
      expect(deposit.updatedGoal.savedMinor, 1285000);

      // Idempotency check.
      final duplicate = await txRepo.recordCrossCurrencyDeposit(
        goalId: 'goal-uzs',
        rawAmount: '100',
        originalCurrency: CurrencyDto.usd,
        rateSnapshot: rateSnapshot,
        idempotencyKey: 'idem-usd-1',
        engine: engine,
      );
      expect(duplicate.wasDuplicate, isTrue);
      expect(duplicate.updatedGoal.savedMinor, 1285000);

      // Reversal check.
      final reversal = await txRepo.reverseTransaction(
        goalId: 'goal-uzs',
        targetTransactionId: deposit.transaction.id,
        idempotencyKey: 'idem-rev-1',
        engine: engine,
        timestamp: now.add(const Duration(minutes: 2)),
      );
      expect(reversal.updatedGoal.savedMinor, 0);

      // History queries.
      expect(await historyRepo.hasAnyTransactions(), isTrue);
      final page = await historyRepo.loadPage(const HistoryFilter());
      expect(page.entries.length, 2);
      final found = await historyRepo.findEntry(deposit.transaction.id);
      expect(found, isNotNull);
      expect(found!.goalName, 'Резерв');
      final summary = await historyRepo.summarize(const HistoryFilter());
      expect(summary.single.netMinor.toInt(), 0);

      // JSON export schema v2.
      final doc = await exportService.buildDocument();
      expect(doc['format'], 'nexus-pig-export');
      expect(doc['schema_version'], 2);
      expect((doc['app']! as Map<String, Object?>)['database_schema'], 'indexeddb-v2');
      expect((doc['goals']! as List).length, 1);
      expect((doc['transactions']! as List).length, 2);
    });
  });
}
