import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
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

const String _stage = String.fromEnvironment(
  'SCREENSHOT_STAGE',
  defaultValue: 'stage06b1_final/regression/stage04',
);

/// Deterministic test-fixture provider explicitly labeled as test data so
/// screenshots never misrepresent fixture rates as live market data.
class _FixtureExchangeRateProvider implements ExchangeRateProvider {
  _FixtureExchangeRateProvider({
    required this.effectiveAt,
    required this.retrievedAt,
    this.shouldFail = false,
  });

  final DateTime effectiveAt;
  final DateTime retrievedAt;
  final bool shouldFail;

  @override
  String get providerId => 'test_fixture';

  @override
  String get providerLabel => 'Тестовый курс · фикстура';

  @override
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  ) async {
    if (shouldFail) {
      throw const ExchangeRateFetchException(
        'Нет подключения к сети. Используйте кэш или повторите позже.',
      );
    }
    final pairs = engine.buildCbuRatePairs(
      usdToUzs: '12017.70',
      eurToUzs: '13179.81',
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

Future<void> _loadFonts() async {
  Future<void> loadFamily(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      final file = File(path);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      }
    }
    await loader.load();
  }

  await loadFamily('NotoSans', <String>[
    'assets/fonts/NotoSans-Regular.ttf',
    'assets/fonts/NotoSans-Medium.ttf',
    'assets/fonts/NotoSans-Bold.ttf',
  ]);
  await loadFamily('JetBrainsMono', <String>[
    'assets/fonts/JetBrainsMono-Regular.ttf',
    'assets/fonts/JetBrainsMono-Medium.ttf',
    'assets/fonts/JetBrainsMono-SemiBold.ttf',
  ]);

  final home = Platform.environment['HOME'];
  if (home != null) {
    final materialIconsPath =
        '$home/.local/share/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
    if (await File(materialIconsPath).exists()) {
      await loadFamily('MaterialIcons', <String>[materialIconsPath]);
    }
  }
}

Future<
  ({
    Directory dir,
    GoalsController controller,
    ExchangeRateController exchangeController,
    GoalsDatabase db,
  })
>
_createEnv({
  required List<String> uzsDeposits,
  bool seedRates = true,
  Duration rateAge = const Duration(hours: 2),
  bool failRefresh = false,
}) async {
  final dir = await Directory.systemTemp.createTemp('nexus_pig_s4_shot_');
  final db = await GoalsDatabase.open(
    customPath: p.join(dir.path, 'goals.db'),
  );
  const engine = RustSavingsEngine();
  final goalsRepo = SqliteGoalsRepository(db);
  final txRepo = SqliteTransactionsRepository(db);
  final rateCache = SqliteExchangeRateCache(db);
  final imageStore = LocalGoalImageStore(baseDirectory: dir);

  final now = DateTime.utc(2026, 11, 30, 15, 0);
  final retrievedAt = now.subtract(rateAge);
  final effectiveAt = DateTime.utc(2026, 11, 28);

  if (seedRates) {
    final seeder = _FixtureExchangeRateProvider(
      effectiveAt: effectiveAt,
      retrievedAt: retrievedAt,
    );
    final rates = await seeder.fetchAllPairs(engine);
    await rateCache.saveAll(rates);
  }

  final exchangeController = ExchangeRateController(
    provider: _FixtureExchangeRateProvider(
      effectiveAt: effectiveAt,
      retrievedAt: retrievedAt,
      shouldFail: failRefresh,
    ),
    cache: rateCache,
    engine: engine,
    clock: () => now,
  );
  await exchangeController.loadCached();
  if (failRefresh && !seedRates) {
    await exchangeController.refreshRates();
  }

  final controller = GoalsController(
    repository: goalsRepo,
    transactionsRepository: txRepo,
    imageStore: imageStore,
    engine: engine,
  );
  await controller.load();

  final pixel = await controller.createGoal(
    rawName: 'Google Pixel 11 Pro',
    rawTargetAmount: '17 000 000',
    currency: CurrencyDto.uzs,
    deadline: DateTime.utc(2027, 6, 15),
    makeFeatured: true,
  );

  for (var i = 0; i < uzsDeposits.length; i++) {
    await controller.recordDeposit(
      goalId: pixel.id,
      rawAmount: uzsDeposits[i],
      rawNote: i == 0 ? 'Основной взнос' : 'Дополнительный взнос',
      idempotencyKey: 's4-seed-$i',
    );
  }

  return (
    dir: dir,
    controller: controller,
    exchangeController: exchangeController,
    db: db,
  );
}

void main() {
  setUpAll(() async {
    final libPath = File('rust/target/debug/libnexus_pig_core.so').absolute.path;
    await RustLib.init(externalLibrary: ExternalLibrary.open(libPath));
    await _loadFonts();
    await Directory('docs/screenshots/$_stage').create(recursive: true);
  });

  // 1-3. UZS goal displayed in UZS, USD, EUR
  testWidgets('capture 01-03 display currency UZS / USD / EUR', (tester) async {
    const dpr = 2.0;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = const Size(390 * dpr, 844 * dpr);
    addTearDown(tester.view.reset);

    final env = await tester.runAsync(
      () => _createEnv(uzsDeposits: const <String>['4 250 000']),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        env!.controller.dispose();
        env.exchangeController.dispose();
        await env.db.close();
        await env.dir.delete(recursive: true);
      });
    });

    await tester.pumpWidget(
      NexusPigApp(
        controller: env!.controller,
        exchangeRateController: env.exchangeController,
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 1200));

    await expectLater(
      find.byType(NexusPigApp),
      matchesGoldenFile('../docs/screenshots/$_stage/01_goal_uzs_in_uzs_390x844.png'),
    );

    await tester.tap(find.text('USD').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 600));
    await expectLater(
      find.byType(NexusPigApp),
      matchesGoldenFile('../docs/screenshots/$_stage/02_goal_uzs_in_usd_390x844.png'),
    );

    await tester.tap(find.text('EUR').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 600));
    await expectLater(
      find.byType(NexusPigApp),
      matchesGoldenFile('../docs/screenshots/$_stage/03_goal_uzs_in_eur_390x844.png'),
    );
  });

  // 4. Cross-currency contribution preview (390x844 & 360x800)
  for (final (label, size) in <(String, Size)>[
    ('390x844', const Size(390, 844)),
    ('360x800', const Size(360, 800)),
  ]) {
    testWidgets('capture 04 cross-currency preview $label', (tester) async {
      const dpr = 2.0;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
      addTearDown(tester.view.reset);

      final env = await tester.runAsync(
        () => _createEnv(uzsDeposits: const <String>['4 250 000']),
      );
      addTearDown(() async {
        await tester.runAsync(() async {
          env!.controller.dispose();
          env.exchangeController.dispose();
          await env.db.close();
          await env.dir.delete(recursive: true);
        });
      });

      await tester.pumpWidget(
        NexusPigApp(
          controller: env!.controller,
          exchangeRateController: env.exchangeController,
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 1200));

      await tester.tap(find.text('Добавить деньги'));
      await tester.pumpAndSettle(const Duration(milliseconds: 600));

      // Switch contribution currency to USD inside the sheet.
      await tester.tap(find.text('USD').last);
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      await tester.enterText(find.byType(TextFormField).first, '50.00');
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(NexusPigApp),
        matchesGoldenFile(
          '../docs/screenshots/$_stage/04_cross_currency_preview_$label.png',
        ),
      );
    });
  }

  // 5. Offline / Cached rate UI (36h old cached rate)
  testWidgets('capture 05 offline cached rate UI', (tester) async {
    const dpr = 2.0;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = const Size(390 * dpr, 844 * dpr);
    addTearDown(tester.view.reset);

    final env = await tester.runAsync(
      () => _createEnv(
        uzsDeposits: const <String>['4 250 000'],
        seedRates: true,
        rateAge: const Duration(hours: 36),
        failRefresh: true,
      ),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        env!.controller.dispose();
        env.exchangeController.dispose();
        await env.db.close();
        await env.dir.delete(recursive: true);
      });
    });

    await tester.pumpWidget(
      NexusPigApp(
        controller: env!.controller,
        exchangeRateController: env.exchangeController,
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 1200));

    await tester.tap(find.text('USD').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 600));

    await expectLater(
      find.byType(NexusPigApp),
      matchesGoldenFile('../docs/screenshots/$_stage/05_offline_cached_rate_390x844.png'),
    );
  });

  // 6. Conversion error / unavailable rate UI (offline + empty cache)
  testWidgets('capture 06 conversion error state', (tester) async {
    const dpr = 2.0;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = const Size(390 * dpr, 844 * dpr);
    addTearDown(tester.view.reset);

    final env = await tester.runAsync(
      () => _createEnv(
        uzsDeposits: const <String>['4 250 000'],
        seedRates: false,
        failRefresh: true,
      ),
    );
    addTearDown(() async {
      await tester.runAsync(() async {
        env!.controller.dispose();
        env.exchangeController.dispose();
        await env.db.close();
        await env.dir.delete(recursive: true);
      });
    });

    await tester.pumpWidget(
      NexusPigApp(
        controller: env!.controller,
        exchangeRateController: env.exchangeController,
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 1200));

    await tester.tap(find.text('USD').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 600));

    await expectLater(
      find.byType(NexusPigApp),
      matchesGoldenFile('../docs/screenshots/$_stage/06_conversion_error_390x844.png'),
    );
  });

  // 7-12. Piggy bank silhouette fill verification at 0%, 25%, 50%, 75%, 100%, >100%
  final pigLevels = <(String, List<String>)>[
    ('07_pig_00_390x844', const <String>[]),
    ('08_pig_25_390x844', const <String>['4 250 000']),
    ('09_pig_50_390x844', const <String>['8 500 000']),
    ('10_pig_75_390x844', const <String>['12 750 000']),
    ('11_pig_100_390x844', const <String>['17 000 000']),
    ('12_pig_115_overfunded_390x844', const <String>['17 000 000', '2 550 000']),
  ];

  for (final (name, deposits) in pigLevels) {
    testWidgets('capture $name', (tester) async {
      const dpr = 2.0;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = const Size(390 * dpr, 844 * dpr);
      addTearDown(tester.view.reset);

      final env = await tester.runAsync(
        () => _createEnv(uzsDeposits: deposits),
      );
      addTearDown(() async {
        await tester.runAsync(() async {
          env!.controller.dispose();
          env.exchangeController.dispose();
          await env.db.close();
          await env.dir.delete(recursive: true);
        });
      });

      await tester.pumpWidget(
        NexusPigApp(
          controller: env!.controller,
          exchangeRateController: env.exchangeController,
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 1400));

      await expectLater(
        find.byType(NexusPigApp),
        matchesGoldenFile('../docs/screenshots/$_stage/$name.png'),
      );
    });
  }
}
