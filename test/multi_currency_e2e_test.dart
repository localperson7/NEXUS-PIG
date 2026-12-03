import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/exchange/data/sqlite_exchange_rate_cache.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/exchange/presentation/widgets/display_currency_selector.dart';
import 'package:nexus_pig/features/exchange/presentation/widgets/exchange_rate_status_banner.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';
import 'package:nexus_pig/features/home/presentation/widgets/piggy_bank_visualizer.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/features/savings/presentation/widgets/recent_transactions_section.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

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

/// Deterministic test-fixture exchange-rate provider explicitly labeled
/// `'Тестовый курс · фикстура'` with zero live network calls.
class _FixtureExchangeRateProvider implements ExchangeRateProvider {
  _FixtureExchangeRateProvider({
    required this.usdToUzs,
    required this.eurToUzs,
    required this.effectiveAt,
    required this.retrievedAt,
    this.isOffline = false,
  });

  String usdToUzs;
  String eurToUzs;
  DateTime effectiveAt;
  DateTime retrievedAt;
  bool isOffline;

  @override
  String get providerId => 'test_fixture';

  @override
  String get providerLabel => 'Тестовый курс · фикстура';

  @override
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  ) async {
    if (isOffline) {
      throw const ExchangeRateFetchException(
        'Нет подключения к интернету. Используются сохранённые курсы.',
      );
    }

    final pairs = engine.buildCbuRatePairs(
      usdToUzs: usdToUzs,
      eurToUzs: eurToUzs,
    );

    return pairs
        .map(
          (pair) => ExchangeRateSnapshot(
            sourceCurrency: pair.sourceCurrency,
            targetCurrency: pair.targetCurrency,
            rateNumerator: pair.rateNumerator,
            rateDenominator: pair.rateDenominator,
            rateDisplay: pair.rateDisplay,
            providerId: providerId,
            providerLabel: providerLabel,
            isOfficial: false,
            isTestFixture: true,
            effectiveAt: effectiveAt,
            retrievedAt: retrievedAt,
          ),
        )
        .toList(growable: false);
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxAttempts = 120,
}) async {
  for (var i = 0; i < maxAttempts; i++) {
    if (condition()) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
  expect(condition(), isTrue, reason: 'Timed out waiting for async UI state.');
}

Future<void> _clearSnackBars(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
}

void main() {
  const rustEngine = RustSavingsEngine();

  setUpAll(() async {
    final libPath = _resolveRustLibraryPath();
    await RustLib.init(externalLibrary: ExternalLibrary.open(libPath));
    GoalsDatabase.ensurePlatformFactoryInitialized();
  });

  group('Stage 04 Multi-Currency E2E QA & Validation Suite', () {
    testWidgets(
      '1. Full 12-Step Core E2E Scenario: cross-currency deposit, restart, Day 2 display conversion, and historical-rate reversal',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        var fakeNow = DateTime.utc(2026, 4, 15, 10, 0, 0);
        final provider = _FixtureExchangeRateProvider(
          usdToUzs: '12017.70',
          eurToUzs: '13179.81',
          effectiveAt: DateTime.utc(2026, 4, 15),
          retrievedAt: fakeNow,
        );

        late Directory tempDir;
        late String dbPath;
        late GoalsDatabase database;
        late SqliteGoalsRepository goalsRepo;
        late SqliteTransactionsRepository txRepo;
        late SqliteExchangeRateCache rateCache;
        late GoalsController goalsController;
        late ExchangeRateController rateController;

        Future<void> openStack({bool refreshFromProvider = false}) async {
          database = await GoalsDatabase.open(customPath: dbPath);
          goalsRepo = SqliteGoalsRepository(database);
          txRepo = SqliteTransactionsRepository(database);
          rateCache = SqliteExchangeRateCache(database);
          goalsController = GoalsController(
            repository: goalsRepo,
            transactionsRepository: txRepo,
            imageStore: LocalGoalImageStore(baseDirectory: tempDir),
            engine: rustEngine,
            clock: () => fakeNow,
          );
          rateController = ExchangeRateController(
            provider: provider,
            cache: rateCache,
            engine: rustEngine,
            clock: () => fakeNow,
          );
          await goalsController.load();
          await rateController.loadCached();
          if (refreshFromProvider) {
            await rateController.refreshRates();
          }
        }

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp(
            'nexus_pig_stage04_e2e_12step_',
          );
          dbPath = p.join(tempDir.path, 'stage04_12step.db');
          await openStack(refreshFromProvider: true);
        });

        var cleanedUp = false;
        addTearDown(() async {
          if (cleanedUp) return;
          cleanedUp = true;
          await tester.runAsync(() async {
            goalsController.dispose();
            rateController.dispose();
            await goalsRepo.close();
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        await tester.pumpWidget(
          NexusPigApp(
            controller: goalsController,
            exchangeRateController: rateController,
          ),
        );
        await tester.pumpAndSettle();

        // Step 1: Create the 17 000 000 UZS goal through Goal Studio.
        final createGoalButton = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Создать цель'),
        );
        await tester.ensureVisible(createGoalButton);
        await tester.tap(createGoalButton);
        await tester.pumpAndSettle();

        final goalStudio = find.byType(GoalStudioScreen);
        final goalFields = find.descendant(
          of: goalStudio,
          matching: find.byType(TextFormField),
        );
        await tester.enterText(goalFields.at(0), 'Google Pixel 11 Pro');
        await tester.enterText(goalFields.at(1), '17 000 000');
        final submitGoal = find.descendant(
          of: goalStudio,
          matching: find.widgetWithText(FilledButton, 'Создать цель'),
        );
        await tester.ensureVisible(submitGoal);
        await tester.tap(submitGoal);
        await _pumpUntil(
          tester,
          () =>
              goalsController.featuredGoal != null &&
              goalStudio.evaluate().isEmpty,
        );
        expect(goalsController.featuredGoal?.targetMinor, 17000000);
        expect(goalsController.featuredGoal?.currency, CurrencyDto.uzs);

        var piggy = tester.widget<PiggyBankVisualizer>(
          find.byType(PiggyBankVisualizer),
        );
        expect(piggy.clampedProgressBps, 0);

        // ---------------------------------------------------------------------
        // Steps 2–4: Open + Добавить деньги -> switch to USD -> enter 50.00 ->
        //            verify 600 885 UZS preview -> confirm & verify Home/Ledger
        // ---------------------------------------------------------------------
        final addMoneyBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Добавить деньги'),
        );
        await tester.ensureVisible(addMoneyBtn);
        await tester.tap(addMoneyBtn);
        await tester.pumpAndSettle();

        // Switch contribution currency inside the sheet to USD.
        final sheetUsdSegment = find.descendant(
          of: find.byType(DisplayCurrencySelector).last,
          matching: find.text('USD'),
        );
        await tester.ensureVisible(sheetUsdSegment);
        await tester.tap(sheetUsdSegment);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).at(0), '50.00');
        await tester.pumpAndSettle();

        // Verify exact Rust preview (50.00 USD * 12017.70 = 600 885 UZS).
        expect(find.text('600 885 UZS'), findsOneWidget);
        expect(find.textContaining('Тестовый курс · фикстура'), findsOneWidget);

        final confirmCrossBtn = find.widgetWithText(
          FilledButton,
          'Подтвердить и пополнить',
        );
        await tester.ensureVisible(confirmCrossBtn);
        await tester.tap(confirmCrossBtn);
        await _pumpUntil(
          tester,
          () =>
              goalsController.featuredGoal?.savedMinor == 600885 &&
              find
                  .widgetWithText(FilledButton, 'Подтвердить и пополнить')
                  .evaluate()
                  .isEmpty,
        );

        piggy = tester.widget<PiggyBankVisualizer>(
          find.byType(PiggyBankVisualizer),
        );
        expect(piggy.clampedProgressBps, 353);
        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('600 885'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(RecentTransactionsSection),
            matching: find.text('+600 885 UZS'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(RecentTransactionsSection),
            matching: find.textContaining('из 50.00 USD'),
          ),
          findsOneWidget,
        );

        final pixelGoalId = goalsController.featuredGoal!.id;

        // ---------------------------------------------------------------------
        // Steps 5–6: Close DB & reopen at exact same file path (app restart)
        // ---------------------------------------------------------------------
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          goalsController.dispose();
          rateController.dispose();
          await goalsRepo.close();
          expect(database.isOpen, isFalse);

          await openStack(refreshFromProvider: false);
        });

        expect(goalsController.featuredGoal?.id, pixelGoalId);
        expect(goalsController.featuredGoal?.savedMinor, 600885);

        final reloadedTx = goalsController
            .recentTransactionsForGoal(pixelGoalId)
            .single;
        expect(reloadedTx.amountMinor, 600885);
        expect(reloadedTx.originalAmountMinor, 5000);
        expect(reloadedTx.originalCurrency, CurrencyDto.usd);
        expect(reloadedTx.rateProvider, 'Тестовый курс · фикстура');
        // The ledger stores the exact rate between major currency units.
        expect(reloadedTx.rateNumerator, 120177);
        expect(reloadedTx.rateDenominator, 10);
        expect(reloadedTx.rateEffectiveAt, DateTime.utc(2026, 4, 15));
        expect(reloadedTx.rateRetrievedAt, fakeNow);

        await tester.pumpWidget(
          NexusPigApp(
            controller: goalsController,
            exchangeRateController: rateController,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('600 885'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(RecentTransactionsSection),
            matching: find.textContaining('из 50.00 USD'),
          ),
          findsOneWidget,
        );

        // Simulate an outage with the rate loaded from SQLite after restart.
        final homeSelector = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.byType(DisplayCurrencySelector),
        );
        fakeNow = fakeNow.add(const Duration(hours: 25));
        provider.isOffline = true;
        expect(await tester.runAsync(rateController.refreshRates), isFalse);
        await tester.tap(
          find.descendant(of: homeSelector, matching: find.text('USD')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Кэш'), findsOneWidget);
        expect(find.text('≈ 50.00'), findsOneWidget);
        expect(goalsController.featuredGoal?.savedMinor, 600885);

        // ---------------------------------------------------------------------
        // Steps 7–9: Day 2 rate change (13000.00 USD / 14300.00 EUR), refresh,
        //            switch Home display USD -> EUR -> UZS; accounting unchanged
        // ---------------------------------------------------------------------
        fakeNow = fakeNow.add(const Duration(minutes: 5));
        provider
          ..isOffline = false
          ..usdToUzs = '13000.00'
          ..eurToUzs = '14300.00'
          ..effectiveAt = DateTime.utc(2026, 4, 16)
          ..retrievedAt = fakeNow;

        final refreshed = await tester.runAsync(
          () => rateController.refreshRates(),
        );
        expect(refreshed, isTrue);
        await tester.pumpAndSettle();

        // Switch Home display currency to USD (600 885 / 13 000 = 46.22 USD).
        await tester.tap(
          find.descendant(of: homeSelector, matching: find.text('USD')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ExchangeRateStatusBanner), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('≈ 46.22'),
          ),
          findsOneWidget,
        );
        expect(goalsController.featuredGoal?.savedMinor, 600885);

        // Switch Home display currency to EUR (600 885 / 14 300 = 42.02 EUR).
        await tester.tap(
          find.descendant(of: homeSelector, matching: find.text('EUR')),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('≈ 42.02'),
          ),
          findsOneWidget,
        );
        expect(goalsController.featuredGoal?.savedMinor, 600885);

        // Switch back to native UZS -> exact accounting balance 600 885 UZS.
        await tester.tap(
          find.descendant(of: homeSelector, matching: find.text('UZS')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ExchangeRateStatusBanner), findsNothing);
        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('600 885'),
          ),
          findsOneWidget,
        );
        expect(goalsController.featuredGoal?.savedMinor, 600885);

        // ---------------------------------------------------------------------
        // Steps 10–12: Reverse original cross-currency deposit -> EXACTLY
        //              600 885 UZS reversed (NOT 650 000 UZS at Day 2 rate!)
        // ---------------------------------------------------------------------
        final undoIcon = find
            .descendant(
              of: find.byType(RecentTransactionsSection),
              matching: find.byIcon(Icons.undo_rounded),
            )
            .first;
        await tester.ensureVisible(undoIcon);
        await tester.tap(undoIcon);
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text('Отменить операцию?'), findsOneWidget);
        expect(find.textContaining('600 885 UZS'), findsAtLeastNWidgets(1));

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Отменить операцию'),
          ),
        );
        await _pumpUntil(
          tester,
          () =>
              goalsController.featuredGoal?.savedMinor == 0 &&
              find.byType(AlertDialog).evaluate().isEmpty,
        );

        expect(goalsController.featuredGoal?.savedMinor, 0);
        final ledgerAfterUndo = goalsController.recentTransactionsForGoal(
          pixelGoalId,
        );
        expect(ledgerAfterUndo.length, 2);
        final reversalEntry = ledgerAfterUndo.firstWhere((t) => t.isReversal);
        expect(reversalEntry.amountMinor, 600885);
        expect(reversalEntry.currency, CurrencyDto.uzs);
        expect(reversalEntry.reversedTransactionId, reloadedTx.id);
        expect(reversalEntry.rateNumerator, reloadedTx.rateNumerator);
        expect(reversalEntry.rateDenominator, reloadedTx.rateDenominator);
        expect(reversalEntry.rateEffectiveAt, reloadedTx.rateEffectiveAt);
        expect(reversalEntry.rateRetrievedAt, reloadedTx.rateRetrievedAt);
        expect(
          find.descendant(
            of: find.byType(RecentTransactionsSection),
            matching: find.text('−600 885 UZS'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(RecentTransactionsSection),
            matching: find.text('Отменено'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(RecentTransactionsSection),
            matching: find.text('Исправление'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '2. Withdrawal after cross-currency deposit + 100% completion survives app restart',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeNow = DateTime.utc(2026, 4, 15, 10, 0, 0);
        final provider = _FixtureExchangeRateProvider(
          usdToUzs: '12017.70',
          eurToUzs: '13179.81',
          effectiveAt: DateTime.utc(2026, 4, 15),
          retrievedAt: fakeNow,
        );

        late Directory tempDir;
        late String dbPath;
        late GoalsDatabase database;
        late SqliteGoalsRepository goalsRepo;
        late SqliteTransactionsRepository txRepo;
        late SqliteExchangeRateCache rateCache;
        late GoalsController goalsController;
        late ExchangeRateController rateController;

        Future<void> openStack({bool refresh = false}) async {
          database = await GoalsDatabase.open(customPath: dbPath);
          goalsRepo = SqliteGoalsRepository(database);
          txRepo = SqliteTransactionsRepository(database);
          rateCache = SqliteExchangeRateCache(database);
          goalsController = GoalsController(
            repository: goalsRepo,
            transactionsRepository: txRepo,
            imageStore: LocalGoalImageStore(baseDirectory: tempDir),
            engine: rustEngine,
            clock: () => fakeNow,
          );
          rateController = ExchangeRateController(
            provider: provider,
            cache: rateCache,
            engine: rustEngine,
            clock: () => fakeNow,
          );
          await goalsController.load();
          await rateController.loadCached();
          if (refresh) {
            await rateController.refreshRates();
          }
        }

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp(
            'nexus_pig_stage04_e2e_complete_',
          );
          dbPath = p.join(tempDir.path, 'stage04_complete.db');
          await openStack(refresh: true);
          await goalsController.createGoal(
            rawName: 'Google Pixel 11 Pro',
            rawTargetAmount: '17 000 000',
            currency: CurrencyDto.uzs,
          );
        });

        var cleanedUp = false;
        addTearDown(() async {
          if (cleanedUp) return;
          cleanedUp = true;
          await tester.runAsync(() async {
            goalsController.dispose();
            rateController.dispose();
            await goalsRepo.close();
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        await tester.pumpWidget(
          NexusPigApp(
            controller: goalsController,
            exchangeRateController: rateController,
          ),
        );
        await tester.pumpAndSettle();

        // Deposit 100.00 USD -> 1 201 770 UZS.
        final addBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Добавить деньги'),
        );
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(DisplayCurrencySelector).last,
            matching: find.text('USD'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField).at(0), '100.00');
        await tester.pumpAndSettle();
        expect(find.text('1 201 770 UZS'), findsOneWidget);

        final confirmCross = find.widgetWithText(
          FilledButton,
          'Подтвердить и пополнить',
        );
        await tester.ensureVisible(confirmCross);
        await tester.tap(confirmCross);
        await _pumpUntil(
          tester,
          () =>
              goalsController.featuredGoal?.savedMinor == 1201770 &&
              find
                  .widgetWithText(FilledButton, 'Подтвердить и пополнить')
                  .evaluate()
                  .isEmpty,
        );
        await _clearSnackBars(tester);

        // Withdraw 201 770 UZS -> exact 1 000 000 UZS remaining saved.
        final withdrawBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Забрать из копилки'),
        );
        await tester.ensureVisible(withdrawBtn);
        await tester.tap(withdrawBtn);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).at(0), '201 770');
        await tester.pumpAndSettle();
        final confirmWithdraw = find.widgetWithText(
          FilledButton,
          'Забрать из копилки',
        );
        await tester.ensureVisible(confirmWithdraw);
        await tester.tap(confirmWithdraw);
        await _pumpUntil(
          tester,
          () =>
              goalsController.featuredGoal?.savedMinor == 1000000 &&
              find
                  .widgetWithText(FilledButton, 'Забрать из копилки')
                  .evaluate()
                  .isEmpty,
        );
        expect(goalsController.featuredGoal?.savedMinor, 1000000);
        await _clearSnackBars(tester);

        // Deposit remaining 16 000 000 UZS -> 100% completed!
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).at(0), '16 000 000');
        await tester.pumpAndSettle();
        final confirmDeposit = find.widgetWithText(FilledButton, 'Пополнить');
        await tester.ensureVisible(confirmDeposit);
        await tester.tap(confirmDeposit);
        await _pumpUntil(
          tester,
          () =>
              goalsController.featuredGoal?.savedMinor == 17000000 &&
              find.widgetWithText(FilledButton, 'Пополнить').evaluate().isEmpty,
        );

        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('celebration-title')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('celebration-done')));
        await _pumpUntil(
          tester,
          () =>
              goalsController.goals.every((g) => !g.isFeatured) &&
              find
                  .byKey(const ValueKey('home-all-completed-state'))
                  .evaluate()
                  .isNotEmpty,
        );
        await tester.pumpAndSettle();

        // Sole goal reached 100% -> rotated off Home into Goals -> Completed.
        expect(goalsController.featuredGoal, isNull);
        expect(goalsController.allGoalsCompleted, isTrue);
        final completedGoal = goalsController.completedGoals.single;
        final progress = goalsController.progressForGoal(completedGoal);
        expect(progress.isCompleted, isTrue);
        expect(progress.clampedProgressBps, 10000);
        expect(
          find.byKey(const ValueKey('home-all-completed-state')),
          findsOneWidget,
        );

        // Restart DB & app -> completed state remains intact!
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          goalsController.dispose();
          rateController.dispose();
          await goalsRepo.close();
          await openStack(refresh: false);
        });

        await tester.pumpWidget(
          NexusPigApp(
            controller: goalsController,
            exchangeRateController: rateController,
          ),
        );
        await tester.pumpAndSettle();

        expect(goalsController.featuredGoal, isNull);
        expect(goalsController.allGoalsCompleted, isTrue);
        expect(goalsController.completedGoals.single.savedMinor, 17000000);
        expect(
          goalsController
              .progressForGoal(goalsController.completedGoals.single)
              .isCompleted,
          isTrue,
        );
        expect(
          find.byKey(const ValueKey('home-all-completed-state')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('home-open-completed-goals')),
        );
        await tester.pumpAndSettle();
        expect(find.text('100%'), findsOneWidget);
        expect(find.text('Выполнено'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '3a. Offline with empty cache: unavailable banner preserves native UZS & disables cross-currency submit',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeNow = DateTime.utc(2026, 4, 15, 10, 0, 0);
        final offlineProvider = _FixtureExchangeRateProvider(
          usdToUzs: '12017.70',
          eurToUzs: '13179.81',
          effectiveAt: DateTime.utc(2026, 4, 15),
          retrievedAt: fakeNow,
          isOffline: true,
        );

        late Directory tempDir;
        late GoalsDatabase database;
        late SqliteGoalsRepository goalsRepo;
        late SqliteTransactionsRepository txRepo;
        late GoalsController goalsController;
        late ExchangeRateController rateController;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp(
            'nexus_pig_stage04_offline_',
          );
          database = await GoalsDatabase.open(
            customPath: p.join(tempDir.path, 'offline.db'),
          );
          goalsRepo = SqliteGoalsRepository(database);
          txRepo = SqliteTransactionsRepository(database);
          goalsController = GoalsController(
            repository: goalsRepo,
            transactionsRepository: txRepo,
            imageStore: LocalGoalImageStore(baseDirectory: tempDir),
            engine: rustEngine,
            clock: () => fakeNow,
          );
          rateController = ExchangeRateController(
            provider: offlineProvider,
            cache: SqliteExchangeRateCache(database),
            engine: rustEngine,
            clock: () => fakeNow,
          );
          await goalsController.load();
          await rateController.loadCached();
          await goalsController.createGoal(
            rawName: 'Google Pixel 11 Pro',
            rawTargetAmount: '17 000 000',
            currency: CurrencyDto.uzs,
          );
        });

        addTearDown(() async {
          await tester.runAsync(() async {
            goalsController.dispose();
            rateController.dispose();
            await goalsRepo.close();
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        await tester.pumpWidget(
          NexusPigApp(
            controller: goalsController,
            exchangeRateController: rateController,
          ),
        );
        await tester.pumpAndSettle();

        // Select USD display on Home with empty cache & offline provider.
        final homeSelector = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.byType(DisplayCurrencySelector),
        );
        await tester.tap(
          find.descendant(of: homeSelector, matching: find.text('USD')),
        );
        await _pumpUntil(
          tester,
          () => find.text('Курс UZS → USD недоступен').evaluate().isNotEmpty,
        );

        expect(find.text('Курс UZS → USD недоступен'), findsOneWidget);
        final retry = find.ancestor(
          of: find.text('Повторить'),
          matching: find.byType(InkWell),
        );
        expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));
        await tester.tapAt(tester.getTopLeft(retry) + const Offset(4, 4));
        await _pumpUntil(tester, () => rateController.lastError != null);
        // Native UZS accounting display is preserved.
        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('UZS'),
          ),
          findsAtLeastNWidgets(1),
        );

        // Open cross-currency deposit sheet and switch to USD -> submit CTA disabled.
        final addBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Добавить деньги'),
        );
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(DisplayCurrencySelector).last,
            matching: find.text('USD'),
          ),
        );
        await _pumpUntil(
          tester,
          () =>
              !rateController.isRefreshing &&
              find.text('Курс USD → UZS недоступен').evaluate().isNotEmpty,
        );

        await tester.enterText(find.byType(TextFormField).at(0), '50.00');
        await tester.pumpAndSettle();

        final submitButton = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Подтвердить и пополнить'),
        );
        expect(submitButton.onPressed, isNull);
        final sheetRetry = find.ancestor(
          of: find.text('Обновить курс'),
          matching: find.byType(InkWell),
        );
        expect(tester.getSize(sheetRetry).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '3b. Stale rate (80h old) requires explicit confirmation checkbox before deposit commits',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final staleRetrievedAt = DateTime.utc(2026, 4, 12, 2, 0, 0);
        final now80hLater = staleRetrievedAt.add(const Duration(hours: 80));

        final staleProvider = _FixtureExchangeRateProvider(
          usdToUzs: '12017.70',
          eurToUzs: '13179.81',
          effectiveAt: DateTime.utc(2026, 4, 12),
          retrievedAt: staleRetrievedAt,
        );

        late Directory tempDir;
        late GoalsDatabase database;
        late SqliteGoalsRepository goalsRepo;
        late SqliteTransactionsRepository txRepo;
        late GoalsController goalsController;
        late ExchangeRateController rateController;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp(
            'nexus_pig_stage04_stale_',
          );
          database = await GoalsDatabase.open(
            customPath: p.join(tempDir.path, 'stale.db'),
          );
          goalsRepo = SqliteGoalsRepository(database);
          txRepo = SqliteTransactionsRepository(database);
          goalsController = GoalsController(
            repository: goalsRepo,
            transactionsRepository: txRepo,
            imageStore: LocalGoalImageStore(baseDirectory: tempDir),
            engine: rustEngine,
            clock: () => now80hLater,
          );
          rateController = ExchangeRateController(
            provider: staleProvider,
            cache: SqliteExchangeRateCache(database),
            engine: rustEngine,
            clock: () => now80hLater,
          );
          await goalsController.load();
          // Seed cache with 80h-old rates, then keep provider offline.
          await rateController.refreshRates();
          staleProvider.isOffline = true;

          await goalsController.createGoal(
            rawName: 'Google Pixel 11 Pro',
            rawTargetAmount: '17 000 000',
            currency: CurrencyDto.uzs,
          );
        });

        addTearDown(() async {
          await tester.runAsync(() async {
            goalsController.dispose();
            rateController.dispose();
            await goalsRepo.close();
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        await tester.pumpWidget(
          NexusPigApp(
            controller: goalsController,
            exchangeRateController: rateController,
          ),
        );
        await tester.pumpAndSettle();

        final addBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Добавить деньги'),
        );
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(DisplayCurrencySelector).last,
            matching: find.text('USD'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).at(0), '50.00');
        await tester.pumpAndSettle();

        // Stale rate checkbox appears and submit CTA is disabled until checked.
        final staleCheckboxLabel = find.text(
          'Подтверждаю зачисление по устаревшему курсу',
        );
        expect(staleCheckboxLabel, findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Подтвердить и пополнить'),
              )
              .onPressed,
          isNull,
        );

        await tester.ensureVisible(staleCheckboxLabel);
        await tester.tap(staleCheckboxLabel);
        await tester.pumpAndSettle();

        final confirmBtn = find.widgetWithText(
          FilledButton,
          'Подтвердить и пополнить',
        );
        expect(tester.widget<FilledButton>(confirmBtn).onPressed, isNotNull);

        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await _pumpUntil(
          tester,
          () =>
              goalsController.featuredGoal?.savedMinor == 600885 &&
              find
                  .widgetWithText(FilledButton, 'Подтвердить и пополнить')
                  .evaluate()
                  .isEmpty,
        );

        expect(goalsController.featuredGoal?.savedMinor, 600885);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '3c. Cross-currency deposit at 320dp with a 300dp keyboard and 48dp touch targets',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fakeNow = DateTime.utc(2026, 4, 15, 10, 0, 0);
        final provider = _FixtureExchangeRateProvider(
          usdToUzs: '12017.70',
          eurToUzs: '13179.81',
          effectiveAt: DateTime.utc(2026, 4, 15),
          retrievedAt: fakeNow,
        );

        late Directory tempDir;
        late GoalsDatabase database;
        late SqliteGoalsRepository goalsRepo;
        late SqliteTransactionsRepository txRepo;
        late GoalsController goalsController;
        late ExchangeRateController rateController;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp(
            'nexus_pig_stage04_kb_',
          );
          database = await GoalsDatabase.open(
            customPath: p.join(tempDir.path, 'kb.db'),
          );
          goalsRepo = SqliteGoalsRepository(database);
          txRepo = SqliteTransactionsRepository(database);
          goalsController = GoalsController(
            repository: goalsRepo,
            transactionsRepository: txRepo,
            imageStore: LocalGoalImageStore(baseDirectory: tempDir),
            engine: rustEngine,
            clock: () => fakeNow,
          );
          rateController = ExchangeRateController(
            provider: provider,
            cache: SqliteExchangeRateCache(database),
            engine: rustEngine,
            clock: () => fakeNow,
          );
          await goalsController.load();
          await rateController.refreshRates();
          await goalsController.createGoal(
            rawName: 'Google Pixel 11 Pro',
            rawTargetAmount: '17 000 000',
            currency: CurrencyDto.uzs,
          );
        });

        addTearDown(() async {
          await tester.runAsync(() async {
            goalsController.dispose();
            rateController.dispose();
            await goalsRepo.close();
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        await tester.pumpWidget(
          NexusPigApp(
            controller: goalsController,
            exchangeRateController: rateController,
          ),
        );
        await tester.pumpAndSettle();

        final homeSegments = find.descendant(
          of: find.byType(DisplayCurrencySelector),
          matching: find.byType(InkWell),
        );
        expect(homeSegments, findsNWidgets(CurrencyDto.values.length));
        for (var index = 0; index < 3; index++) {
          final size = tester.getSize(homeSegments.at(index));
          expect(size.width, greaterThanOrEqualTo(48));
          expect(size.height, greaterThanOrEqualTo(48));
        }
        await tester.tapAt(
          tester.getTopLeft(homeSegments.at(1)) + const Offset(4, 4),
        );
        await tester.pumpAndSettle();
        expect(rateController.displayCurrencyOverride, CurrencyDto.usd);
        final homeRefresh = find.byTooltip('Обновить курс');
        expect(tester.getSize(homeRefresh), const Size(48, 48));

        final addBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Добавить деньги'),
        );
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        final sheetSegments = find.descendant(
          of: find.byType(DisplayCurrencySelector).last,
          matching: find.byType(InkWell),
        );
        expect(sheetSegments, findsNWidgets(CurrencyDto.values.length));
        for (var index = 0; index < 3; index++) {
          final size = tester.getSize(sheetSegments.at(index));
          expect(size.width, greaterThanOrEqualTo(48));
          expect(size.height, greaterThanOrEqualTo(48));
        }
        await tester.tapAt(
          tester.getTopLeft(sheetSegments.at(1)) + const Offset(4, 4),
        );
        await tester.pumpAndSettle();

        final amountField = find.byType(TextFormField).first;
        await tester.enterText(amountField, '50.00');
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();

        expect(
          MediaQuery.viewInsetsOf(tester.element(amountField)).bottom,
          300,
        );
        expect(tester.testTextInput.isVisible, isTrue);
        expect(find.text('600 885 UZS'), findsOneWidget);
        final sheetRefresh = find.byTooltip('Обновить курс').last;
        expect(tester.getSize(sheetRefresh), const Size(48, 48));

        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pumpAndSettle();
        final noteField = find.descendant(
          of: find.byType(TextFormField).last,
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(noteField).focusNode.hasFocus,
          isTrue,
        );
        final confirm = find.widgetWithText(
          FilledButton,
          'Подтвердить и пополнить',
        );
        await tester.ensureVisible(confirm);
        await tester.pumpAndSettle();
        expect(confirm.hitTestable(), findsOneWidget);
        expect(tester.getBottomRight(confirm).dy, lessThanOrEqualTo(500));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '3d. Reduced motion (disableAnimations: true) completes cross-currency deposit cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeNow = DateTime.utc(2026, 4, 15, 10, 0, 0);
        final provider = _FixtureExchangeRateProvider(
          usdToUzs: '12017.70',
          eurToUzs: '13179.81',
          effectiveAt: DateTime.utc(2026, 4, 15),
          retrievedAt: fakeNow,
        );

        late Directory tempDir;
        late GoalsDatabase database;
        late SqliteGoalsRepository goalsRepo;
        late SqliteTransactionsRepository txRepo;
        late GoalsController goalsController;
        late ExchangeRateController rateController;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp(
            'nexus_pig_stage04_rm_',
          );
          database = await GoalsDatabase.open(
            customPath: p.join(tempDir.path, 'rm.db'),
          );
          goalsRepo = SqliteGoalsRepository(database);
          txRepo = SqliteTransactionsRepository(database);
          goalsController = GoalsController(
            repository: goalsRepo,
            transactionsRepository: txRepo,
            imageStore: LocalGoalImageStore(baseDirectory: tempDir),
            engine: rustEngine,
            clock: () => fakeNow,
          );
          rateController = ExchangeRateController(
            provider: provider,
            cache: SqliteExchangeRateCache(database),
            engine: rustEngine,
            clock: () => fakeNow,
          );
          await goalsController.load();
          await rateController.refreshRates();
          await goalsController.createGoal(
            rawName: 'Google Pixel 11 Pro',
            rawTargetAmount: '17 000 000',
            currency: CurrencyDto.uzs,
          );
        });

        addTearDown(() async {
          await tester.runAsync(() async {
            goalsController.dispose();
            rateController.dispose();
            await goalsRepo.close();
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await tester.pumpWidget(
          NexusPigApp(
            controller: goalsController,
            exchangeRateController: rateController,
          ),
        );
        await tester.pump();
        expect(
          MediaQuery.disableAnimationsOf(
            tester.element(find.byType(PiggyBankVisualizer)),
          ),
          isTrue,
        );

        final addBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Добавить деньги'),
        );
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(DisplayCurrencySelector).last,
            matching: find.text('USD'),
          ),
        );
        await tester.pump();

        await tester.enterText(find.byType(TextFormField).at(0), '50.00');
        await tester.pump();

        final confirmBtn = find.widgetWithText(
          FilledButton,
          'Подтвердить и пополнить',
        );
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await _pumpUntil(
          tester,
          () =>
              goalsController.featuredGoal?.savedMinor == 600885 &&
              find
                  .widgetWithText(FilledButton, 'Подтвердить и пополнить')
                  .evaluate()
                  .isEmpty,
        );

        final piggy = tester.widget<PiggyBankVisualizer>(
          find.byType(PiggyBankVisualizer),
        );
        expect(piggy.clampedProgressBps, 353);
        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('600 885'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
