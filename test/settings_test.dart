import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/preferences/app_preferences.dart';
import 'package:nexus_pig/features/exchange/data/sqlite_exchange_rate_cache.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/features/settings/data/data_export_service.dart';
import 'package:nexus_pig/features/settings/data/sqlite_settings_repository.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:nexus_pig/features/settings/presentation/settings_screen.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

const _engine = RustSavingsEngine();
const _appInfo = AppInfo(
  version: '1.0.0',
  buildNumber: '1',
  rustCoreVersion: '0.1.0',
);

class _FailingRepository implements SettingsRepository {
  @override
  Future<Map<String, String>> loadAll() async => <String, String>{};

  @override
  Future<void> write(String key, String value) =>
      Future<void>.error(const FileSystemException('disk full'));
}

class _Provider implements ExchangeRateProvider {
  @override
  String get providerId => 'fixture';

  @override
  String get providerLabel => 'Тестовый курс';

  @override
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  ) async => engine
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
          effectiveAt: DateTime.utc(2027, 3, 10),
          retrievedAt: DateTime.utc(2027, 3, 10, 6),
        ),
      )
      .toList();
}

class _Picker implements ExportLocationPicker {
  _Picker(this.path);
  String? path;

  @override
  Future<String?> pickSavePath(String suggestedName) async => path;
}

void main() {
  setUpAll(() async {
    final library = File('rust/target/debug/libnexus_pig_core.so').absolute;
    await RustLib.init(externalLibrary: ExternalLibrary.open(library.path));
    GoalsDatabase.ensurePlatformFactoryInitialized();
  });

  group('AppSettings', () {
    test('defaults, parsing and damaged values', () {
      const defaults = AppSettings();
      expect(defaults.decorativeAnimations, isTrue);
      expect(defaults.reduceMotion, isFalse);
      expect(defaults.haptics, isTrue);
      expect(defaults.displayCurrency, isNull);
      final parsed = AppSettings.fromStored(const {
        'decorative_animations': 'false',
        'reduce_motion': 'true',
        'haptics': 'false',
        'display_currency': 'EUR',
      });
      expect(parsed.decorativeAnimations, isFalse);
      expect(parsed.reduceMotion, isTrue);
      expect(parsed.haptics, isFalse);
      expect(parsed.displayCurrency, CurrencyDto.eur);
      final damaged = AppSettings.fromStored(const {
        'haptics': 'yes',
        'display_currency': 'BTC',
      });
      expect(damaged.haptics, isTrue);
      expect(damaged.displayCurrency, isNull);
      expect(AppSettings.encodeCurrency(null), 'goal');
      expect(
        AppSettings.fromStored({
          'display_currency': AppSettings.encodeCurrency(null),
        }).displayCurrency,
        isNull,
      );
    });

    test('a failed write restores the previous value', () async {
      final controller = SettingsController(repository: _FailingRepository());
      await controller.load();
      await controller.setHaptics(false);
      expect(controller.settings.haptics, isTrue);
      expect(controller.error, 'Не удалось сохранить настройку');
    });
  });

  group('SQLite settings and export', () {
    late Directory folder;
    late String path;
    late GoalsDatabase db;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('nexus_settings_');
      path = p.join(folder.path, 'g.db');
      db = await GoalsDatabase.open(customPath: path);
    });

    tearDown(() async {
      await db.close();
      if (await folder.exists()) await folder.delete(recursive: true);
    });

    test('settings survive a restart and stay apart from finances', () async {
      final controller = SettingsController(
        repository: SqliteSettingsRepository(db),
      );
      await controller.load();
      await controller.setDecorativeAnimations(false);
      await controller.setReduceMotion(true);
      await controller.setHaptics(false);
      await controller.setDisplayCurrency(CurrencyDto.usd);
      await db.close();

      db = await GoalsDatabase.open(customPath: path);
      final reloaded = SettingsController(
        repository: SqliteSettingsRepository(db),
      );
      await reloaded.load();
      expect(reloaded.settings.decorativeAnimations, isFalse);
      expect(reloaded.settings.reduceMotion, isTrue);
      expect(reloaded.settings.haptics, isFalse);
      expect(reloaded.settings.displayCurrency, CurrencyDto.usd);
      await reloaded.setDisplayCurrency(null);
      expect(
        (await SqliteSettingsRepository(db).loadAll())['display_currency'],
        'goal',
      );
      expect(await db.rawDatabase.query('goals'), isEmpty);
      expect(await db.rawDatabase.query('transactions'), isEmpty);
    });

    Future<void> seedRecords() async {
      final goals = SqliteGoalsRepository(db);
      final ledger = SqliteTransactionsRepository(db);
      final rates = ExchangeRateController(
        provider: _Provider(),
        cache: SqliteExchangeRateCache(db),
        engine: _engine,
      );
      await rates.refreshRates();
      final now = DateTime.utc(2027, 3, 10, 9);
      await goals.createGoal(
        SavingsGoal(
          id: 'trip',
          name: 'Отпуск',
          targetMinor: 6000000,
          currency: CurrencyDto.uzs,
          deadline: DateTime.utc(2027, 9, 1),
          imagePath: 'goal_images/private-device-path.png',
          isFeatured: true,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await ledger.recordTransaction(
        goalId: 'trip',
        kind: TransactionKindDto.deposit,
        rawAmount: '1 000 000',
        requestedCurrency: CurrencyDto.uzs,
        rawNote: 'Зарплата',
        idempotencyKey: 'a',
        engine: _engine,
        timestamp: now,
      );
      final cross = await ledger.recordCrossCurrencyTransaction(
        kind: TransactionKindDto.withdrawal,
        goalId: 'trip',
        rawAmount: '10.00',
        originalCurrency: CurrencyDto.usd,
        rateSnapshot: rates.rateFor(CurrencyDto.usd, CurrencyDto.uzs)!,
        idempotencyKey: 'b',
        engine: _engine,
        timestamp: now.add(const Duration(hours: 1)),
      );
      await ledger.reverseTransaction(
        goalId: 'trip',
        targetTransactionId: cross.transaction.id,
        idempotencyKey: 'c',
        engine: _engine,
        timestamp: now.add(const Duration(hours: 2)),
      );
      final plans = SqliteSavingsPlanRepository(db);
      final context = await plans.load('trip');
      final recommendation = calculateSavingsPlanApi(
        input: PlannerInputDto(
          targetMinor: context.targetMinor,
          savedMinor: context.savedMinor,
          currency: context.currency,
          today: plannerDateCode(now),
          startDate: plannerDateCode(now),
          deadline: plannerDateCode(DateTime.utc(2027, 9, 1)),
          frequency: PlannerFrequencyDto.monthly,
        ),
      );
      await plans.save(
        expected: context,
        now: now,
        startDate: now,
        deadline: DateTime.utc(2027, 9, 1),
        frequency: PlannerFrequencyDto.monthly,
        originalRegularMinor: recommendation.regularMinor.toInt(),
        updateGoalDeadline: false,
      );
    }

    test('JSON export carries exact amounts, history and plans', () async {
      await seedRecords();
      final ledgerBefore = await db.rawDatabase.query('transactions');
      final service = DataExportService(
        db,
        appInfo: _appInfo,
        clock: () => DateTime.utc(2027, 3, 12, 8),
      );
      expect(service.suggestedFileName(), 'nexus-pig-export-2027-03-12.json');
      final target = p.join(folder.path, 'export.json');
      final summary = await service.writeTo(target);
      expect(summary.goals, 1);
      expect(summary.plans, 1);

      final json =
          jsonDecode(await File(target).readAsString()) as Map<String, dynamic>;
      expect(json['format'], 'nexus-pig-export');
      expect(json['schema_version'], 1);
      expect(json['exported_at'], '2027-03-12T08:00:00.000Z');
      expect(json['app'], {
        'name': 'NEXUS PIG',
        'version': '1.0.0 (1)',
        'rust_core': '0.1.0',
        'database_schema': GoalsDatabase.schemaVersion,
      });
      expect(json['currencies'], {'UZS': 0, 'USD': 2, 'EUR': 2});

      final goal = (json['goals'] as List).single as Map<String, dynamic>;
      expect(goal['currency'], 'UZS');
      expect(goal['target'], '6000000');
      expect(goal['has_image'], isTrue);
      // No device paths leak into the export.
      expect(jsonEncode(json), isNot(contains('private-device-path')));

      final txs = (json['transactions'] as List).cast<Map<String, dynamic>>();
      expect(txs.length, summary.transactions);
      final cross = txs.firstWhere((t) => t['original'] != null);
      final reversal = txs.firstWhere(
        (t) => t['reverses_transaction_id'] != null,
      );
      expect(reversal['reverses_transaction_id'], cross['id']);
      expect(reversal['kind'], 'deposit');
      expect(reversal['amount_minor'], 120177);
      expect(cross['kind'], 'withdrawal');
      expect(cross['amount_minor'], 120177);
      expect(cross['amount'], '120177');
      expect(cross['currency'], 'UZS');
      expect(cross['original'], {
        'amount_minor': 1000,
        'amount': '10.00',
        'currency': 'USD',
      });
      expect(cross['rate']['numerator'], 120177);
      expect(cross['rate']['denominator'], 10);
      expect(cross['rate']['provider'], 'Тестовый курс');
      expect(cross['rate']['effective_at'], '2027-03-10T00:00:00.000Z');
      expect(cross.containsKey('idempotency_key'), isFalse);

      final plan = (json['savings_plans'] as List).single as Map;
      expect(plan['frequency'], 'monthly');
      expect(plan['baseline_saved_minor'], isA<int>());

      // Exporting is read-only.
      expect(await db.rawDatabase.query('transactions'), ledgerBefore);
    });

    test('never overwrites silently and fails without side effects', () async {
      await seedRecords();
      final service = DataExportService(db, appInfo: _appInfo);
      final target = p.join(folder.path, 'export.json');
      await File(target).writeAsString('keep me');
      await expectLater(
        service.writeTo(target),
        throwsA(isA<ExportTargetExistsException>()),
      );
      expect(await File(target).readAsString(), 'keep me');
      await service.writeTo(target, overwrite: true);
      expect(await File(target).readAsString(), contains('nexus-pig-export'));

      final before = await db.rawDatabase.query('transactions');
      await expectLater(
        service.writeTo(p.join(folder.path, 'missing', 'export.json')),
        throwsA(isA<ExportWriteException>()),
      );
      expect(await db.rawDatabase.query('transactions'), before);
      final leftovers = folder.listSync().where(
        (f) => f.path.endsWith('.part'),
      );
      expect(leftovers, isEmpty);
    });
  });

  group('Settings screen in the app', () {
    late Directory folder;
    late GoalsDatabase db;
    late GoalsController goals;
    late ExchangeRateController rates;
    late SettingsController settings;
    late List<MethodCall> haptics;

    Future<void> mount(
      WidgetTester tester, {
      ExportLocationPicker? picker,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        NexusPigApp(
          controller: goals,
          exchangeRateController: rates,
          settingsController: settings,
          appInfo: _appInfo,
          exportService: DataExportService(db, appInfo: _appInfo),
          exportPicker: picker,
          initialTabIndex: 3,
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openStack(WidgetTester tester) async {
      await tester.runAsync(() async {
        db = await GoalsDatabase.open(customPath: p.join(folder.path, 'g.db'));
        goals = GoalsController(
          repository: SqliteGoalsRepository(db),
          transactionsRepository: SqliteTransactionsRepository(db),
          imageStore: LocalGoalImageStore(baseDirectory: folder),
          engine: _engine,
        );
        rates = ExchangeRateController(
          provider: _Provider(),
          cache: SqliteExchangeRateCache(db),
          engine: _engine,
        );
        settings = SettingsController(repository: SqliteSettingsRepository(db));
        await goals.load();
        await rates.loadCached();
        await settings.load();
      });
    }

    Future<void> closeStack(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        goals.dispose();
        rates.dispose();
        settings.dispose();
        await db.close();
      });
    }

    Future<void> reveal(WidgetTester tester, Finder finder) async {
      final scrollable = find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      if (finder.evaluate().isEmpty) {
        await tester.drag(scrollable, const Offset(0, 5000));
        await tester.pumpAndSettle();
      }
      if (finder.evaluate().isEmpty) {
        await tester.scrollUntilVisible(finder, 200, scrollable: scrollable);
      }
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    Future<void> toggle(WidgetTester tester, String key) async {
      await reveal(tester, find.byKey(ValueKey<String>(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey<String>(key)));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    setUp(() {
      haptics = <MethodCall>[];
    });

    /// Waits for real I/O started from a tap until no spinner remains.
    Future<void> settleWork(WidgetTester tester) async {
      for (var i = 0; i < 300; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        // sqflite serialises transactions with a timer-based lock, so the
        // fake clock has to advance as well as the real one.
        await tester.pump(const Duration(milliseconds: 100));
        final busy = find
            .byType(CircularProgressIndicator)
            .evaluate()
            .isNotEmpty;
        final waitingForUser = find.byType(AlertDialog).evaluate().isNotEmpty;
        if ((!busy || waitingForUser) && i > 2) break;
      }
      if (find.byType(AlertDialog).evaluate().isNotEmpty) {
        // The button spinner keeps animating behind the open dialog.
        await tester.pump(const Duration(milliseconds: 400));
      } else {
        await tester.pumpAndSettle();
      }
    }

    testWidgets('switches change real behaviour and persist after restart', (
      tester,
    ) async {
      folder = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('nexus_settings_ui_'),
      ))!;
      addTearDown(() => tester.runAsync(() => folder.delete(recursive: true)));
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') haptics.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await openStack(tester);
      await mount(tester);
      final screen = find.byType(SettingsScreen);
      BuildContext ctx() => tester.element(screen);
      expect(MediaQuery.disableAnimationsOf(ctx()), isFalse);
      expect(NexusMotion.decorativeDisabled(ctx()), isFalse);
      await reveal(tester, find.text('Центральный банк Узбекистана'));
      await reveal(tester, find.text('1.0.0 (1)'));
      expect(find.text('0.1.0'), findsOneWidget);

      await NexusHaptics.light(ctx());
      expect(haptics, hasLength(1));

      await toggle(tester, 'settings-animations');
      expect(NexusMotion.decorativeDisabled(ctx()), isTrue);
      expect(MediaQuery.disableAnimationsOf(ctx()), isFalse);

      await toggle(tester, 'settings-reduce-motion');
      expect(MediaQuery.disableAnimationsOf(ctx()), isTrue);

      await toggle(tester, 'settings-haptics');
      await NexusHaptics.light(ctx());
      expect(haptics, hasLength(1));

      await toggle(tester, 'settings-currency-usd');
      expect(rates.displayCurrencyOverride, CurrencyDto.usd);

      await closeStack(tester);
      await openStack(tester);
      await mount(tester);
      expect(settings.settings.decorativeAnimations, isFalse);
      expect(settings.settings.reduceMotion, isTrue);
      expect(settings.settings.haptics, isFalse);
      expect(MediaQuery.disableAnimationsOf(ctx()), isTrue);
      // The remembered display currency is applied on start.
      expect(rates.displayCurrencyOverride, CurrencyDto.usd);
      // A change made elsewhere (Home selector) is remembered too.
      rates.setDisplayCurrencyOverride(CurrencyDto.eur);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      expect(settings.settings.displayCurrency, CurrencyDto.eur);
      await closeStack(tester);
    });

    testWidgets('system reduced motion cannot be switched off in the app', (
      tester,
    ) async {
      folder = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('nexus_settings_sys_'),
      ))!;
      addTearDown(() => tester.runAsync(() => folder.delete(recursive: true)));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await openStack(tester);
      await mount(tester);
      expect(
        find.text('Включено в системных настройках устройства'),
        findsOneWidget,
      );
      final reduce = tester.widget<Switch>(
        find.descendant(
          of: find.byKey(const ValueKey<String>('settings-reduce-motion')),
          matching: find.byType(Switch),
        ),
      );
      expect(reduce.value, isTrue);
      expect(reduce.onChanged, isNull);
      await closeStack(tester);
    });

    testWidgets('export flow: save, confirm replacement, cancel', (
      tester,
    ) async {
      folder = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('nexus_settings_exp_'),
      ))!;
      addTearDown(() => tester.runAsync(() => folder.delete(recursive: true)));
      final target = p.join(folder.path, 'out.json');
      final picker = _Picker(target);
      await openStack(tester);
      await mount(tester, picker: picker);

      Future<void> export() async {
        await reveal(
          tester,
          find.byKey(const ValueKey<String>('settings-export')),
        );
        await tester.tap(find.byKey(const ValueKey<String>('settings-export')));
        await settleWork(tester);
      }

      await export();
      expect(find.textContaining('Сохранено: out.json'), findsOneWidget);
      expect(await tester.runAsync(() => File(target).exists()), isTrue);

      // A second export to the same file asks first.
      await export();
      expect(find.text('Файл уже существует'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('export-replace')));
      // Let the dialog finish closing before waiting for the write.
      await tester.pump(const Duration(milliseconds: 400));
      await settleWork(tester);
      expect(find.textContaining('Сохранено: out.json'), findsOneWidget);

      picker.path = null;
      await export();
      expect(find.text('Файл уже существует'), findsNothing);
      await closeStack(tester);
    });
  });
}
