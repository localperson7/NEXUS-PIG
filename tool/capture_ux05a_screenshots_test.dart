// Captures the UX-05A screens with the real app, Rust engine and temporary
// SQLite data:
// flutter test --update-goldens tool/capture_ux05a_screenshots_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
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
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

const _overrideStage = String.fromEnvironment('SCREENSHOT_STAGE');
const _stage = 'stage06b1_final/regression/ux05a';
const _stage06c = 'stage06c_final/regression/ux05a';
const _updatedGoldens = {
  '04_goal_form_empty_360x800',
  '04_goal_form_empty_390x844',
  '04_goal_form_empty_430x932',
  '06_goal_form_name_error_360x800_text130',
  '07_goal_form_date_error_360x800_text130',
  '08_goal_form_manual_date_keyboard_390x844',
  '09_goal_form_preset_synced_430x932',
};

String _goldenStage(String name) {
  if (_overrideStage.isNotEmpty) return _overrideStage;
  return _updatedGoldens.contains(name) ? _stage06c : _stage;
}

const _engine = RustSavingsEngine();
final _ratesAt = DateTime.utc(2027, 3, 10, 9);

class _Provider implements ExchangeRateProvider {
  bool isOffline = false;

  @override
  String get providerId => 'cbu_fixture';

  @override
  String get providerLabel => 'ЦБ РУз · тестовые данные';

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
            effectiveAt: _ratesAt,
            retrievedAt: _ratesAt,
          ),
        )
        .toList(growable: false);
  }
}

class _Fixture {
  _Fixture(this.dir, this.db, this.goals, this.rates, this.provider);

  final Directory dir;
  final GoalsDatabase db;
  final GoalsController goals;
  final ExchangeRateController rates;
  final _Provider provider;

  Future<void> close() async {
    goals.dispose();
    rates.dispose();
    await db.close();
    await dir.delete(recursive: true);
  }
}

DateTime _now = DateTime(2027, 3, 10, 12);

Future<_Fixture> _setUp(
  WidgetTester tester,
  Size size, {
  double textScale = 1,
  bool withSavings = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  _now = DateTime(2027, 3, 10, 12);
  final fixture = (await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('nexus_ux05a_');
    final db = await GoalsDatabase.open(customPath: p.join(dir.path, 'g.db'));
    final provider = _Provider();
    final goals = GoalsController(
      repository: SqliteGoalsRepository(db),
      transactionsRepository: SqliteTransactionsRepository(db),
      imageStore: LocalGoalImageStore(baseDirectory: dir),
      engine: _engine,
      clock: () => _now,
    );
    final rates = ExchangeRateController(
      provider: provider,
      cache: SqliteExchangeRateCache(db),
      engine: _engine,
      clock: () => _now,
    );
    await goals.load();
    await rates.loadCached();
    await rates.refreshRates();
    if (withSavings) {
      final goal = await goals.createGoal(
        rawName: 'Отпуск в Самарканде',
        rawTargetAmount: '17 000 000',
        currency: CurrencyDto.uzs,
      );
      await goals.recordDeposit(
        goalId: goal.id,
        rawAmount: '1 000 000',
        requestedCurrency: CurrencyDto.uzs,
      );
    }
    return _Fixture(dir, db, goals, rates, provider);
  }))!;
  addTearDown(() => tester.runAsync(fixture.close));
  await tester.pumpWidget(
    NexusPigApp(
      controller: fixture.goals,
      exchangeRateController: fixture.rates,
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}

Future<void> _capture(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(NexusPigApp),
    matchesGoldenFile('../docs/screenshots/${_goldenStage(name)}/$name.png'),
  );
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

final _sheet = find.byType(BottomSheet);
Finder _inSheet(Finder finder) => find.descendant(of: _sheet, matching: finder);

Future<void> _openWithdrawal(WidgetTester tester, String currency) async {
  await _tap(
    tester,
    find.descendant(
      of: find.byType(HomeScreen),
      matching: find.text('Забрать из копилки'),
    ),
  );
  await _tap(
    tester,
    find.descendant(
      of: _inSheet(find.byType(DisplayCurrencySelector)),
      matching: find.text(currency),
    ),
  );
}

Future<void> _openGoalStudio(WidgetTester tester) async {
  await _tap(tester, find.text('Создать цель').first);
  expect(find.byType(GoalStudioScreen), findsOneWidget);
}

final _studioFields = find.descendant(
  of: find.byType(GoalStudioScreen),
  matching: find.byType(TextFormField),
);

Future<void> _loadFonts() async {
  const fontAssets = {
    'NotoSans': [
      'assets/fonts/NotoSans-Regular.ttf',
      'assets/fonts/NotoSans-Medium.ttf',
      'assets/fonts/NotoSans-Bold.ttf',
    ],
    'JetBrainsMono': [
      'assets/fonts/JetBrainsMono-Regular.ttf',
      'assets/fonts/JetBrainsMono-Medium.ttf',
      'assets/fonts/JetBrainsMono-SemiBold.ttf',
    ],
    'MaterialIcons': ['fonts/MaterialIcons-Regular.otf'],
  };
  for (final entry in fontAssets.entries) {
    final loader = FontLoader(entry.key);
    for (final asset in entry.value) {
      loader.addFont(rootBundle.load(asset));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(() async {
    final library = File('rust/target/debug/libnexus_pig_core.so')
        .absolute
        .path;
    await RustLib.init(externalLibrary: ExternalLibrary.open(library));
    GoalsDatabase.ensurePlatformFactoryInitialized();
    await _loadFonts();
    if (_overrideStage.isNotEmpty) {
      await Directory('docs/screenshots/$_overrideStage')
          .create(recursive: true);
    }
  });

  const sizes = [
    ('360x800', Size(360, 800)),
    ('390x844', Size(390, 844)),
    ('430x932', Size(430, 932)),
  ];

  for (final (label, size) in sizes) {
    testWidgets('USD withdrawal preview at $label', (tester) async {
      await _setUp(tester, size);
      await _openWithdrawal(tester, 'USD');
      await tester.enterText(
        _inSheet(find.byType(TextFormField)).at(0),
        '10.00',
      );
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(_inSheet(find.text('120 177 UZS')), findsOneWidget);
      expect(_inSheet(find.text('879 823 UZS')), findsOneWidget);
      await _capture(tester, '01_withdraw_usd_preview_$label');
      await tester.ensureVisible(
        _inSheet(find.text('Например, покупка или расходы')),
      );
      await tester.pumpAndSettle();
      await _capture(tester, '02_withdraw_note_hint_$label');
    });

    testWidgets('empty Goal Studio at $label', (tester) async {
      await _setUp(tester, size, withSavings: false);
      await _openGoalStudio(tester);
      await tester.ensureVisible(find.text('Формат: ДД.ММ.ГГГГ'));
      await tester.pumpAndSettle();
      await _capture(tester, '04_goal_form_empty_$label');
    });
  }

  testWidgets('withdrawal with keyboard open', (tester) async {
    await _setUp(tester, const Size(360, 800));
    await _openWithdrawal(tester, 'USD');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.enterText(_inSheet(find.byType(TextFormField)).at(0), '10.00');
    await tester.pumpAndSettle();
    await _capture(tester, '03_withdraw_usd_keyboard_360x800');
  });

  testWidgets('stale EUR rate needs confirmation', (tester) async {
    final fixture = await _setUp(tester, const Size(390, 844));
    _now = DateTime(2027, 3, 14, 12);
    fixture.provider.isOffline = true;
    await _openWithdrawal(tester, 'EUR');
    await tester.enterText(_inSheet(find.byType(TextFormField)).at(0), '20.00');
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final confirm = _inSheet(
      find.text('Подтверждаю снятие по устаревшему курсу'),
    );
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    expect(_inSheet(find.text('263 596 UZS')), findsOneWidget);
    await _capture(tester, '05_withdraw_eur_stale_390x844');
  });

  testWidgets('Goal Studio errors at large text', (tester) async {
    await _setUp(
      tester,
      const Size(360, 800),
      textScale: 1.3,
      withSavings: false,
    );
    await _openGoalStudio(tester);
    await tester.enterText(_studioFields.at(2), '31.02.2027');
    final submit = find.widgetWithText(FilledButton, 'Создать цель');
    await _tap(tester, submit);
    await tester.ensureVisible(
      find.text('Введите название цели, например: На отпуск'),
    );
    await tester.pumpAndSettle();
    await _capture(tester, '06_goal_form_name_error_360x800_text130');
    await tester.ensureVisible(find.textContaining('Неверная дата'));
    await tester.pumpAndSettle();
    await _capture(tester, '07_goal_form_date_error_360x800_text130');
  });

  testWidgets('Goal Studio manual date with keyboard', (tester) async {
    await _setUp(tester, const Size(390, 844), withSavings: false);
    await _openGoalStudio(tester);
    await tester.enterText(_studioFields.at(0), 'На отпуск');
    await tester.enterText(_studioFields.at(1), '5 000 000');
    await tester.showKeyboard(_studioFields.at(2));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.resetViewInsets);
    await tester.enterText(_studioFields.at(2), '17.07.2027');
    await tester.pumpAndSettle();
    await tester.ensureVisible(_studioFields.at(2));
    await tester.pumpAndSettle();
    await _capture(tester, '08_goal_form_manual_date_keyboard_390x844');
  });

  testWidgets('Goal Studio preset synchronised', (tester) async {
    await _setUp(tester, const Size(430, 932), withSavings: false);
    await _openGoalStudio(tester);
    await _tap(tester, find.text('+6 мес'));
    expect(find.text('10.09.2027'), findsOneWidget);
    await tester.ensureVisible(find.text('+6 мес'));
    await tester.pumpAndSettle();
    await _capture(tester, '09_goal_form_preset_synced_430x932');
  });
}
