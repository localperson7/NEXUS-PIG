import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/exchange/data/cbu_exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/data/sqlite_exchange_rate_cache.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;

String _resolveRustLibraryPath() {
  final fileName = Platform.isLinux
      ? 'libnexus_pig_core.so'
      : Platform.isMacOS
      ? 'libnexus_pig_core.dylib'
      : 'nexus_pig_core.dll';

  final candidates = <String>[
    '${Directory.current.path}/rust/target/debug/$fileName',
    '${Directory.current.path}/../rust/target/debug/$fileName',
  ];

  for (final candidate in candidates) {
    if (File(candidate).existsSync()) {
      return candidate;
    }
  }

  throw StateError(
    'Could not find compiled Rust shared library ($fileName). '
    'Run `cargo build` inside `rust/` first. Checked: $candidates',
  );
}

const String _sampleCbuJsonDay1 = '''
[
  {
    "id": 69,
    "Code": "840",
    "Ccy": "USD",
    "CcyNm_RU": "Доллар США",
    "CcyNm_UZ": "AQSH dollari",
    "CcyNm_EN": "US Dollar",
    "Nominal": "1",
    "Rate": "12017.70",
    "Diff": "12.50",
    "Date": "15.04.2026"
  },
  {
    "id": 21,
    "Code": "978",
    "Ccy": "EUR",
    "CcyNm_RU": "Евро",
    "CcyNm_UZ": "EVRO",
    "CcyNm_EN": "Euro",
    "Nominal": "1",
    "Rate": "13179.81",
    "Diff": "-4.10",
    "Date": "15.04.2026"
  }
]
''';

const String _sampleCbuJsonDay2 = '''
[
  {
    "id": 69,
    "Code": "840",
    "Ccy": "USD",
    "Nominal": "1",
    "Rate": "13000.00",
    "Date": "16.04.2026"
  },
  {
    "id": 21,
    "Code": "978",
    "Ccy": "EUR",
    "Nominal": "1",
    "Rate": "14300.00",
    "Date": "16.04.2026"
  }
]
''';

void main() {
  const engine = RustSavingsEngine();

  setUpAll(() async {
    final libPath = _resolveRustLibraryPath();
    await RustLib.init(externalLibrary: ExternalLibrary.open(libPath));
    GoalsDatabase.ensurePlatformFactoryInitialized();
  });

  group('CBU HTTP response limit', () {
    const limit = 1024 * 1024;
    late HttpServer server;
    late CbuExchangeRateProvider provider;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      provider = CbuExchangeRateProvider(
        endpoint: Uri.http('127.0.0.1:${server.port}', '/rates'),
      );
    });

    final oversized = isA<ExchangeRateFetchException>().having(
      (error) => error.message,
      'message',
      'Ответ сервера ЦБ РУз превышает допустимый размер.',
    );

    test('accepts valid UTF-8 JSON at exactly 1 MiB', () async {
      final fixture = utf8.encode(_sampleCbuJsonDay1);
      server.listen((request) async {
        final response = request.response
          ..contentLength = limit
          ..add(fixture)
          ..add(List.filled(limit - fixture.length, 32));
        await response.close();
      });

      final rates = await provider.fetchAllPairs(engine);
      expect(rates, hasLength(6));
    });

    test(
      'rejects a declared oversized response before reading its body',
      () async {
        server.listen((request) {
          final response = request.response
            ..contentLength = limit + 1
            ..bufferOutput = false;
          response.done.ignore();
          response
            ..write('[')
            ..flush().ignore();
        });

        await expectLater(provider.fetchAllPairs(engine), throwsA(oversized));
      },
    );

    test(
      'rejects a chunked stream before its terminating chunk arrives',
      () async {
        server.listen((request) {
          final response = request.response..bufferOutput = false;
          response.done.ignore();
          response
            ..add(List.filled(limit, 32))
            ..write(' ')
            ..flush().ignore();
          // Deliberately leave the body open. A post-download check would time out.
        });

        await expectLater(provider.fetchAllPairs(engine), throwsA(oversized));
      },
    );
  });

  group('Stage 04 SQLite v3 migration, CBU provider, caching & cross-currency ledger', () {
    late Directory tempDir;
    late String dbPath;
    late GoalsDatabase database;
    late SqliteGoalsRepository goalsRepository;
    late SqliteTransactionsRepository transactionsRepository;
    late SqliteExchangeRateCache rateCache;
    late LocalGoalImageStore imageStore;
    late DateTime fakeNow;
    late GoalsController goalsController;
    late String activeCbuPayload;
    late bool failNextFetch;
    late ExchangeRateController rateController;

    Future<void> openStack() async {
      database = await GoalsDatabase.open(customPath: dbPath);
      goalsRepository = SqliteGoalsRepository(database);
      transactionsRepository = SqliteTransactionsRepository(database);
      rateCache = SqliteExchangeRateCache(database);
      imageStore = LocalGoalImageStore(baseDirectory: tempDir);
      goalsController = GoalsController(
        repository: goalsRepository,
        transactionsRepository: transactionsRepository,
        imageStore: imageStore,
        engine: engine,
        clock: () => fakeNow,
      );
      final provider = CbuExchangeRateProvider(
        rawJsonFetcher: () async {
          if (failNextFetch) {
            throw const SocketException('Simulated offline device');
          }
          return activeCbuPayload;
        },
        clock: () => fakeNow,
      );
      rateController = ExchangeRateController(
        provider: provider,
        cache: rateCache,
        engine: engine,
        clock: () => fakeNow,
      );
      await goalsController.load();
      await rateController.loadCached();
    }

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('nexus_pig_stage04_');
      dbPath = p.join(tempDir.path, 'goals_v3.db');
      fakeNow = DateTime.utc(2026, 4, 15, 10, 0, 0);
      activeCbuPayload = _sampleCbuJsonDay1;
      failNextFetch = false;
      await openStack();
    });

    tearDown(() async {
      goalsController.dispose();
      rateController.dispose();
      await goalsRepository.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'coalesces overlapping refreshes, including a listener re-entry',
      () async {
        final pending = Completer<String>();
        var requests = 0;
        final controller = ExchangeRateController(
          provider: CbuExchangeRateProvider(
            rawJsonFetcher: () {
              requests++;
              return pending.future;
            },
          ),
          cache: rateCache,
          engine: engine,
        );
        addTearDown(controller.dispose);
        Future<bool>? listenerRefresh;
        controller.addListener(() {
          if (controller.isRefreshing) {
            listenerRefresh ??= controller.refreshRates();
          }
        });

        final first = controller.refreshRates();
        expect(listenerRefresh, same(first));
        expect(controller.refreshRates(), same(first));
        expect(controller.isRefreshing, isTrue);
        await Future<void>.value();
        expect(requests, 1);
        expect(controller.refreshRates(), same(first));

        pending.complete(_sampleCbuJsonDay1);
        expect(await first, isTrue);
        expect(controller.isRefreshing, isFalse);
        expect(controller.lastError, isNull);
        expect(await rateCache.loadAll(), hasLength(6));
      },
    );

    test('shares failure, retains the cache and coalesces a retry', () async {
      expect(await rateController.refreshRates(), isTrue);
      final cached = await rateCache.loadAll();
      var pending = Completer<String>();
      var requests = 0;
      final controller = ExchangeRateController(
        provider: CbuExchangeRateProvider(
          rawJsonFetcher: () {
            requests++;
            return pending.future;
          },
        ),
        cache: rateCache,
        engine: engine,
      );
      addTearDown(controller.dispose);
      await controller.loadCached();

      final first = controller.refreshRates();
      final second = controller.refreshRates();
      const error = ExchangeRateFetchException('Нет подключения');
      final failures = Future.wait([first, second]);
      await Future<void>.value();
      expect(requests, 1);
      pending.completeError(error);
      expect(await failures, [false, false]);
      expect(controller.lastError, error.message);
      expect(controller.isRefreshing, isFalse);
      expect(controller.cachedRates, cached);
      expect(await rateCache.loadAll(), cached);

      pending = Completer<String>();
      final retry = controller.refreshRates();
      expect(retry, isNot(same(first)));
      expect(controller.refreshRates(), same(retry));
      await Future<void>.value();
      expect(requests, 2);
      pending.complete(_sampleCbuJsonDay2);
      expect(await retry, isTrue);
      expect(controller.isRefreshing, isFalse);
      expect(controller.lastError, isNull);
      expect(controller.latestEffectiveAt, DateTime.utc(2026, 4, 16));
    });

    test('1. upgrades a real v2 SQLite database through v3 and v4 preserving legacy transactions with NULL rate columns', () async {
      final v2Path = p.join(tempDir.path, 'legacy_v2.db');

      // Manually construct a genuine Stage 03 v2 database.
      final v2Db = await sqflite.openDatabase(
        v2Path,
        version: 2,
        onConfigure: (sqflite.Database db) async {
          await db.execute('PRAGMA foreign_keys = ON;');
        },
        onCreate: (sqflite.Database db, int version) async {
          await db.execute('''
              CREATE TABLE goals (
                id TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL,
                target_minor INTEGER NOT NULL CHECK(target_minor > 0),
                saved_minor INTEGER NOT NULL DEFAULT 0 CHECK(saved_minor >= 0),
                currency TEXT NOT NULL CHECK(currency IN ('UZS', 'USD', 'EUR')),
                deadline_iso TEXT,
                image_ref TEXT,
                is_featured INTEGER NOT NULL DEFAULT 0 CHECK(is_featured IN (0, 1)),
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
              );
            ''');
          await db.execute('''
              CREATE TABLE transactions (
                id TEXT PRIMARY KEY NOT NULL,
                goal_id TEXT NOT NULL REFERENCES goals(id) ON DELETE CASCADE,
                kind TEXT NOT NULL CHECK(kind IN ('deposit', 'withdrawal')),
                amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
                currency TEXT NOT NULL CHECK(currency IN ('UZS', 'USD', 'EUR')),
                note TEXT,
                created_at_ms INTEGER NOT NULL,
                reversed_transaction_id TEXT REFERENCES transactions(id),
                idempotency_key TEXT UNIQUE
              );
            ''');
        },
      );

      final t0 = DateTime.utc(2026, 4, 1, 9, 0, 0).millisecondsSinceEpoch;
      await v2Db.insert('goals', <String, Object?>{
        'id': 'goal-v2-uzs',
        'name': 'Google Pixel 11 Pro',
        'target_minor': 17000000,
        'saved_minor': 1000000,
        'currency': 'UZS',
        'deadline_iso': '2027-03-15',
        'image_ref': 'pixel.png',
        'is_featured': 1,
        'created_at_ms': t0,
        'updated_at_ms': t0,
      });
      await v2Db.insert('transactions', <String, Object?>{
        'id': 'tx-v2-legacy-1',
        'goal_id': 'goal-v2-uzs',
        'kind': 'deposit',
        'amount_minor': 1000000,
        'currency': 'UZS',
        'note': 'Старое пополнение v2',
        'created_at_ms': t0,
        'reversed_transaction_id': null,
        'idempotency_key': 'legacy-key-1',
      });
      await v2Db.close();

      // Open with the current schema, applying all intermediate migrations.
      final migratedDb = await GoalsDatabase.open(customPath: v2Path);
      addTearDown(migratedDb.close);

      final versionRows = await migratedDb.rawDatabase.rawQuery(
        'PRAGMA user_version;',
      );
      expect(
        sqflite.Sqflite.firstIntValue(versionRows),
        GoalsDatabase.schemaVersion,
      );

      final migratedGoalsRepo = SqliteGoalsRepository(migratedDb);
      final migratedTxRepo = SqliteTransactionsRepository(migratedDb);
      final migratedCache = SqliteExchangeRateCache(migratedDb);
      final migratedGoalsCtrl = GoalsController(
        repository: migratedGoalsRepo,
        transactionsRepository: migratedTxRepo,
        imageStore: imageStore,
        engine: engine,
        clock: () => fakeNow,
      );
      addTearDown(migratedGoalsCtrl.dispose);
      await migratedGoalsCtrl.load();

      // Legacy goal & transaction survived untouched with NULL rate metadata.
      expect(migratedGoalsCtrl.goals.length, 1);
      final legacyGoal = migratedGoalsCtrl.goals.single;
      expect(legacyGoal.id, 'goal-v2-uzs');
      expect(legacyGoal.savedMinor, 1000000);
      expect(legacyGoal.deadline, DateTime.utc(2027, 3, 15));
      expect(legacyGoal.imagePath, 'pixel.png');

      final legacyTxs = migratedGoalsCtrl.recentTransactionsForGoal(
        'goal-v2-uzs',
      );
      expect(legacyTxs.length, 1);
      final legacyTx = legacyTxs.single;
      expect(legacyTx.id, 'tx-v2-legacy-1');
      expect(legacyTx.isCrossCurrency, isFalse);
      expect(legacyTx.originalAmountMinor, isNull);
      expect(legacyTx.originalCurrency, isNull);
      expect(legacyTx.rateNumerator, isNull);
      expect(legacyTx.rateDenominator, isNull);
      expect(legacyTx.rateDisplay, isNull);
      expect(legacyTx.rateProvider, isNull);
      expect(legacyTx.rateEffectiveAt, isNull);
      expect(legacyTx.rateRetrievedAt, isNull);

      // Fetch CBU rates into migrated DB and commit a new cross-currency deposit.
      final cbuProvider = CbuExchangeRateProvider(
        rawJsonFetcher: () async => _sampleCbuJsonDay1,
        clock: () => fakeNow,
      );
      final pairs = await cbuProvider.fetchAllPairs(engine);
      await migratedCache.saveAll(pairs);
      final usdToUzs = await migratedCache.getPair(
        CurrencyDto.usd,
        CurrencyDto.uzs,
      );
      expect(usdToUzs, isNotNull);

      final crossResult = await migratedGoalsCtrl.recordCrossCurrencyDeposit(
        goalId: 'goal-v2-uzs',
        rawAmount: '50.00',
        originalCurrency: CurrencyDto.usd,
        rateSnapshot: usdToUzs!,
        rawNote: 'Долларовый взнос после миграции',
      );
      expect(
        crossResult.updatedGoal.savedMinor,
        1600885,
      ); // 1_000_000 + 600_885
      expect(crossResult.transaction.isCrossCurrency, isTrue);
      expect(crossResult.transaction.originalAmountMinor, 5000);
      expect(crossResult.transaction.originalCurrency, CurrencyDto.usd);
    });

    test('2. CbuExchangeRateProvider parses official CBU JSON into all 6 Rust rational pairs and safely rejects malformed/timeout/missing payloads', () async {
      final provider = CbuExchangeRateProvider(
        rawJsonFetcher: () async => _sampleCbuJsonDay1,
        clock: () => fakeNow,
      );

      final snapshots = await provider.fetchAllPairs(engine);
      expect(snapshots.length, 6);

      final usdToUzs = snapshots.firstWhere(
        (s) =>
            s.sourceCurrency == CurrencyDto.usd &&
            s.targetCurrency == CurrencyDto.uzs,
      );
      expect(usdToUzs.providerId, CbuExchangeRateProvider.cbuProviderId);
      expect(usdToUzs.providerLabel, CbuExchangeRateProvider.cbuProviderLabel);
      expect(usdToUzs.isOfficial, isTrue);
      expect(usdToUzs.isTestFixture, isFalse);
      expect(usdToUzs.effectiveAt, DateTime.utc(2026, 4, 15));
      expect(usdToUzs.retrievedAt, fakeNow);
      expect(
        engine.convertMinorAmount(
          amountMinor: 5000,
          sourceCurrency: CurrencyDto.usd,
          targetCurrency: CurrencyDto.uzs,
          rateNumerator: usdToUzs.rateNumerator,
          rateDenominator: usdToUzs.rateDenominator,
        ),
        600885,
      );

      // Malformed JSON
      final malformedProvider = CbuExchangeRateProvider(
        rawJsonFetcher: () async => '{not valid json',
      );
      await expectLater(
        () => malformedProvider.fetchAllPairs(engine),
        throwsA(isA<ExchangeRateFetchException>()),
      );

      // Missing EUR
      final missingEurProvider = CbuExchangeRateProvider(
        rawJsonFetcher: () async => '[{"Ccy":"USD","Nominal":"1","Rate":"12017.70","Date":"15.04.2026"}]',
      );
      await expectLater(
        () => missingEurProvider.fetchAllPairs(engine),
        throwsA(isA<ExchangeRateFetchException>()),
      );

      // A nominal must be positive. Non-unit nominal is covered separately.
      final badNominalProvider = CbuExchangeRateProvider(
        rawJsonFetcher: () async => '''[
            {"Ccy":"USD","Nominal":"0","Rate":"120177.00","Date":"15.04.2026"},
            {"Ccy":"EUR","Nominal":"1","Rate":"13179.81","Date":"15.04.2026"}
          ]''',
      );
      await expectLater(
        () => badNominalProvider.fetchAllPairs(engine),
        throwsA(isA<ExchangeRateFetchException>()),
      );

      // Timeout handling
      final timeoutProvider = CbuExchangeRateProvider(
        timeout: const Duration(milliseconds: 20),
        rawJsonFetcher: () async {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          return _sampleCbuJsonDay1;
        },
      );
      await expectLater(
        () => timeoutProvider.fetchAllPairs(engine),
        throwsA(isA<ExchangeRateFetchException>()),
      );
    });

    test('3. SQLite exchange_rates caching tracks fresh (<24h), cached (24..72h), stale (>=72h), unavailable, and offline fallback', () async {
      // Initially empty -> unavailable, convertGoalForDisplay returns null (never invents rates).
      expect(rateController.hasAnyCachedRates, isFalse);
      expect(
        rateController.freshnessFor(CurrencyDto.usd, CurrencyDto.uzs),
        RateFreshness.unavailable,
      );
      expect(rateController.rateFor(CurrencyDto.usd, CurrencyDto.uzs), isNull);
      expect(
        rateController.convertGoalForDisplay(
          progress: engine.computeGoalProgress(
            savedMinor: 0,
            targetMinor: 17000000,
            currency: CurrencyDto.uzs,
          ),
          displayCurrency: CurrencyDto.usd,
        ),
        isNull,
      );

      // Refresh from CBU -> fresh (<24h) and persisted to SQLite.
      final ok = await rateController.refreshRates();
      expect(ok, isTrue);
      expect(rateController.lastError, isNull);
      expect(rateController.cachedRates.length, 6);
      expect(
        rateController.freshnessFor(CurrencyDto.usd, CurrencyDto.uzs),
        RateFreshness.fresh,
      );

      // 23h59m -> still fresh
      fakeNow = fakeNow.add(const Duration(hours: 23, minutes: 59));
      expect(
        rateController.freshnessFor(CurrencyDto.usd, CurrencyDto.uzs),
        RateFreshness.fresh,
      );

      // 24h00m -> cached
      fakeNow = fakeNow.add(const Duration(minutes: 1));
      expect(
        rateController.freshnessFor(CurrencyDto.usd, CurrencyDto.uzs),
        RateFreshness.cached,
      );

      // 71h59m -> still cached
      fakeNow = fakeNow.add(const Duration(hours: 47, minutes: 59));
      expect(
        rateController.freshnessFor(CurrencyDto.usd, CurrencyDto.uzs),
        RateFreshness.cached,
      );

      // 72h00m -> stale
      fakeNow = fakeNow.add(const Duration(minutes: 1));
      expect(
        rateController.freshnessFor(CurrencyDto.usd, CurrencyDto.uzs),
        RateFreshness.stale,
      );

      // Offline refresh failure preserves cached rates intact!
      failNextFetch = true;
      final failedOk = await rateController.refreshRates();
      expect(failedOk, isFalse);
      expect(rateController.lastError, isNotNull);
      expect(rateController.cachedRates.length, 6);
      expect(
        rateController.rateFor(CurrencyDto.usd, CurrencyDto.uzs),
        isNotNull,
      );
    });

    test('4, 5 & 6. commits 50.00 USD into UZS goal (exact 600 885 UZS), preserves historical immutability after rate change, and reverses exact historical amount', () async {
      // Load Day 1 CBU rates (1 USD = 12 017.70 UZS).
      expect(await rateController.refreshRates(), isTrue);
      final day1UsdToUzs = rateController.rateFor(
        CurrencyDto.usd,
        CurrencyDto.uzs,
      )!;

      final goal = await goalsController.createGoal(
        rawName: 'Google Pixel 11 Pro',
        rawTargetAmount: '17 000 000',
        currency: CurrencyDto.uzs,
      );

      // Commit 50.00 USD -> exact 600 885 UZS credited.
      final deposit = await goalsController.recordCrossCurrencyDeposit(
        goalId: goal.id,
        rawAmount: '50.00',
        originalCurrency: CurrencyDto.usd,
        rateSnapshot: day1UsdToUzs,
        rawNote: 'Перевод в долларах',
      );
      expect(deposit.wasDuplicate, isFalse);
      expect(deposit.updatedGoal.savedMinor, 600885);
      expect(deposit.transaction.amountMinor, 600885);
      expect(deposit.transaction.currency, CurrencyDto.uzs);
      expect(deposit.transaction.isCrossCurrency, isTrue);
      expect(deposit.transaction.originalAmountMinor, 5000);
      expect(deposit.transaction.originalCurrency, CurrencyDto.usd);
      expect(deposit.transaction.rateNumerator, day1UsdToUzs.rateNumerator);
      expect(deposit.transaction.rateDenominator, day1UsdToUzs.rateDenominator);
      expect(deposit.transaction.rateDisplay, day1UsdToUzs.rateDisplay);
      expect(
        deposit.transaction.rateProvider,
        CbuExchangeRateProvider.cbuProviderLabel,
      );
      expect(deposit.transaction.rateEffectiveAt, DateTime.utc(2026, 4, 15));
      expect(deposit.transaction.rateRetrievedAt, fakeNow);

      // Day 2: official rate rises to 1 USD = 13 000.00 UZS!
      fakeNow = fakeNow.add(const Duration(days: 1));
      activeCbuPayload = _sampleCbuJsonDay2;
      expect(await rateController.refreshRates(), isTrue);

      // Historical immutability: goal balance and historical tx NEVER revalue!
      await goalsController.load();
      final reloadedGoal = goalsController.goals.single;
      expect(reloadedGoal.savedMinor, 600885);
      final historicalTx = goalsController
          .recentTransactionsForGoal(goal.id)
          .single;
      expect(historicalTx.amountMinor, 600885);
      expect(historicalTx.rateNumerator, day1UsdToUzs.rateNumerator);
      expect(historicalTx.rateDenominator, day1UsdToUzs.rateDenominator);

      // Meanwhile, display-only conversion uses the new Day 2 rate (13 000 UZS/USD):
      // 600 885 / 13 000 = 46.221923... -> 46.22 USD (4622 cents).
      final liveDisplayUsd = rateController.convertGoalForDisplay(
        progress: goalsController.progressForGoal(reloadedGoal),
        displayCurrency: CurrencyDto.usd,
      );
      expect(liveDisplayUsd, isNotNull);
      expect(liveDisplayUsd!.displayCurrency, CurrencyDto.usd);
      expect(liveDisplayUsd.savedMinor, 4622);

      // Historical reversal: reversing the Day 1 deposit on Day 2 reverses
      // EXACTLY 600 885 UZS (NOT 650 000 UZS at Day 2 rate)!
      fakeNow = fakeNow.add(const Duration(minutes: 5));
      final reversal = await goalsController.reverseTransaction(
        goalId: goal.id,
        targetTransactionId: deposit.transaction.id,
      );
      expect(reversal.transaction.isReversal, isTrue);
      expect(reversal.transaction.kind, TransactionKindDto.withdrawal);
      expect(reversal.transaction.amountMinor, 600885);
      expect(reversal.transaction.currency, CurrencyDto.uzs);
      expect(
        reversal.transaction.reversedTransactionId,
        deposit.transaction.id,
      );
      expect(reversal.updatedGoal.savedMinor, 0);
      expect(goalsController.featuredGoal?.savedMinor, 0);
    });

    test('7. supports withdrawal after cross-currency deposit, idempotency deduplication, and full restart persistence', () async {
      expect(await rateController.refreshRates(), isTrue);
      final usdToUzs = rateController.rateFor(
        CurrencyDto.usd,
        CurrencyDto.uzs,
      )!;

      final goal = await goalsController.createGoal(
        rawName: 'Ноутбук',
        rawTargetAmount: '10 000 000',
        currency: CurrencyDto.uzs,
      );

      const crossKey = 'cross-idem-001';
      final first = await goalsController.recordCrossCurrencyDeposit(
        goalId: goal.id,
        rawAmount: '50.00',
        originalCurrency: CurrencyDto.usd,
        rateSnapshot: usdToUzs,
        idempotencyKey: crossKey,
      );
      expect(first.wasDuplicate, isFalse);
      expect(first.updatedGoal.savedMinor, 600885);

      // Retry with same idempotencyKey -> deduplicated cleanly.
      final retry = await goalsController.recordCrossCurrencyDeposit(
        goalId: goal.id,
        rawAmount: '50.00',
        originalCurrency: CurrencyDto.usd,
        rateSnapshot: usdToUzs,
        idempotencyKey: crossKey,
      );
      expect(retry.wasDuplicate, isTrue);
      expect(retry.transaction.id, first.transaction.id);
      expect(retry.updatedGoal.savedMinor, 600885);

      // Withdraw 100 885 UZS -> leaves exact 500 000 UZS.
      fakeNow = fakeNow.add(const Duration(minutes: 10));
      final withdrawal = await goalsController.recordWithdrawal(
        goalId: goal.id,
        rawAmount: '100 885',
        rawNote: 'Частичное снятие',
      );
      expect(withdrawal.updatedGoal.savedMinor, 500000);

      // Simulate full app restart: close DB, reopen offline, verify everything survives.
      goalsController.dispose();
      rateController.dispose();
      await goalsRepository.close();
      expect(database.isOpen, isFalse);

      failNextFetch = true;
      await openStack();

      expect(goalsController.loadError, isNull);
      expect(goalsController.featuredGoal?.savedMinor, 500000);
      final recent = goalsController.recentTransactionsForGoal(goal.id);
      expect(recent.length, 2);
      expect(recent[0].kind, TransactionKindDto.withdrawal);
      expect(recent[0].amountMinor, 100885);
      expect(recent[1].isCrossCurrency, isTrue);
      expect(recent[1].amountMinor, 600885);
      expect(recent[1].originalAmountMinor, 5000);
      expect(recent[1].originalCurrency, CurrencyDto.usd);

      // Cached rates also survive full offline restart!
      expect(rateController.cachedRates.length, 6);
      final cachedPair = rateController.rateFor(
        CurrencyDto.usd,
        CurrencyDto.uzs,
      );
      expect(cachedPair, usdToUzs);
    });
  });
}
