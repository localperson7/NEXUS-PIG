import 'package:nexus_pig/features/goals/data/goals_database.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_theme.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';
import 'package:nexus_pig/features/home/presentation/widgets/piggy_bank_visualizer.dart';
import 'package:nexus_pig/features/settings/data/data_export_service.dart';
import 'package:nexus_pig/features/settings/data/sqlite_settings_repository.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import 'support/history_app_fixture.dart';
import 'support/theme_app_fixture.dart';

Finder _key(String key) => find.byKey(ValueKey(key));
Finder _tab(String name) => find.descendant(
  of: find.byType(NexusBottomNavBar),
  matching: find.text(name),
);

double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  return (math.max(first, second) + 0.05) / (math.min(first, second) + 0.05);
}

class _SlowThemeRepository extends InMemorySettingsRepository {
  final release = Completer<void>();

  @override
  Future<void> write(String key, String value) async {
    if (value == NexusThemeId.amethyst.storageId) await release.future;
    if (value == NexusThemeId.ocean.storageId) throw StateError('Disk failure');
    await super.write(key, value);
  }
}

void main() {
  setUpAll(initializeHistoryRust);

  test('exactly five official themes, stable IDs and Emerald fallback', () {
    const identities = {
      'emerald': (0xFF30C78B, 0xFF111513),
      'amethyst': (0xFFA78BFA, 0xFF17131F),
      'crimson': (0xFFF16C73, 0xFF1B1215),
      'ocean': (0xFF5B9CF6, 0xFF101722),
      'monochrome': (0xFFE5E7EB, 0xFF141414),
    };
    expect(
      NexusThemeId.values.map((theme) => theme.storageId),
      identities.keys,
    );
    for (final theme in NexusThemeId.values) {
      final (accent, background) = identities[theme.storageId]!;
      final material = NexusTheme.forTheme(theme);
      final palette = material.extension<NexusColors>()!;
      expect(material.colorScheme.primary, Color(accent));
      expect(material.scaffoldBackgroundColor, Color(background));
      expect(palette.primary, Color(accent));
      expect(palette.background, Color(background));
      expect(
        AppSettings.fromStored({AppSettings.colorThemeKey: theme.storageId})
            .colorTheme,
        theme,
      );
    }
    expect(const AppSettings().colorTheme, NexusThemeId.emerald);
    expect(
      AppSettings.fromStored({AppSettings.colorThemeKey: 'removed-theme'})
          .colorTheme,
      NexusThemeId.emerald,
    );
  });

  test('semantic roles meet contrast across all surfaces and transition midpoints', () {
    final palettes = NexusThemeId.values.map(NexusColors.forTheme).toList();
    for (final start in palettes) {
      for (final end in palettes) {
        for (var step = 0; step <= 20; step++) {
          final palette = start.lerp(end, step / 20);
          for (final surface in [
            palette.background,
            palette.navSurface,
            palette.surface,
            palette.elevatedSurface,
            palette.surfaceHighlight,
          ]) {
            for (final foreground in [
              palette.textPrimary,
              palette.textSecondary,
              palette.textMuted,
              palette.primary,
              palette.error,
              palette.warning,
            ]) {
              expect(
                _contrast(surface, foreground),
                greaterThanOrEqualTo(4.5),
                reason:
                    '${surface.toARGB32().toRadixString(16)} / ${foreground.toARGB32().toRadixString(16)}',
              );
            }
          }
          expect(
            _contrast(palette.ctaBackground, palette.ctaForeground),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            _contrast(palette.primary, palette.ctaForeground),
            greaterThanOrEqualTo(4.5),
          );
          expect(palette.error, palettes.first.error);
          expect(palette.warning, palettes.first.warning);
        }
      }
    }
  });

  test('rapid previews stay responsive and failed writes restore the last saved theme', () async {
    final repository = _SlowThemeRepository();
    final controller = SettingsController(repository: repository);
    addTearDown(controller.dispose);
    await controller.load();

    final first = controller.setColorTheme(NexusThemeId.amethyst);
    expect(controller.activeTheme.value, NexusThemeId.amethyst);
    final next = controller.setColorTheme(NexusThemeId.ocean);
    expect(controller.activeTheme.value, NexusThemeId.ocean);
    expect(controller.settings.colorTheme, NexusThemeId.emerald);
    repository.release.complete();
    await first;
    await next;
    expect(controller.activeTheme.value, NexusThemeId.amethyst);
    expect(controller.settings.colorTheme, NexusThemeId.amethyst);
    expect(controller.error, 'Не удалось сохранить настройку');
    expect(repository.values[AppSettings.colorThemeKey], 'amethyst');
  });

  testWidgets(
    'theme tile and options support keyboard selection and visible focus',
    (tester) async {
      final app = await mountThemeApp(tester, seed: false, tab: 3);
      final tile = _key('open-theme-picker');
      await _tabTo(tester, tile);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final ocean = _key('theme-ocean');
      await _tabTo(tester, ocean);
      for (final theme in NexusThemeId.values) {
        final size = tester.getSize(_key('theme-${theme.storageId}'));
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      final row = find.descendant(of: ocean, matching: find.byType(ListTile));
      final focused = tester.widget<ListTile>(row);
      expect((focused.shape! as RoundedRectangleBorder).side.width, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(app.settings.activeTheme.value, NexusThemeId.ocean);
      await settleWithIo(tester);
      expect(app.settings.settings.colorTheme, NexusThemeId.ocean);
      expect(ocean, findsNothing);
      expect(tile, findsOneWidget);
      await tapAndSettle(tester, tile);
      expect(tester.widget<ListTile>(row).selected, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(ocean, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'all five selections and reselecting the active theme close only the picker',
    (tester) async {
      final app = await mountThemeApp(
        tester,
        seed: false,
        tab: 3,
        reducedMotion: true,
      );
      final open = _key('open-theme-picker');
      for (final theme in [...NexusThemeId.values, NexusThemeId.monochrome]) {
        await tapAndSettle(tester, open);
        final choice = _key('theme-${theme.storageId}');
        await tapAndSettle(tester, choice);
        expect(choice, findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
        expect(open.hitTestable(), findsOneWidget);
        expect(app.settings.settings.colorTheme, theme);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'runtime styling repaints the pig and History chart without changing the ledger',
    (tester) async {
      final app = await mountThemeApp(tester);
      final pig = find.byType(PiggyBankVisualizer);
      final originalProgress = tester
          .widget<PiggyBankVisualizer>(pig)
          .clampedProgressBps;
      CustomPainter currentPig() => tester
          .widgetList<CustomPaint>(
            find.descendant(of: pig, matching: find.byType(CustomPaint)),
          )
          .map((widget) => widget.painter)
          .whereType<CustomPainter>()
          .first;
      final originalPainter = currentPig();

      final export = DataExportService(
        app.ledger.db,
        appInfo: themeTestAppInfo,
      );
      final before = (await tester.runAsync(export.buildDocument))!;
      Future<List<Map<String, Object?>>> cachedRates() => app
          .ledger
          .db
          .rawDatabase
          .query('exchange_rates', orderBy: 'source_currency, target_currency');
      final beforeRates = await tester.runAsync(cachedRates);
      await tester.runAsync(
        () => app.settings.setDisplayCurrency(CurrencyDto.eur),
      );
      await tester.runAsync(() => app.settings.setHaptics(false));
      await tester.runAsync(
        () => app.settings.setColorTheme(NexusThemeId.crimson),
      );
      expect(
        tester
            .widget<MaterialApp>(find.byType(MaterialApp))
            .themeAnimationDuration,
        const Duration(milliseconds: 220),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final blend = tester
          .element(find.byType(HomeScreen))
          .nexusColors
          .background;
      expect(
        blend,
        isNot(NexusColors.forTheme(NexusThemeId.emerald).background),
      );
      expect(
        blend,
        isNot(NexusColors.forTheme(NexusThemeId.crimson).background),
      );
      await tester.pumpAndSettle();
      expect(
        tester.element(find.byType(HomeScreen)).nexusColors,
        NexusColors.forTheme(NexusThemeId.crimson),
      );
      expect(currentPig().shouldRepaint(originalPainter), isTrue);
      expect(
        tester.widget<PiggyBankVisualizer>(pig).clampedProgressBps,
        originalProgress,
      );

      await tapAndSettle(tester, _tab('История'));
      await tapAndSettle(tester, find.text('По месяцам'));
      final chart = _key('history-months');
      Iterable<Color?> chartColors() => tester
          .widgetList<DecoratedBox>(
            find.descendant(of: chart, matching: find.byType(DecoratedBox)),
          )
          .map((widget) => widget.decoration)
          .whereType<BoxDecoration>()
          .map((box) => box.color);
      for (final theme in [
        NexusThemeId.crimson,
        NexusThemeId.ocean,
        NexusThemeId.monochrome,
      ]) {
        await tester.runAsync(() => app.settings.setColorTheme(theme));
        await tester.pumpAndSettle();
        final colors = NexusColors.forTheme(theme);
        expect(
          chartColors(),
          containsAll([colors.primary, colors.textSecondary]),
        );
        expect(
          find.textContaining('верхняя полоса — внесено, нижняя — снято'),
          findsOneWidget,
        );
      }

      final after = (await tester.runAsync(export.buildDocument))!;
      expect(await tester.runAsync(cachedRates), beforeRates);
      for (final key in ['goals', 'transactions', 'savings_plans']) {
        expect(after[key], before[key], reason: key);
      }
      expect(after['preferences'], {
        'color_theme': 'monochrome',
        'decorative_animations': true,
        'reduce_motion': false,
        'haptics': false,
        'display_currency': 'EUR',
        'visible_currencies': ['UZS', 'USD', 'EUR', 'RUB', 'BYN'],
      });

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(app.reopen);
      await app.mount(tester);
      expect(app.settings.settings.colorTheme, NexusThemeId.monochrome);
      expect(app.settings.settings.displayCurrency, CurrencyDto.eur);
      expect(app.settings.settings.haptics, isFalse);
      expect(app.ledger.rates.displayCurrencyOverride, CurrencyDto.eur);
      expect(
        tester.element(find.byType(HomeScreen)).nexusColors,
        NexusColors.forTheme(NexusThemeId.monochrome),
      );
      final values = await tester.runAsync(
        () => SqliteSettingsRepository(app.ledger.db).loadAll(),
      );
      expect(values?[AppSettings.colorThemeKey], 'monochrome');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await SqliteSettingsRepository(app.ledger.db)
            .write(AppSettings.colorThemeKey, 'unknown');
        await app.reopen();
      });
      await app.mount(tester);
      expect(app.settings.activeTheme.value, NexusThemeId.emerald);
      expect(app.settings.settings.displayCurrency, CurrencyDto.eur);
      final version = await tester.runAsync(
        () => app.ledger.db.rawDatabase.rawQuery('PRAGMA user_version'),
      );
      expect(version?.single['user_version'], GoalsDatabase.schemaVersion);
    },
  );

  for (final system in [false, true]) {
    testWidgets(
      'theme switching respects ${system ? 'system' : 'app'} reduced motion',
      (tester) async {
        final app = await mountThemeApp(
          tester,
          seed: false,
          systemReducedMotion: system,
          reducedMotion: !system,
        );
        expect(
          tester
              .widget<MaterialApp>(find.byType(MaterialApp))
              .themeAnimationDuration,
          Duration.zero,
        );
        await tester.runAsync(
          () => app.settings.setColorTheme(NexusThemeId.amethyst),
        );
        await tester.pump();
        expect(
          tester.element(find.byType(HomeScreen)).nexusColors,
          NexusColors.forTheme(NexusThemeId.amethyst),
        );
      },
    );
  }
}

Future<void> _tabTo(WidgetTester tester, Finder target) async {
  bool insideTarget() {
    final element = target.evaluate().single;
    final context = FocusManager.instance.primaryFocus?.context;
    if (identical(element, context)) return true;
    var found = false;
    context?.visitAncestorElements((ancestor) {
      found = identical(ancestor, element);
      return !found;
    });
    return found;
  }

  for (var press = 0; press < 16 && !insideTarget(); press++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
  }
  expect(insideTarget(), isTrue, reason: 'Keyboard can reach $target');
}
