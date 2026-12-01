// Captures Stage 06 screens with the real app, Rust engine and a temporary
// SQLite ledger:
// flutter test --update-goldens tool/capture_stage06a_screenshots_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';

import '../test/support/history_app_fixture.dart';

const _stage = String.fromEnvironment(
  'SCREENSHOT_STAGE',
  defaultValue: 'stage06b1_final/regression/stage06a',
);
Future<void> capture(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull);
  await expectLater(
    find.byType(NexusPigApp),
    matchesGoldenFile('../docs/screenshots/$_stage/$name.png'),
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

  const sizes = [
    ('360x800', Size(360, 800)),
    ('390x844', Size(390, 844)),
    ('430x932', Size(430, 932)),
  ];

  group('History', () {
    for (final (label, size) in sizes) {
      testWidgets('populated at $label', (tester) async {
        await setUpFixture(tester, size, seed: seedLedger, tab: 2);
        expect(find.text('История'), findsWidgets);
        await capture(tester, 'h01_history_populated_$label');
      });
    }

    testWidgets('empty', (tester) async {
      await setUpFixture(tester, const Size(390, 844), tab: 2);
      expect(find.text('Операций пока нет'), findsOneWidget);
      await capture(tester, 'h02_history_empty_390x844');
    });

    testWidgets('filters and details', (tester) async {
      await setUpFixture(
        tester,
        const Size(390, 844),
        seed: seedLedger,
        tab: 2,
      );
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey<String>('history-kind-deposits')),
      );
      await capture(tester, 'h03_history_deposits_390x844');
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey<String>('history-kind-withdrawals')),
      );
      await capture(tester, 'h04_history_withdrawals_390x844');

      await tapAndSettle(tester, find.text('Покупка билетов'));
      expect(find.text('120 177 UZS'), findsWidgets);
      await capture(tester, 'h05_history_cross_detail_390x844');
      Navigator.of(tester.element(find.text('Конвертация'))).pop();
      await tester.pumpAndSettle();

      await tapAndSettle(
        tester,
        find.byKey(const ValueKey<String>('history-kind-corrections')),
      );
      await capture(tester, 'h06_history_corrections_390x844');
      await tapAndSettle(tester, find.text('Ошибочная запись').first);
      await capture(tester, 'h07_history_reversed_detail_390x844');
    });

    testWidgets('one goal with monthly activity', (tester) async {
      await setUpFixture(
        tester,
        const Size(390, 844),
        seed: seedLedger,
        tab: 2,
      );
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey<String>('history-goal')),
      );
      await tapAndSettle(
        tester,
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Отпуск в Самарканде'),
        ),
      );
      await tapAndSettle(tester, find.text('По месяцам'));
      expect(
        find.byKey(const ValueKey<String>('history-months')),
        findsOneWidget,
      );
      await capture(tester, 'h09_history_goal_months_390x844');
    });

    testWidgets('search, combined filters and deposit details', (tester) async {
      await setUpFixture(
        tester,
        const Size(390, 844),
        seed: seedLedger,
        tab: 2,
      );
      final search = find.byKey(const ValueKey('history-search'));
      await tester.enterText(search, 'ОБМЕН');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(milliseconds: 250));
      await settleWithIo(tester);
      expect(find.text('Обмен остатка'), findsOneWidget);
      await capture(tester, 'h10_search_390x844');

      await tapAndSettle(
        tester,
        find.byKey(const ValueKey('history-kind-deposits')),
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('history-goal')));
      await tapAndSettle(
        tester,
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Ноутбук для учёбы'),
        ),
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('history-period')));
      await tapAndSettle(tester, find.text('Этот месяц'));
      expect(find.text('Обмен остатка'), findsOneWidget);
      expect(find.text('Подарок на день рождения'), findsNothing);
      await capture(tester, 'h11_combined_390x844');

      await tapAndSettle(tester, find.text('Обмен остатка'));
      expect(find.text('50.00 EUR'), findsWidgets);
      expect(find.text('54.83 USD'), findsOneWidget);
      await capture(tester, 'h12_cross_deposit_390x844');
    });

    testWidgets('large ledger, long text and reduced motion', (tester) async {
      await setUpFixture(
        tester,
        const Size(360, 800),
        textScale: 1.5,
        reducedMotion: true,
        tab: 2,
        seed: seedLargeHistory,
      );
      expect(find.text('3 120 записей'), findsOneWidget);
      await capture(tester, 'h13_large_360x800_text150');
      final entry = find.byKey(
        const ValueKey('history-entry-large-history-3119'),
      );
      await tapAndSettle(tester, entry);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Резерв на поездки и непредвиденные расходы'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.textContaining('Отложил часть зарплаты на поездку'),
        ),
        findsOneWidget,
      );
      await capture(tester, 'h14_long_detail_360x800_text150');
    });

    testWidgets('large ledger paginates', (tester) async {
      await setUpFixture(
        tester,
        const Size(430, 932),
        tab: 2,
        seed: seedLargeHistory,
      );
      final nextPage = find.byKey(
        const ValueKey('history-entry-large-history-3087'),
      );
      for (
        var scrolls = 0;
        scrolls < 20 && nextPage.hitTestable().evaluate().isEmpty;
        scrolls++
      ) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -480));
        await settleWithIo(tester, rounds: 2);
      }
      await settleWithIo(tester);
      expect(nextPage.hitTestable(), findsOneWidget);
      await capture(tester, 'h15_next_page_430x932');
    });
  });
}
