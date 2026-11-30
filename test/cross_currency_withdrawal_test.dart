import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/exchange/data/sqlite_exchange_rate_cache.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/exchange/presentation/widgets/display_currency_selector.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/features/savings/domain/transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

const _engine = RustSavingsEngine();
final _now = DateTime.utc(2027, 3, 10, 9);

String _rustLibrary() {
  final name = Platform.isLinux
      ? 'libnexus_pig_core.so'
      : Platform.isMacOS
      ? 'libnexus_pig_core.dylib'
      : 'nexus_pig_core.dll';
  return '${Directory.current.path}/rust/target/debug/$name';
}

/// Official-format CBU rates through the real Rust pair builder.
ExchangeRateSnapshot _rate(
  CurrencyDto source,
  CurrencyDto target, {
  String usdToUzs = '12017.70',
  String eurToUzs = '13179.81',
  DateTime? retrievedAt,
}) {
  final pair = _engine
      .buildCbuRatePairs(usdToUzs: usdToUzs, eurToUzs: eurToUzs)
      .firstWhere(
        (pair) =>
            pair.sourceCurrency == source && pair.targetCurrency == target,
      );
  return ExchangeRateSnapshot(
    sourceCurrency: source,
    targetCurrency: target,
    rateNumerator: pair.rateNumerator,
    rateDenominator: pair.rateDenominator,
    rateDisplay: pair.rateDisplay,
    providerId: 'test_fixture',
    providerLabel: 'Тестовый курс',
    isTestFixture: true,
    effectiveAt: _now,
    retrievedAt: retrievedAt ?? _now,
  );
}

class _FixtureProvider implements ExchangeRateProvider {
  bool isOffline = false;

  @override
  String get providerId => 'test_fixture';

  @override
  String get providerLabel => 'Тестовый курс';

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
            effectiveAt: _now,
            retrievedAt: _now,
          ),
        )
        .toList(growable: false);
  }
}

SavingsGoal _goal(String id, CurrencyDto currency, int targetMinor) =>
    SavingsGoal(
      id: id,
      name: id,
      targetMinor: targetMinor,
      currency: currency,
      isFeatured: false,
      createdAt: _now,
      updatedAt: _now,
    );

void main() {
  setUpAll(() async {
    await RustLib.init(externalLibrary: ExternalLibrary.open(_rustLibrary()));
    GoalsDatabase.ensurePlatformFactoryInitialized();
  });

  group('cross-currency withdrawals in SQLite', () {
    late Directory folder;
    late String path;
    late GoalsDatabase db;
    late SqliteGoalsRepository goals;
    late SqliteTransactionsRepository ledger;

    Future<void> open() async {
      db = await GoalsDatabase.open(customPath: path);
      goals = SqliteGoalsRepository(db);
      ledger = SqliteTransactionsRepository(db);
    }

    Future<void> deposit(String goalId, String amount, CurrencyDto currency) =>
        ledger.recordTransaction(
          goalId: goalId,
          kind: TransactionKindDto.deposit,
          rawAmount: amount,
          requestedCurrency: currency,
          idempotencyKey: 'seed-$goalId',
          engine: _engine,
          timestamp: _now,
        );

    Future<TransactionCommitResult> withdraw(
      String goalId,
      String amount,
      CurrencyDto original,
      CurrencyDto goalCurrency, {
      String key = 'withdraw',
      String? note,
    }) => ledger.recordCrossCurrencyTransaction(
      kind: TransactionKindDto.withdrawal,
      goalId: goalId,
      rawAmount: amount,
      originalCurrency: original,
      rateSnapshot: _rate(original, goalCurrency),
      rawNote: note,
      idempotencyKey: key,
      engine: _engine,
      timestamp: _now.add(const Duration(hours: 1)),
    );

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('nexus_fx_withdraw_');
      path = p.join(folder.path, 'goals.db');
      await open();
    });

    tearDown(() async {
      await db.close();
      await folder.delete(recursive: true);
    });

    test('UZS goal / USD withdrawal keeps the original amount, the deduction '
        'and the exact rate snapshot across a restart', () async {
      await goals.createGoal(_goal('pixel', CurrencyDto.uzs, 17000000));
      await deposit('pixel', '1 000 000', CurrencyDto.uzs);

      final result = await withdraw(
        'pixel',
        '10.00',
        CurrencyDto.usd,
        CurrencyDto.uzs,
        note: 'Покупка чехла',
      );
      expect(result.wasDuplicate, isFalse);
      expect(result.updatedGoal.savedMinor, 879823);
      final tx = result.transaction;
      expect(tx.kind, TransactionKindDto.withdrawal);
      expect(tx.amountMinor, 120177);
      expect(tx.currency, CurrencyDto.uzs);
      expect(tx.originalAmountMinor, 1000);
      expect(tx.originalCurrency, CurrencyDto.usd);
      expect((tx.rateNumerator, tx.rateDenominator), (120177, 10));
      expect(tx.rateProvider, 'Тестовый курс');
      expect(tx.rateEffectiveAt, _now);
      expect(tx.note, 'Покупка чехла');
      expect(tx.isCrossCurrency, isTrue);

      await db.close();
      await open();
      final stored = await ledger.listChronologicalForGoal('pixel');
      expect(stored, hasLength(2));
      final reloaded = stored.last;
      expect(reloaded.kind, TransactionKindDto.withdrawal);
      expect(reloaded.amountMinor, 120177);
      expect(reloaded.originalAmountMinor, 1000);
      expect(reloaded.originalCurrency, CurrencyDto.usd);
      expect((reloaded.rateNumerator, reloaded.rateDenominator), (120177, 10));
      expect((await goals.getGoalById('pixel'))!.savedMinor, 879823);

      // The planner sees the deduction in the goal's accounting currency.
      final planner = await SqliteSavingsPlanRepository(db).load('pixel');
      expect(planner.savedMinor, 879823);
    });

    test('every supported direction converts exactly', () async {
      await goals.createGoal(_goal('uzs', CurrencyDto.uzs, 50000000));
      await goals.createGoal(_goal('usd', CurrencyDto.usd, 500000));
      await goals.createGoal(_goal('eur', CurrencyDto.eur, 500000));
      await deposit('uzs', '1 000 000', CurrencyDto.uzs);
      await deposit('usd', '50.00', CurrencyDto.usd);
      await deposit('eur', '50.00', CurrencyDto.eur);

      final eurFromUzs = await withdraw(
        'uzs',
        '1.00',
        CurrencyDto.eur,
        CurrencyDto.uzs,
        key: 'a',
      );
      expect(eurFromUzs.transaction.amountMinor, 13180);
      expect(eurFromUzs.updatedGoal.savedMinor, 986820);

      final uzsFromUsd = await withdraw(
        'usd',
        '120 177',
        CurrencyDto.uzs,
        CurrencyDto.usd,
        key: 'b',
      );
      expect(uzsFromUsd.transaction.amountMinor, 1000);
      expect(uzsFromUsd.updatedGoal.savedMinor, 4000);

      final usdFromEur = await withdraw(
        'eur',
        '10.00',
        CurrencyDto.usd,
        CurrencyDto.eur,
        key: 'c',
      );
      expect(usdFromEur.transaction.amountMinor, 912);
      expect(usdFromEur.updatedGoal.savedMinor, 4088);
    });

    test(
      'an overdraft or a zero deduction is rejected without any write',
      () async {
        await goals.createGoal(_goal('usd', CurrencyDto.usd, 500000));
        await deposit('usd', '5.00', CurrencyDto.usd);

        // 1 000 000 UZS is about 83.21 USD, more than the 5.00 USD saved.
        await expectLater(
          withdraw('usd', '1 000 000', CurrencyDto.uzs, CurrencyDto.usd),
          throwsA(isA<GoalValidationException>()),
        );
        // 1 UZS converts to less than one cent.
        await expectLater(
          withdraw('usd', '1', CurrencyDto.uzs, CurrencyDto.usd, key: 'tiny'),
          throwsA(isA<GoalValidationException>()),
        );
        expect(await ledger.listChronologicalForGoal('usd'), hasLength(1));
        expect((await goals.getGoalById('usd'))!.savedMinor, 500);
      },
    );

    test('a mismatched rate pair is refused', () async {
      await goals.createGoal(_goal('uzs', CurrencyDto.uzs, 50000000));
      await deposit('uzs', '1 000 000', CurrencyDto.uzs);
      await expectLater(
        ledger.recordCrossCurrencyTransaction(
          kind: TransactionKindDto.withdrawal,
          goalId: 'uzs',
          rawAmount: '10.00',
          originalCurrency: CurrencyDto.usd,
          rateSnapshot: _rate(CurrencyDto.eur, CurrencyDto.uzs),
          idempotencyKey: 'wrong-pair',
          engine: _engine,
        ),
        throwsA(isA<GoalValidationException>()),
      );
      expect((await goals.getGoalById('uzs'))!.savedMinor, 1000000);
    });

    test('a repeated submission is recorded once', () async {
      await goals.createGoal(_goal('uzs', CurrencyDto.uzs, 50000000));
      await deposit('uzs', '1 000 000', CurrencyDto.uzs);

      final first = await withdraw(
        'uzs',
        '10.00',
        CurrencyDto.usd,
        CurrencyDto.uzs,
        key: 'same',
      );
      final second = await withdraw(
        'uzs',
        '10.00',
        CurrencyDto.usd,
        CurrencyDto.uzs,
        key: 'same',
      );
      expect(second.wasDuplicate, isTrue);
      expect(second.transaction.id, first.transaction.id);
      expect(await ledger.listChronologicalForGoal('uzs'), hasLength(2));
      expect((await goals.getGoalById('uzs'))!.savedMinor, 879823);
    });

    test(
      'reversal restores the recorded deduction, not a newer rate',
      () async {
        await goals.createGoal(_goal('uzs', CurrencyDto.uzs, 50000000));
        await deposit('uzs', '1 000 000', CurrencyDto.uzs);
        final out = await withdraw(
          'uzs',
          '10.00',
          CurrencyDto.usd,
          CurrencyDto.uzs,
        );

        // The rate has since moved to 15 000 UZS per USD.
        expect(
          _rate(
            CurrencyDto.usd,
            CurrencyDto.uzs,
            usdToUzs: '15000.00',
          ).rateNumerator,
          15000,
        );
        final reversal = await ledger.reverseTransaction(
          goalId: 'uzs',
          targetTransactionId: out.transaction.id,
          idempotencyKey: 'undo',
          engine: _engine,
          timestamp: _now.add(const Duration(days: 2)),
        );
        expect(reversal.transaction.kind, TransactionKindDto.deposit);
        expect(reversal.transaction.amountMinor, 120177);
        expect(reversal.transaction.reversedTransactionId, out.transaction.id);
        expect(reversal.updatedGoal.savedMinor, 1000000);

        final history = await ledger.listChronologicalForGoal('uzs');
        expect(history, hasLength(3));
        // The original withdrawal row is untouched.
        expect(history[1].amountMinor, 120177);
        expect(history[1].originalAmountMinor, 1000);
      },
    );
  });

  testWidgets('withdrawal sheet offers USD/EUR with an exact preview, '
      'mode-specific note hints and stale-rate confirmation', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    var now = _now;
    final provider = _FixtureProvider();
    late Directory folder;
    late GoalsDatabase db;
    late GoalsController goals;
    late ExchangeRateController rates;
    await tester.runAsync(() async {
      folder = await Directory.systemTemp.createTemp('nexus_fx_sheet_');
      db = await GoalsDatabase.open(customPath: p.join(folder.path, 'g.db'));
      goals = GoalsController(
        repository: SqliteGoalsRepository(db),
        transactionsRepository: SqliteTransactionsRepository(db),
        imageStore: LocalGoalImageStore(baseDirectory: folder),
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
      await rates.refreshRates();
      final goal = await goals.createGoal(
        rawName: 'Отпуск',
        rawTargetAmount: '17 000 000',
        currency: CurrencyDto.uzs,
      );
      await goals.recordDeposit(
        goalId: goal.id,
        rawAmount: '1 000 000',
        requestedCurrency: CurrencyDto.uzs,
      );
    });
    addTearDown(() async {
      await tester.runAsync(() async {
        goals.dispose();
        rates.dispose();
        await db.close();
        await folder.delete(recursive: true);
      });
    });

    await tester.pumpWidget(
      NexusPigApp(controller: goals, exchangeRateController: rates),
    );
    await tester.pumpAndSettle();

    final withdrawEntry = find.descendant(
      of: find.byType(HomeScreen),
      matching: find.text('Забрать из копилки'),
    );
    await tester.ensureVisible(withdrawEntry);
    await tester.tap(withdrawEntry);
    await tester.pumpAndSettle();

    final sheet = find.byType(BottomSheet);
    Finder inSheet(Finder finder) =>
        find.descendant(of: sheet, matching: finder);

    // Mode-specific note placeholder, switching immediately.
    expect(inSheet(find.text('Например, покупка или расходы')), findsOneWidget);
    expect(inSheet(find.text('Например, зарплата или подарок')), findsNothing);
    await tester.tap(inSheet(find.text('Пополнить')).first);
    await tester.pumpAndSettle();
    expect(
      inSheet(find.text('Например, зарплата или подарок')),
      findsOneWidget,
    );
    await tester.tap(inSheet(find.text('Забрать')).first);
    await tester.pumpAndSettle();
    expect(inSheet(find.text('Например, покупка или расходы')), findsOneWidget);

    // The same three-currency selector is available for withdrawals.
    final selector = inSheet(find.byType(DisplayCurrencySelector));
    expect(selector, findsOneWidget);
    await tester.tap(find.descendant(of: selector, matching: find.text('USD')));
    await tester.pumpAndSettle();
    await tester.enterText(inSheet(find.byType(TextFormField)).at(0), '10.00');
    await tester.pumpAndSettle();

    expect(inSheet(find.text('Вы забираете')), findsOneWidget);
    expect(inSheet(find.text('10.00 USD')), findsOneWidget);
    expect(inSheet(find.text('Спишется с цели')), findsOneWidget);
    expect(inSheet(find.text('120 177 UZS')), findsOneWidget);
    expect(inSheet(find.text('Останется в копилке')), findsOneWidget);
    expect(inSheet(find.text('879 823 UZS')), findsOneWidget);
    expect(inSheet(find.textContaining('Тестовый курс · ')), findsOneWidget);

    // An overdraft in USD is explained inline and cannot be submitted.
    await tester.enterText(inSheet(find.byType(TextFormField)).at(0), '100.00');
    await tester.pumpAndSettle();
    expect(
      inSheet(find.text('Нельзя забрать больше накопленного')),
      findsOneWidget,
    );

    await tester.enterText(inSheet(find.byType(TextFormField)).at(0), '10.00');
    await tester.pumpAndSettle();
    final confirm = inSheet(
      find.widgetWithText(FilledButton, 'Подтвердить и забрать'),
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    for (var i = 0; i < 100 && sheet.evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(goals.featuredGoal!.savedMinor, 879823);
    final recorded = goals.recentTransactionsForGoal(goals.featuredGoal!.id);
    expect(recorded.first.originalCurrency, CurrencyDto.usd);
    expect(recorded.first.amountMinor, 120177);
    expect(find.textContaining('снято 10.00 USD'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    // Four days later the cached rate is stale and offline: EUR needs an
    // explicit confirmation, while a UZS withdrawal stays available.
    now = _now.add(const Duration(days: 4));
    provider.isOffline = true;
    await tester.ensureVisible(withdrawEntry);
    await tester.tap(withdrawEntry);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: inSheet(find.byType(DisplayCurrencySelector)),
        matching: find.text('EUR'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(inSheet(find.byType(TextFormField)).at(0), '1.00');
    await tester.pumpAndSettle();
    expect(inSheet(find.text('Устарел')), findsOneWidget);
    FilledButton button() => tester.widget<FilledButton>(
      inSheet(find.widgetWithText(FilledButton, 'Подтвердить и забрать')),
    );
    expect(button().onPressed, isNull);
    final staleConfirm = inSheet(
      find.text('Подтверждаю снятие по устаревшему курсу'),
    );
    await tester.ensureVisible(staleConfirm);
    await tester.tap(staleConfirm);
    await tester.pumpAndSettle();
    expect(button().onPressed, isNotNull);

    await tester.tap(
      find.descendant(
        of: inSheet(find.byType(DisplayCurrencySelector)),
        matching: find.text('UZS'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(inSheet(find.byType(TextFormField)).at(0), '9 823');
    await tester.pumpAndSettle();
    final sameCurrency = inSheet(
      find.widgetWithText(FilledButton, 'Забрать из копилки'),
    );
    await tester.ensureVisible(sameCurrency);
    await tester.tap(sameCurrency);
    for (var i = 0; i < 100 && sheet.evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(goals.featuredGoal!.savedMinor, 870000);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
