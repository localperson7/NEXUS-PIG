import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/features/web/web_exchange_rate_provider.dart';
import 'package:nexus_pig/features/web/web_local_persistence.dart';
import 'package:nexus_pig/features/web/web_savings_engine.dart';
import 'package:nexus_pig/features/web/web_savings_planner_engine.dart';
import 'package:nexus_pig/features/web/web_storage_bridge_stub.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

void main() {
  group('Stage 10 Web Migration, IndexedDB, Planner & Exchange Rates', () {
    test('safely migrates localStorage nexus_pig_store_v1 to IndexedDB and keeps backup', () async {
      final storage = PlatformWebStorage();
      final legacyPayload = <String, Object?>{
        'schema_version': 1,
        'goals': <Object?>[
          <String, Object?>{
            'id': 'g-1',
            'name': 'MacBook',
            'target_minor': '100000',
            'saved_minor': '25000',
            'currency': 'USD',
            'deadline_iso': '2026-12-31',
            'image_ref': null,
            'is_featured': true,
            'created_at_ms': 1764500000000,
            'updated_at_ms': 1764500000000,
          },
        ],
        'transactions': <Object?>[
          <String, Object?>{
            'id': 'tx-1',
            'goal_id': 'g-1',
            'kind': 'deposit',
            'amount_minor': '25000',
            'currency': 'USD',
            'note': 'Первый взнос',
            'created_at_ms': 1764500000000,
          },
        ],
        'future_me_letters': <String, Object?>{
          'g-1': <String, Object?>{
            'body': 'Ура!',
            'created_at_ms': 1764500000000,
            'updated_at_ms': 1764500000000,
            'revealed_at_ms': null,
          },
        },
        'exchange_rates': const <Object?>[],
        'settings': <String, String>{AppSettings.colorThemeKey: 'ocean'},
      };
      final rawLegacy = jsonEncode(legacyPayload);
      storage.setItem(WebLocalStore.storageKey, rawLegacy);

      // 1. Simulate interrupted migration before meta commit.
      storage.failBeforeMetaCommit = true;
      await expectLater(
        WebLocalStore.open(storage: storage),
        throwsA(isA<WebStorageMigrationException>()),
      );
      // Original localStorage backup MUST survive intact!
      expect(storage.getItem(WebLocalStore.storageKey), rawLegacy);

      // 2. Retry migration cleanly.
      final store = await WebLocalStore.open(storage: storage);
      final goals = await WebGoalsRepository(store).listGoals();
      expect(goals.length, 1);
      expect(goals.single.name, 'MacBook');
      expect(goals.single.savedMinor, 25000);
      expect(goals.single.futureMe, isNotNull);

      final settings = SettingsController(
        repository: WebSettingsRepository(store),
      );
      await settings.load();
      expect(settings.settings.colorTheme, NexusThemeId.ocean);

      // Original localStorage backup is still preserved.
      expect(storage.getItem(WebLocalStore.storageKey), rawLegacy);

      // 3. Reopening uses IndexedDB and ignores stale localStorage.
      await WebGoalsRepository(store).createGoal(
        SavingsGoal(
          id: 'g-2',
          name: 'Отпуск',
          targetMinor: 5000000,
          savedMinor: 0,
          currency: CurrencyDto.uzs,
          isFeatured: false,
          createdAt: DateTime.utc(2026, 12, 2),
          updatedAt: DateTime.utc(2026, 12, 2),
        ),
      );
      final reopened = await WebLocalStore.open(storage: storage);
      expect((await WebGoalsRepository(reopened).listGoals()).length, 2);
    });

    test('rolls back in-memory state on IndexedDB write failure', () async {
      final storage = PlatformWebStorage();
      final store = await WebLocalStore.open(storage: storage);
      final goalsRepo = WebGoalsRepository(store);

      await goalsRepo.createGoal(
        SavingsGoal(
          id: 'g-ok',
          name: 'Резерв',
          targetMinor: 1000000,
          savedMinor: 0,
          currency: CurrencyDto.uzs,
          isFeatured: true,
          createdAt: DateTime.utc(2026, 12, 1),
          updatedAt: DateTime.utc(2026, 12, 1),
        ),
      );

      storage.failNextWrite = true;
      await expectLater(
        goalsRepo.createGoal(
          SavingsGoal(
            id: 'g-fail',
            name: 'Сбой',
            targetMinor: 500000,
            savedMinor: 0,
            currency: CurrencyDto.uzs,
            isFeatured: false,
            createdAt: DateTime.utc(2026, 12, 2),
            updatedAt: DateTime.utc(2026, 12, 2),
          ),
        ),
        throwsA(isA<WebStorageWriteException>()),
      );

      // Memory must match persisted IndexedDB (only g-ok exists).
      final list = await goalsRepo.listGoals();
      expect(list.map((g) => g.id).toList(), ['g-ok']);
    });

    test('WebSavingsPlanRepository persists plans, revisions, deposits/withdrawals, and exports v2 JSON', () async {
      final storage = PlatformWebStorage();
      final store = await WebLocalStore.open(storage: storage);
      const engine = WebSavingsEngine();
      const plannerEngine = WebSavingsPlannerEngine();
      final goalsRepo = WebGoalsRepository(store);
      final txRepo = WebTransactionsRepository(store);
      final planRepo = WebSavingsPlanRepository(store, engine: plannerEngine);

      final today = DateTime.utc(2026, 3, 1);
      final deadline = DateTime.utc(2026, 3, 22);
      await goalsRepo.createGoalWithLetter(
        SavingsGoal(
          id: 'g-plan',
          name: 'Велосипед',
          targetMinor: 1000,
          savedMinor: 0,
          currency: CurrencyDto.uzs,
          deadline: deadline,
          isFeatured: true,
          createdAt: today,
          updatedAt: today,
        ),
        const FutureMeEdit('Крути педали!'),
      );

      final ctx1 = await planRepo.load('g-plan');
      final rec1 = plannerEngine.calculatePlan(
        PlannerInputDto(
          targetMinor: ctx1.targetMinor,
          savedMinor: ctx1.savedMinor,
          currency: ctx1.currency,
          today: 20260301,
          startDate: 20260301,
          deadline: 20260322,
          frequency: PlannerFrequencyDto.weekly,
        ),
      );
      expect(rec1.regularMinor.toInt(), 250);

      final saved1 = await planRepo.save(
        expected: ctx1,
        now: today,
        startDate: today,
        deadline: deadline,
        frequency: PlannerFrequencyDto.weekly,
        originalRegularMinor: rec1.regularMinor.toInt(),
        updateGoalDeadline: false,
      );
      expect(saved1.revision, 1);

      // Deposit 400 UZS -> remaining 600 / 3 = 200 UZS.
      await txRepo.recordTransaction(
        goalId: 'g-plan',
        kind: TransactionKindDto.deposit,
        rawAmount: '400',
        requestedCurrency: CurrencyDto.uzs,
        idempotencyKey: 'tx-dep-1',
        engine: engine,
        timestamp: today.add(const Duration(hours: 1)),
      );
      // Withdraw 100 UZS -> remaining 700 / 3 = 234 UZS.
      await txRepo.recordTransaction(
        goalId: 'g-plan',
        kind: TransactionKindDto.withdrawal,
        rawAmount: '100',
        requestedCurrency: CurrencyDto.uzs,
        idempotencyKey: 'tx-wd-1',
        engine: engine,
        timestamp: today.add(const Duration(hours: 2)),
      );

      // Reopen store ("restart browser") and verify plan + ledger events persist.
      final restartedStore = await WebLocalStore.open(storage: storage);
      final restartedPlanRepo = WebSavingsPlanRepository(
        restartedStore,
        engine: plannerEngine,
      );
      final ctx2 = await restartedPlanRepo.load('g-plan');
      expect(ctx2.plan, isNotNull);
      expect(ctx2.plan!.revision, 1);
      expect(ctx2.savedMinor, 300);
      expect(ctx2.transactions.length, 2);

      // Save revision 2 with updated deadline.
      final newDeadline = DateTime.utc(2026, 3, 29);
      final rec2 = plannerEngine.calculatePlan(
        PlannerInputDto(
          targetMinor: ctx2.targetMinor,
          savedMinor: ctx2.savedMinor,
          currency: ctx2.currency,
          today: 20260301,
          startDate: 20260301,
          deadline: 20260329,
          frequency: PlannerFrequencyDto.weekly,
        ),
      );
      final saved2 = await restartedPlanRepo.save(
        expected: ctx2,
        now: today,
        startDate: today,
        deadline: newDeadline,
        frequency: PlannerFrequencyDto.weekly,
        originalRegularMinor: rec2.regularMinor.toInt(),
        updateGoalDeadline: true,
      );
      expect(saved2.revision, 2);
      expect((await restartedPlanRepo.history('g-plan')).length, 2);

      final exportService = WebExportService(
        restartedStore,
        appInfo: const AppInfo(
          version: '1.0.0',
          buildNumber: '1',
          rustCoreVersion: 'web-dart-bigint-1.0.0',
        ),
      );
      final doc = await exportService.buildDocument();
      expect((doc['app']! as Map<String, Object?>)['database_schema'], 'indexeddb-v1');
      expect((doc['savings_plans']! as List).length, 2);
      expect((doc['future_me_letters']! as List).length, 1);
    });

    test('WebCbuExchangeRateProvider handles valid, malformed, and offline cache fallback', () async {
      final storage = PlatformWebStorage();
      final store = await WebLocalStore.open(storage: storage);
      const engine = WebSavingsEngine();
      final cache = WebExchangeRateCache(store);

      final okProvider = WebCbuExchangeRateProvider(
        rawJsonFetcher: () async => jsonEncode([
          {'Ccy': 'USD', 'Nominal': '1', 'Rate': '12850.00', 'Date': '01.12.2026'},
          {'Ccy': 'EUR', 'Nominal': '1', 'Rate': '13610.50', 'Date': '01.12.2026'},
        ]),
      );
      final controller = ExchangeRateController(
        provider: okProvider,
        cache: cache,
        engine: engine,
      );
      final refreshed = await controller.refreshRates();
      expect(refreshed, isTrue);
      expect(controller.cachedRates.length, 6);

      // Simulate malformed response -> explicit failure, cached rates preserved!
      final badController = ExchangeRateController(
        provider: WebCbuExchangeRateProvider(
          rawJsonFetcher: () async => '{bad json',
        ),
        cache: cache,
        engine: engine,
      );
      await badController.loadCached();
      expect(badController.cachedRates.length, 6);
      final ok = await badController.refreshRates();
      expect(ok, isFalse);
      expect(badController.lastError, isNotNull);
      expect(badController.cachedRates.length, 6);
    });
  });
}
