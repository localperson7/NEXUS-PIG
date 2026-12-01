// Flutter goldens for Settings Studio using disposable SQLite and real Rust.
// flutter test --update-goldens tool/capture_stage06b_screenshots_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/settings/data/data_export_service.dart';
import 'package:nexus_pig/features/settings/data/sqlite_settings_repository.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/presentation/settings_screen.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import '../test/support/history_app_fixture.dart';

const _overrideStage = String.fromEnvironment('SCREENSHOT_STAGE');
const _stage = 'stage06b1_final/regression/stage06b';
const _stage06c = 'stage06c_final/regression/stage06b';
const _updatedGoldens = {
  's03_rates_390x844',
  's04_rates_offline_390x844',
  's05_privacy_390x844',
  's06_export_saved_390x844',
  's07_export_replace_390x844',
};

String _goldenStage(String name) {
  if (_overrideStage.isNotEmpty) return _overrideStage;
  return _updatedGoldens.contains(name) ? _stage06c : _stage;
}

const _appInfo = AppInfo(
  version: '1.0.0',
  buildNumber: '1',
  rustCoreVersion: '0.1.0',
);

class _Picker implements ExportLocationPicker {
  const _Picker(this.path);
  final String path;

  @override
  Future<String> pickSavePath(String suggestedName) async => path;
}

Future<void> _loadFonts() async {
  const assets = {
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
  for (final entry in assets.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      loader.addFont(rootBundle.load(path));
    }
    await loader.load();
  }
}

Future<Fixture> _mount(
  WidgetTester tester,
  Size size, {
  double textScale = 1,
  bool reducedMotion = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reducedMotion);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final (fixture, settings) = (await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('nexus_settings_visual_');
    final fixture = Fixture(dir);
    fixture.now = DateTime(2027, 3, 10, 18);
    await fixture.open();
    await fixture.goals.createGoal(
      rawName: 'Резерв на поездку',
      rawTargetAmount: '2 500 000',
      currency: CurrencyDto.uzs,
    );
    final settings = SettingsController(
      repository: SqliteSettingsRepository(fixture.db),
    );
    await settings.load();
    return (fixture, settings);
  }))!;
  addTearDown(
    () => tester.runAsync(() async {
      settings.dispose();
      await fixture.close();
      await fixture.dir.delete(recursive: true);
    }),
  );
  await tester.pumpWidget(
    NexusPigApp(
      controller: fixture.goals,
      exchangeRateController: fixture.rates,
      settingsController: settings,
      appInfo: _appInfo,
      exportService: DataExportService(
        fixture.db,
        appInfo: _appInfo,
        clock: () => fixture.now,
      ),
      exportPicker: _Picker(
        '${fixture.dir.path}/nexus-pig-export-2027-03-10.json',
      ),
      initialTabIndex: 3,
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}

Finder _key(String name) => find.byKey(ValueKey(name));

Future<void> _capture(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(NexusPigApp),
    matchesGoldenFile('../docs/screenshots/${_goldenStage(name)}/$name.png'),
  );
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  final list = find.descendant(
    of: find.byType(SettingsScreen),
    matching: find.byType(Scrollable),
  );
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, 220, scrollable: list.first);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await initializeHistoryRust();
    await _loadFonts();
    if (_overrideStage.isNotEmpty) {
      await Directory('docs/screenshots/$_overrideStage')
          .create(recursive: true);
    }
  });

  for (final (label, size) in [
    ('360x800', const Size(360, 800)),
    ('390x844', const Size(390, 844)),
    ('430x932', const Size(430, 932)),
  ]) {
    testWidgets('overview $label', (tester) async {
      await _mount(tester, size);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await _capture(tester, 's01_overview_$label');
    });
  }

  testWidgets('CachyOS shows the platform haptic capability', (tester) async {
    await _mount(tester, const Size(390, 844));
    expect(find.text('Доступен на Android и iOS'), findsOneWidget);
    await _capture(tester, 's10_linux_390x844');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('appearance, preferred currency and rates', (tester) async {
    final fixture = await _mount(tester, const Size(390, 844));
    await tester.tap(_key('settings-animations'));
    await settleWithIo(tester);
    await tester.tap(_key('settings-reduce-motion'));
    await settleWithIo(tester);
    await tester.tap(_key('settings-currency-usd'));
    await settleWithIo(tester);
    expect(fixture.rates.displayCurrencyOverride, CurrencyDto.usd);
    await _capture(tester, 's02_preferences_usd_390x844');

    await _reveal(tester, find.text('Курсы валют'));
    final list = find
        .descendant(
          of: find.byType(SettingsScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    final position = tester.state<ScrollableState>(list).position;
    final ratesOffset = position.pixels;
    await _capture(tester, 's03_rates_390x844');
    fixture.provider.isOffline = true;
    await _reveal(tester, _key('settings-refresh-rates'));
    await tester.tap(_key('settings-refresh-rates'));
    await settleWithIo(tester);
    expect(find.text('Нет подключения к интернету.'), findsOneWidget);
    position.jumpTo(ratesOffset);
    await tester.pumpAndSettle();
    await _capture(tester, 's04_rates_offline_390x844');
  });

  testWidgets('privacy and JSON export', (tester) async {
    final fixture = await _mount(tester, const Size(390, 844));
    await _reveal(tester, find.text('Данные и приватность'));
    await _capture(tester, 's05_privacy_390x844');
    final export = _key('settings-export');
    await _reveal(tester, export);
    await tester.tap(export);
    await settleWithIo(tester);
    expect(find.textContaining('Файл сохранён'), findsOneWidget);
    expect(
      await tester.runAsync(
        () =>
            File('${fixture.dir.path}/nexus-pig-export-2027-03-10.json')
                .exists(),
      ),
      isTrue,
    );
    await _capture(tester, 's06_export_saved_390x844');

    await tester.tap(export);
    final confirmation = find.text('Файл уже существует');
    for (
      var frame = 0;
      frame < 60 && confirmation.evaluate().isEmpty;
      frame++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 12)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(confirmation, findsOneWidget);
    await _capture(tester, 's07_export_replace_390x844');
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Отмена'),
      ),
    );
    await settleWithIo(tester);
  });

  testWidgets('large text, system reduced motion and about', (tester) async {
    await _mount(
      tester,
      const Size(360, 800),
      textScale: 1.5,
      reducedMotion: true,
    );
    expect(find.text('Включено системой'), findsOneWidget);
    await _capture(tester, 's08_system_motion_text150_360x800');
    await _reveal(tester, find.text('Лицензии компонентов'));
    await _capture(tester, 's09_about_text150_360x800');
  });
}
