import 'dart:async';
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
import 'package:nexus_pig/features/history/data/sqlite_history_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';
import 'package:nexus_pig/features/exchange/presentation/widgets/display_currency_selector.dart';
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

  @override
  Future<void> writeAll(Map<String, String> values) =>
      Future<void>.error(const FileSystemException('disk full'));
}

class _SelectiveRepository extends InMemorySettingsRepository {
  @override
  Future<void> write(String key, String value) {
    if (key == AppSettings.hapticsKey) {
      return Future.error(const FileSystemException('disk full'));
    }
    return super.write(key, value);
  }
}

class _Provider implements ExchangeRateProvider {
  bool offline = false;
  int calls = 0;
  Completer<void>? gate;

  @override
  String get providerId => 'fixture';

  @override
  String get providerLabel => 'Тестовый курс';

  @override
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  ) async {
    calls++;
    if (gate case final wait?) await wait.future;
    if (offline) {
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
            effectiveAt: DateTime.utc(2027, 3, 10),
            retrievedAt: DateTime.utc(2027, 3, 10, 6),
          ),
        )
        .toList();
  }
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

    test(
      'queued writes retain successful settings when a neighbor fails',
      () async {
        final repository = _SelectiveRepository();
        final controller = SettingsController(repository: repository);
        await controller.load();
        final animations = controller.setDecorativeAnimations(false);
        final haptics = controller.setHaptics(false);
        final motion = controller.setReduceMotion(true);
        await Future.wait([animations, haptics, motion]);
        expect(controller.settings.decorativeAnimations, isFalse);
        expect(controller.settings.haptics, isTrue);
        expect(controller.settings.reduceMotion, isTrue);
        expect(await repository.loadAll(), {
          AppSettings.decorativeAnimationsKey: 'false',
          AppSettings.reduceMotionKey: 'true',
        });
        controller.dispose();
      },
    );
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
      final deadline = DateTime.utc(2027, 9, 1);
      for (final frequency in [
        PlannerFrequencyDto.monthly,
        PlannerFrequencyDto.weekly,
      ]) {
        final context = await plans.load('trip');
        final recommendation = calculateSavingsPlanApi(
          input: PlannerInputDto(
            targetMinor: context.targetMinor,
            savedMinor: context.savedMinor,
            currency: context.currency,
            today: plannerDateCode(now),
            startDate: plannerDateCode(now),
            deadline: plannerDateCode(deadline),
            frequency: frequency,
          ),
        );
        await plans.save(
          expected: context,
          now: now,
          startDate: now,
          deadline: deadline,
          frequency: frequency,
          originalRegularMinor: recommendation.regularMinor.toInt(),
          updateGoalDeadline: false,
        );
      }
    }

    for (final hasLegacySettings in [false, true]) {
      test('migrates v5 with legacy settings=$hasLegacySettings', () async {
        await seedRecords();
        final beforeGoals = await db.rawDatabase.query('goals');
        final beforeLedger = await db.rawDatabase.query('transactions');
        final beforePlans = await db.rawDatabase.query('savings_plans');
        if (hasLegacySettings) {
          await SqliteSettingsRepository(db).write('display_currency', 'EUR');
          await db.rawDatabase.execute(
            'DROP INDEX ${GoalsDatabase.transactionsCreatedIndex}',
          );
          await db.rawDatabase.execute(
            'DROP INDEX ${GoalsDatabase.transactionsGoalIndex}',
          );
        } else {
          await db.rawDatabase.execute('DROP TABLE app_settings');
        }
        await db.rawDatabase.execute('DROP TABLE future_me_letters');
        await db.rawDatabase.execute('PRAGMA user_version = 5');
        await db.close();
        db = await GoalsDatabase.open(customPath: path);
        expect(
          (await db.rawDatabase.rawQuery('PRAGMA user_version'))
              .single['user_version'],
          GoalsDatabase.schemaVersion,
        );
        expect(await db.rawDatabase.query('goals'), beforeGoals);
        expect(await db.rawDatabase.query('transactions'), beforeLedger);
        expect(await db.rawDatabase.query('savings_plans'), beforePlans);
        final settings = await SqliteSettingsRepository(db).loadAll();
        expect(settings['display_currency'], hasLegacySettings ? 'EUR' : null);
        final indices = await db.rawDatabase.rawQuery(
          'PRAGMA index_list(transactions)',
        );
        expect(
          indices.map((row) => row['name']),
          containsAll([
            GoalsDatabase.transactionsCreatedIndex,
            GoalsDatabase.transactionsGoalIndex,
          ]),
        );
      });
    }

    test('JSON export carries exact amounts, history and plans', () async {
      await seedRecords();
      final settings = SqliteSettingsRepository(db);
      await settings.write('reduce_motion', 'true');
      await settings.write('display_currency', 'USD');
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
      expect(summary.plans, 2);

      final json =
          jsonDecode(await File(target).readAsString()) as Map<String, dynamic>;
      expect(json['format'], 'nexus-pig-export');
      expect(json['schema_version'], 2);
      expect(json['future_me_letters'], isEmpty);
      expect(json['exported_at'], '2027-03-12T08:00:00.000Z');
      expect(json['app'], {
        'name': 'NEXUS PIG',
        'version': '1.0.0 (1)',
        'rust_core': '0.1.0',
        'database_schema': GoalsDatabase.schemaVersion,
      });
      expect(json['currencies'], {
        'UZS': 0,
        'USD': 2,
        'EUR': 2,
        'RUB': 2,
        'BYN': 2,
      });
      expect(json['includes_goal_images'], isFalse);
      expect(json['preferences'], {
        'color_theme': 'emerald',
        'decorative_animations': true,
        'reduce_motion': true,
        'haptics': true,
        'display_currency': 'USD',
        'visible_currencies': ['UZS', 'USD', 'EUR', 'RUB', 'BYN'],
      });
      if (Platform.isLinux) {
        expect((await File(target).stat()).mode & 0x1ff, 0x180);
      }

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
      expect(reversal['amount_minor'], '120177');
      expect(cross['kind'], 'withdrawal');
      expect(cross['amount_minor'], '120177');
      expect(cross['amount'], '120177');
      expect(cross['currency'], 'UZS');
      expect(cross['original'], {
        'amount_minor': '1000',
        'amount': '10.00',
        'currency': 'USD',
      });
      expect(cross['rate']['numerator'], '120177');
      expect(cross['rate']['denominator'], '10');
      expect(cross['rate']['provider'], 'Тестовый курс');
      expect(cross['rate']['effective_at'], '2027-03-10T00:00:00.000Z');
      expect(cross['idempotency_key'], 'b');

      final plans = (json['savings_plans'] as List).cast<Map>();
      expect(plans.map((plan) => plan['revision']), [1, 2]);
      expect(plans.map((plan) => plan['frequency']), ['monthly', 'weekly']);
      for (final plan in plans) {
        expect(plan['baseline_saved_minor'], '1000000');
        expect(plan['baseline_transaction_id'], reversal['id']);
      }

      // Exporting is read-only.
      expect(await db.rawDatabase.query('transactions'), ledgerBefore);
    });

    test('JSON preserves integers above the JavaScript safe range', () async {
      await seedRecords();
      const exact = 9007199254740993;
      await db.rawDatabase.update('goals', {'target_minor': exact});
      await db.rawDatabase.update(
        'transactions',
        {'amount_minor': exact},
        where: 'idempotency_key = ?',
        whereArgs: ['a'],
      );
      final service = DataExportService(db, appInfo: _appInfo);
      final target = p.join(folder.path, 'export.json');
      await service.writeTo(target);
      final result = jsonDecode(await File(target).readAsString()) as Map;
      expect(
        (result['goals'] as List).single['target_minor'],
        '9007199254740993',
      );
      expect(
        (result['transactions'] as List).first['amount_minor'],
        '9007199254740993',
      );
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
        (f) => p.basename(f.path).startsWith('.nexus-pig-export-'),
      );
      expect(leftovers, isEmpty);
    });

    test('rejects a denied destination and protects symlink targets', () async {
      if (!Platform.isLinux) return;
      final service = DataExportService(db, appInfo: _appInfo);
      await expectLater(
        service.writeTo(db.path, overwrite: true),
        throwsA(isA<ExportWriteException>()),
      );
      final databaseAlias = p.join(folder.path, 'database-alias.json');
      expect((await Process.run('ln', [db.path, databaseAlias])).exitCode, 0);
      await expectLater(
        service.writeTo(databaseAlias, overwrite: true),
        throwsA(isA<ExportWriteException>()),
      );
      expect(await db.rawDatabase.query(GoalsDatabase.goalsTable), isEmpty);
      final existing = File(p.join(folder.path, 'keep.txt'));
      await existing.writeAsString('keep me');
      final link = Link(p.join(folder.path, 'export.json'));
      await link.create(existing.path);
      await expectLater(
        service.writeTo(link.path, overwrite: true),
        throwsA(isA<ExportWriteException>()),
      );
      expect(await existing.readAsString(), 'keep me');
      expect(await link.exists(), isTrue);

      final access = await Process.run('id', ['-u']);
      if (access.stdout.toString().trim() == '0') return;
      final blocked = await Directory(p.join(folder.path, 'denied')).create();
      expect((await Process.run('chmod', ['500', blocked.path])).exitCode, 0);
      try {
        await expectLater(
          service.writeTo(p.join(blocked.path, 'out.json')),
          throwsA(isA<ExportWriteException>()),
        );
        expect(await blocked.list().isEmpty, isTrue);
      } finally {
        await Process.run('chmod', ['700', blocked.path]);
      }
    });
  });

  group('Settings screen in the app', () {
    late Directory folder;
    late GoalsDatabase db;
    late GoalsController goals;
    late ExchangeRateController rates;
    late _Provider provider;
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
          historyRepository: SqliteHistoryRepository(db),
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
        provider = _Provider();
        rates = ExchangeRateController(
          provider: provider,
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
      expect(find.textContaining('Курс для USD недоступен'), findsOneWidget);

      await closeStack(tester);
      await openStack(tester);
      await mount(tester);
      expect(settings.settings.decorativeAnimations, isFalse);
      expect(settings.settings.reduceMotion, isTrue);
      expect(settings.settings.haptics, isFalse);
      expect(MediaQuery.disableAnimationsOf(ctx()), isTrue);
      // The remembered display currency is applied on start.
      expect(rates.displayCurrencyOverride, CurrencyDto.usd);
      // The Home selector shares the same persisted preference.
      final trip = await tester.runAsync(
        () => goals.createGoal(
          rawName: 'Резерв',
          rawTargetAmount: '1 000 000',
          currency: CurrencyDto.uzs,
        ),
      );
      final nav = find.byType(NexusBottomNavBar);
      await tester.tap(
        find.descendant(of: nav, matching: find.text('Главная')),
      );
      await tester.pumpAndSettle();
      final selector = tester.widget<DisplayCurrencySelector>(
        find.byType(DisplayCurrencySelector),
      );
      selector.onSelected(CurrencyDto.eur);
      await settleWork(tester);
      expect(settings.settings.displayCurrency, CurrencyDto.eur);
      expect(rates.displayCurrencyOverride, CurrencyDto.eur);
      expect(goals.goals.single.id, trip!.id);
      expect(goals.goals.single.currency, CurrencyDto.uzs);
      expect(goals.goals.single.savedMinor, 0);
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
      expect(find.text('Включено системой'), findsOneWidget);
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

    testWidgets('rate refresh shows loading and preserves offline cache', (
      tester,
    ) async {
      folder = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('nexus_rates_ui_'),
      ))!;
      addTearDown(() => tester.runAsync(() => folder.delete(recursive: true)));
      await openStack(tester);
      await mount(tester);
      final refresh = find.byKey(const ValueKey('settings-refresh-rates'));
      await reveal(tester, refresh);
      expect(find.text('Нет сохранённых курсов'), findsOneWidget);
      provider.gate = Completer<void>();
      await tester.tap(refresh);
      await tester.pump();
      expect(find.text('Обновление…'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(refresh).onPressed, isNull);
      provider.gate!.complete();
      await settleWork(tester);
      expect(provider.calls, 1);
      expect(rates.cachedRates, hasLength(6));
      expect(find.text('10 мар 2027'), findsOneWidget);
      final previous = rates.latestRetrievedAt;

      provider.offline = true;
      await reveal(tester, refresh);
      await tester.tap(refresh);
      await settleWork(tester);
      expect(provider.calls, 2);
      expect(rates.latestRetrievedAt, previous);
      expect(find.text('Нет подключения к интернету.'), findsOneWidget);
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
      expect(find.text('Файл сохранён\nout.json'), findsOneWidget);
      expect(await tester.runAsync(() => File(target).exists()), isTrue);

      // A second export to the same file asks first.
      await export();
      expect(find.text('Файл уже существует'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('export-replace')));
      // Let the dialog finish closing before waiting for the write.
      await tester.pump(const Duration(milliseconds: 400));
      await settleWork(tester);
      expect(find.text('Файл сохранён\nout.json'), findsOneWidget);

      picker.path = null;
      await export();
      expect(find.text('Файл уже существует'), findsNothing);
      expect(
        find.byKey(const ValueKey('settings-export-message')),
        findsNothing,
      );

      picker.path = p.join(folder.path, 'missing-parent', 'out.json');
      await export();
      expect(
        find.text('Не удалось сохранить файл. Выберите другое место'),
        findsOneWidget,
      );
      await closeStack(tester);
    });
  });
}
