// Run with --update-goldens. Evidence is written to the ignored dist directory.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';
import 'package:nexus_pig/features/exchange/presentation/widgets/display_currency_selector.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/planner/presentation/savings_planner_screen.dart';
import 'package:nexus_pig/features/settings/presentation/settings_screen.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import '../test/support/history_app_fixture.dart';
import '../test/support/stage06c_fixture.dart';
import '../test/support/theme_app_fixture.dart';

const _pass = String.fromEnvironment(
  'CURRENCY_QA_PASS',
  defaultValue: 'native',
);
const _directory = 'dist/v1.1-currency-qa/$_pass';

Future<void> _loadFonts() async {
  final icons = FontLoader('MaterialIcons')
    ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await icons.load();
  const families = {
    'NotoSans': ['Regular', 'Medium', 'Bold'],
    'JetBrainsMono': ['Regular', 'Medium', 'SemiBold'],
  };
  for (final MapEntry(key: family, value: weights) in families.entries) {
    final loader = FontLoader(family);
    for (final weight in weights) {
      loader.addFont(rootBundle.load('assets/fonts/$family-$weight.ttf'));
    }
    await loader.load();
  }
}

Future<void> _close(WidgetTester tester, Finder route) async {
  Navigator.of(tester.element(route)).pop();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await initializeHistoryRust();
    await _loadFonts();
    await Directory(_directory).create(recursive: true);
  });

  for (final theme in NexusThemeId.values) {
    for (final width in [360, 390, 430]) {
      final height = {360: 800, 390: 844, 430: 932}[width]!;
      testWidgets('${theme.storageId} ${width}x$height at 150%', (
        tester,
      ) async {
        final app = await mountThemeApp(
          tester,
          theme: theme,
          size: Size(width.toDouble(), height.toDouble()),
          textScale: 1.5,
          systemReducedMotion: true,
          seed: false,
        );
        await tester.runAsync(() async {
          final f = app.ledger;
          final rub = await f.goals.createGoal(
            rawName: 'Резерв на переезд',
            rawTargetAmount: '4 000 000 000.00',
            currency: CurrencyDto.rub,
            deadline: DateTime(2027, 6, 25),
            makeFeatured: true,
          );
          final byn = await f.goals.createGoal(
            rawName: 'Поездка к друзьям',
            rawTargetAmount: '1000.50',
            currency: CurrencyDto.byn,
          );
          await f.record(
            rub.id,
            TransactionKindDto.deposit,
            '2 250 000 000.10',
            f.now,
          );
          await f.record(byn.id, TransactionKindDto.deposit, '123.45', f.now);
          await f.goals.load();
        });
        await tester.pumpAndSettle();

        Future<void> shot(String screen) async {
          expect(tester.takeException(), isNull);
          final file = '${theme.storageId}-${width}x$height-$screen.png';
          await expectLater(
            find.byType(NexusPigApp),
            matchesGoldenFile('../$_directory/$file'),
          );
        }

        await shot('home');
        await tapAndSettle(tester, stageKey('home-open-planner'));
        final planner = find.byType(SavingsPlannerScreen);
        await shot('planner');
        await _close(tester, planner);

        await tapAndSettle(tester, stageNav('Настройки'));
        final controls = stageKey('currency-visible-rub');
        if (controls.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            controls,
            160,
            scrollable: find
                .descendant(
                  of: find.byType(SettingsScreen),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        }
        await tester.ensureVisible(find.text('Валюта отображения'));
        await tester.pumpAndSettle();
        expect(tester.getSize(controls).height, greaterThanOrEqualTo(48));
        await shot('settings');
        await tapAndSettle(tester, controls);
        expect(
          app.settings.settings.visibleCurrencies,
          isNot(contains(CurrencyDto.rub)),
        );

        await tapAndSettle(tester, stageNav('Главная'));
        expect(find.textContaining('RUB', findRichText: true), findsWidgets);
        await shot('hidden-rub-home');

        await tapAndSettle(tester, find.text('Добавить деньги'));
        final sheet = find.byType(BottomSheet);
        expect(
          find.descendant(
            of: sheet,
            matching: find.text('RUB — валюта цели, скрыта в настройках'),
          ),
          findsOneWidget,
        );
        await tester.enterText(
          find.byType(TextFormField).first,
          '123456789.12',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await shot('deposit');
        await _close(tester, sheet);
        await tapAndSettle(tester, find.text('Забрать из копилки'));
        await tester.enterText(find.byType(TextFormField).first, '1000.25');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await shot('withdrawal');
        await _close(tester, sheet);

        await tapAndSettle(tester, stageNav('Цели'));
        await tapAndSettle(tester, find.text('Изменить').first);
        final studio = find.byType(GoalStudioScreen);
        final contextNote = find.text(
          'RUB — валюта этой цели, скрыта в настройках',
        );
        final scroll = find
            .descendant(of: studio, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(contextNote, 145, scrollable: scroll);
        await tester.pumpAndSettle();
        await shot('edit-hidden-rub');
        await _close(tester, studio);

        await tapAndSettle(tester, stageNav('Главная'));
        await tapAndSettle(tester, find.byTooltip('Новая цель'));
        final bynOption = find.text('BYN · Br');
        await tester.scrollUntilVisible(
          bynOption,
          135,
          scrollable: find
              .descendant(of: studio, matching: find.byType(Scrollable))
              .first,
        );
        await tapAndSettle(tester, bynOption);
        expect(find.text('RUB · ₽'), findsNothing);
        await shot('new-byn-goal');
        await _close(tester, studio);

        await tapAndSettle(tester, stageNav('История'));
        await shot('history');
        expect(
          find.byType(DisplayCurrencySelector).hitTestable(),
          findsNothing,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
