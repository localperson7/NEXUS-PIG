// Render the six major screens with each theme against disposable data.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';
import 'package:nexus_pig/features/history/presentation/history_screen.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';
import 'package:nexus_pig/features/planner/presentation/savings_planner_screen.dart';

import '../test/support/history_app_fixture.dart';
import '../test/support/theme_app_fixture.dart';

const _overrideStage = String.fromEnvironment('SCREENSHOT_STAGE');
const _stage = 'stage06b1_final';
const _stage06c = 'stage06c_final/regression/stage06b1';
const _updatedGoldens = {
  'crimson_date_dialog_390x844',
  'crimson_goal_studio_error_390x844',
  'ocean_goal_studio_430x932',
};

String _goldenStage(String name) {
  if (_overrideStage.isNotEmpty) return _overrideStage;
  return _updatedGoldens.contains(name) ? _stage06c : _stage;
}

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _nav(String text) => find.descendant(
  of: find.byType(NexusBottomNavBar),
  matching: find.text(text),
);

Future<void> _capture(WidgetTester tester, String file) async {
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(NexusPigApp),
    matchesGoldenFile('../docs/screenshots/${_goldenStage(file)}/$file.png'),
  );
}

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
    await initializeHistoryRust();
    await _loadFonts();
    if (_overrideStage.isNotEmpty) {
      await Directory('docs/screenshots/$_overrideStage')
          .create(recursive: true);
    }
  });

  const viewports = [
    (Size(360, 800), '360x800'),
    (Size(390, 844), '390x844'),
    (Size(430, 932), '430x932'),
  ];
  for (final theme in NexusThemeId.values) {
    testWidgets('${theme.label} renders on all six screens', (tester) async {
      final (size, viewport) = viewports[theme.index % viewports.length];
      await mountThemeApp(tester, theme: theme, size: size);
      final home = find.byType(HomeScreen);
      expect(tester.element(home).nexusColors, NexusColors.forTheme(theme));
      Future<void> shot(String page) =>
          _capture(tester, '${theme.storageId}_${page}_$viewport');
      await shot('home');
      for (final (otherSize, otherViewport) in viewports) {
        if (otherSize == size) continue;
        tester.view.physicalSize = otherSize;
        await tester.pumpAndSettle();
        await _capture(tester, '${theme.storageId}_home_$otherViewport');
      }
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      await tapAndSettle(tester, _nav('Цели'));
      await shot('goals');

      await tapAndSettle(tester, _nav('Главная'));
      await tapAndSettle(tester, find.text('Добавить деньги'));
      final sheet = find.byType(BottomSheet);
      expect(sheet, findsOneWidget);
      await shot('savings');
      Navigator.of(tester.element(sheet)).pop();
      await tester.pumpAndSettle();

      await tapAndSettle(tester, _key('home-open-planner'));
      final planner = find.byType(SavingsPlannerScreen);
      expect(planner, findsOneWidget);
      final chart = _key('planner-trajectory');
      if (chart.evaluate().isEmpty) {
        final scroll = find.descendant(
          of: planner,
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(chart, 250, scrollable: scroll.first);
      }
      await tester.ensureVisible(chart);
      await tester.pumpAndSettle();
      await shot('planner');
      Navigator.of(tester.element(planner)).pop();
      await tester.pumpAndSettle();

      await tapAndSettle(tester, _nav('История'));
      await tapAndSettle(tester, find.text('По месяцам'));
      expect(_key('history-months'), findsOneWidget);
      await shot('history');

      await tapAndSettle(tester, _nav('Настройки'));
      await shot('settings');
      if (theme == NexusThemeId.amethyst) {
        await tapAndSettle(tester, _key('open-theme-picker'));
        expect(_key('theme-amethyst'), findsOneWidget);
        await shot('picker');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is ListTile &&
                widget.shape is RoundedRectangleBorder &&
                (widget.shape! as RoundedRectangleBorder).side.width == 2,
          ),
          findsOneWidget,
        );
        await shot('picker_keyboard');
      }
    });
  }

  testWidgets('Monochrome at 150% with system reduced motion', (tester) async {
    await mountThemeApp(
      tester,
      theme: NexusThemeId.monochrome,
      size: const Size(360, 800),
      textScale: 1.5,
      systemReducedMotion: true,
    );
    await _capture(tester, 'monochrome_home_text150_360x800');
    await tapAndSettle(tester, _nav('Настройки'));
    await tapAndSettle(tester, _key('open-theme-picker'));
    await _capture(tester, 'monochrome_picker_text150_360x800');
  });

  testWidgets('Ocean empty History and themed Goal Studio', (tester) async {
    await mountThemeApp(
      tester,
      theme: NexusThemeId.ocean,
      size: const Size(430, 932),
      seed: false,
      tab: 2,
    );
    expect(find.byType(HistoryScreen), findsOneWidget);
    expect(find.text('Операций пока нет'), findsOneWidget);
    await _capture(tester, 'ocean_history_empty_430x932');
    await tapAndSettle(tester, find.text('Перейти к целям'));
    await tapAndSettle(tester, find.text('Создать цель'));
    expect(find.text('Новая цель'), findsOneWidget);
    await _capture(tester, 'ocean_goal_studio_430x932');
  });

  testWidgets('Crimson keeps the form error and dialog visible', (
    tester,
  ) async {
    await mountThemeApp(
      tester,
      theme: NexusThemeId.crimson,
      seed: false,
      tab: 1,
    );
    await tapAndSettle(tester, find.text('Создать цель'));
    await tapAndSettle(tester, find.text('Создать цель'));
    expect(
      find.textContaining('Введите название цели, например'),
      findsOneWidget,
    );
    await _capture(tester, 'crimson_goal_studio_error_390x844');

    final calendar = find.byTooltip('Выбрать дату в календаре');
    await tapAndSettle(tester, calendar);
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await _capture(tester, 'crimson_date_dialog_390x844');
  });
}
