// Render the actual goal and completion flows against disposable SQLite databases.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import '../test/support/history_app_fixture.dart';
import '../test/support/stage06c_fixture.dart';
import '../test/support/theme_app_fixture.dart';

const _stage = String.fromEnvironment(
  'SCREENSHOT_STAGE',
  defaultValue: 'stage06c_final',
);
const _letter =
    'Привет, будущий я!\n\n'
    'Помнишь, как ты записал первый взнос? Тогда эта покупка казалась далёкой. '
    'Ты откладывал понемногу и научился продолжать, даже когда планы менялись.\n\n'
    'Устрой себе вечер без спешки. Позвони тем, кто поддерживал тебя, '
    'и вспомни, как всё начиналось.';
const _goal = 'Ноутбук для учёбы';

Future<void> _capture(WidgetTester tester, String file) async {
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(NexusPigApp),
    matchesGoldenFile('../docs/screenshots/$_stage/$file.png'),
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
    await Directory('docs/screenshots/$_stage').create(recursive: true);
  });

  testWidgets(
    'Emerald full walkthrough with timed fill, sweep and text frames',
    (tester) async {
      final fixture = await setUpFixture(tester, const Size(390, 844));
      Future<void> shot(String label) =>
          _capture(tester, 'emerald_${label}_390x844');
      await openGoalStudio(tester, _goal, '1 000 000');
      await shot('01_goal_studio');
      await tapAndSettle(tester, stageKey('goal-future-me'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.enterText(stageKey('future-me-text'), _letter);
      await tester.pumpAndSettle();
      await shot('02_editor_keyboard');
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tapAndSettle(tester, stageKey('future-me-editor-save'));
      await tapAndSettle(tester, find.text('Создать цель'));
      await tapAndSettle(tester, stageNav('Цели'));
      expect(find.text('Письмо сохранено'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await shot('03_existing_goal');
      await tapAndSettle(tester, stageNav('Главная'));

      await prepareDeposit(tester, '990000');
      await settleWithIo(tester);
      expect(fixture.goals.featuredGoal!.savedMinor, 990000);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await shot('04_at_99_percent');
      await prepareDeposit(tester, '10000');
      await waitForCelebrationStart(tester);
      await tester.pump(const Duration(milliseconds: 250));
      expect(stageKey('celebration-close').hitTestable(), findsOneWidget);
      await shot('05_fill_frame');
      await tester.pump(const Duration(milliseconds: 842));
      await shot('06_sweep_frame');
      await tester.pump(const Duration(milliseconds: 242));
      await shot('07_congratulations_frame');
      await tester.pumpAndSettle();
      await shot('08_exact_completion');
      await tapAndSettle(tester, stageKey('celebration-reveal'));
      await shot('09_letter');
      await tapAndSettle(tester, stageKey('celebration-close'));
      await tester.ensureVisible(stageKey('home-future-me'));
      await tester.pumpAndSettle();
      await shot('10_completed_goal');
      await tapAndSettle(tester, stageNav('Настройки'));
      await tapAndSettle(tester, stageKey('open-theme-picker'));
      await shot('11_theme_picker');
      await tapAndSettle(tester, stageKey('theme-ocean'));
      expect(stageKey('theme-ocean'), findsNothing);
      expect(
        tester.element(stageKey('open-theme-picker')).nexusColors,
        NexusColors.forTheme(NexusThemeId.ocean),
      );
      await _capture(tester, 'ocean_12_picker_dismissed_390x844');
    },
  );

  for (final theme in NexusThemeId.values.skip(1)) {
    testWidgets('${theme.label} goal celebration at mobile width', (
      tester,
    ) async {
      final small =
          theme == NexusThemeId.crimson || theme == NexusThemeId.monochrome;
      final reduced = theme == NexusThemeId.monochrome;
      final withLetter = theme == NexusThemeId.ocean || reduced;
      final viewport = small ? '360x800' : '430x932';
      final app = await mountThemeApp(
        tester,
        theme: theme,
        size: small ? const Size(360, 800) : const Size(430, 932),
        seed: false,
        systemReducedMotion: reduced,
        textScale: reduced ? 1.5 : 1,
      );
      await tester.runAsync(
        () => app.ledger.goals.createGoal(
          rawName: 'Семейное путешествие по Узбекистану',
          rawTargetAmount: '12017',
          currency: CurrencyDto.uzs,
          futureMe: withLetter ? const FutureMeEdit(_letter) : null,
        ),
      );
      await settleWithIo(tester);
      final overfund =
          theme == NexusThemeId.crimson || theme == NexusThemeId.amethyst;
      await prepareDeposit(tester, overfund ? '1.00' : '12017', usd: overfund);
      await waitForCelebrationStart(tester);
      if (theme == NexusThemeId.crimson) {
        await tester.pump(const Duration(milliseconds: 250));
        await _capture(tester, 'crimson_cross_currency_fill_360x800');
      }
      await tester.pumpAndSettle();
      final name = reduced
          ? 'reduced_motion_text150'
          : withLetter
          ? 'completion_with_letter'
          : 'overfunded_without_letter';
      expect(
        tester.element(celebration).nexusColors,
        NexusColors.forTheme(theme),
      );
      await _capture(tester, '${theme.storageId}_${name}_$viewport');
      if (withLetter) {
        await tapAndSettle(tester, stageKey('celebration-reveal'));
        await _capture(tester, '${theme.storageId}_letter_$viewport');
        if (reduced) {
          final letter = stageKey('future-me-revealed');
          await tester.drag(letter, const Offset(0, -450));
          await tester.pumpAndSettle();
          await _capture(tester, 'monochrome_letter_scrolled_$viewport');
        }
      }
    });
  }
  testWidgets('maximum UZS amount and long name at 150% text scale', (
    tester,
  ) async {
    const name = 'Долгое путешествие по Узбекистану с семьёй и друзьями';
    final app = await mountThemeApp(
      tester,
      theme: NexusThemeId.monochrome,
      size: const Size(360, 800),
      textScale: 1.5,
      systemReducedMotion: true,
      seed: false,
    );
    await tester.runAsync(
      () => app.ledger.goals.createGoal(
        rawName: name,
        rawTargetAmount: '900000000000000',
        currency: CurrencyDto.uzs,
      ),
    );
    await settleWithIo(tester);
    await prepareDeposit(tester, '900000000000000');
    await waitForCelebrationStart(tester);
    await tester.pumpAndSettle();
    expect(app.ledger.goals.featuredGoal!.savedMinor, 900000000000000);
    expect(find.text(name), findsOneWidget);
    await _capture(tester, 'monochrome_max_amount_text150_360x800');
  });
}
