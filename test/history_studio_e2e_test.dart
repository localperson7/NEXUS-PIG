import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/features/history/presentation/history_screen.dart';
import 'package:nexus_pig/features/history/state/history_controller.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';
import 'package:nexus_pig/features/planner/presentation/savings_planner_screen.dart';

import 'support/history_app_fixture.dart';

Finder _key(String value) => find.byKey(ValueKey(value));
Finder _nav(String label) => find.descendant(
  of: find.byType(NexusBottomNavBar),
  matching: find.text(label),
);

HistoryController _history(WidgetTester tester) =>
    tester.widget<HistoryScreen>(find.byType(HistoryScreen)).controller!;

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(_key('history-search'), query);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 250));
  await settleWithIo(tester);
}

void main() {
  setUpAll(initializeHistoryRust);

  testWidgets(
    'History across currencies, combined filters, reversal and restart',
    (tester) async {
      final fixture = await setUpFixture(
        tester,
        const Size(430, 932),
        seed: seedLedger,
      );
      await tapAndSettle(tester, _nav('История'));
      final history = _history(tester);
      final notes = history.entries.map((entry) => entry.transaction.note);
      expect(notes.take(3), [null, 'Покупка билетов', 'Обмен остатка']);
      expect(history.summary.map((t) => t.netMinor.toInt()), [2429823, 35483]);
      expect(history.summary.map((t) => t.count), [6, 2]);

      await tapAndSettle(tester, _key('history-goal'));
      await tapAndSettle(
        tester,
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Отпуск в Самарканде'),
        ),
      );
      await tapAndSettle(tester, _key('history-kind-withdrawals'));
      expect(history.entries.map((e) => e.transaction.note), [
        'Покупка билетов',
        'Ошибочная запись',
      ]);
      await _search(tester, 'БИЛЕТОВ');
      expect(history.entries.single.transaction.note, 'Покупка билетов');

      await tapAndSettle(tester, _key('history-period'));
      await tapAndSettle(tester, find.text('Последние 7 дней'));
      expect(history.filter.from, DateTime(2027, 3, 6));
      expect(history.filter.to, DateTime(2027, 3, 12));
      await tapAndSettle(tester, _key('history-period'));
      await tapAndSettle(tester, find.text('Последние 30 дней'));
      expect(history.filter.from, DateTime(2027, 2, 11));
      await tapAndSettle(tester, _key('history-period'));
      await tapAndSettle(tester, find.text('Этот месяц'));
      expect(history.filter.from, DateTime(2027, 3, 1));

      await tapAndSettle(tester, _key('history-period'));
      await tapAndSettle(tester, find.text('Выбрать даты'));
      final picker = find.byType(DateRangePickerDialog);
      final edit = find.descendant(
        of: picker,
        matching: find.byIcon(Icons.edit_outlined),
      );
      await tester.tap(edit);
      await tester.pumpAndSettle();
      final dates = find.descendant(
        of: picker,
        matching: find.byType(TextField),
      );
      await tester.enterText(dates.at(0), '10.03.2027');
      await tester.enterText(dates.at(1), '10.03.2027');
      await tapAndSettle(
        tester,
        find.descendant(of: picker, matching: find.text('Применить')),
      );
      expect(history.period, HistoryPeriod.custom);
      expect(history.filter.from, DateTime(2027, 3, 10));
      expect(history.filter.to, DateTime(2027, 3, 10));
      final transactionId = history.entries.single.transaction.id;
      final tripId = history.entries.single.transaction.goalId;

      await tapAndSettle(tester, _nav('Главная'));
      await tapAndSettle(tester, _nav('История'));
      expect(history.filter.query, 'БИЛЕТОВ');
      expect(history.filter.goalId, tripId);
      expect(history.filter.kind, HistoryKindFilter.withdrawals);
      expect(history.period, HistoryPeriod.custom);

      await tapAndSettle(tester, _key('history-entry-$transactionId'));
      final sheet = find.byType(BottomSheet);
      Finder details(String value) =>
          find.descendant(of: sheet, matching: find.text(value));
      expect(details('10.00 USD'), findsOneWidget);
      expect(details('120 177 UZS'), findsOneWidget);
      expect(details('1 USD = 12 017.70 UZS'), findsOneWidget);
      expect(details('ЦБ РУз · тестовые данные'), findsOneWidget);
      expect(details('10 мар 2027'), findsOneWidget);
      await tapAndSettle(tester, details('Данные записи'));
      expect(details('Время UTC'), findsOneWidget);

      await tester.scrollUntilVisible(
        _key('history-reverse'),
        180,
        scrollable: find
            .descendant(of: sheet, matching: find.byType(Scrollable))
            .first,
      );
      await tapAndSettle(tester, _key('history-reverse'));
      await tapAndSettle(tester, _key('history-confirm-reverse'));
      expect(details('Отменена обратной записью'), findsOneWidget);
      expect(
        fixture.goals.goals.firstWhere((g) => g.id == tripId).savedMinor,
        2550000,
      );
      Navigator.of(tester.element(sheet)).pop();
      await settleWithIo(tester);
      expect(history.entries.single.transaction.id, transactionId);
      expect(history.entries.single.isReversed, isTrue);
      expect(history.summary.single.netMinor.toInt(), 0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await fixture.close();
        await fixture.open();
      });
      await fixture.mount(tester);
      final home = find.byType(HomeScreen);
      expect(
        find.descendant(of: home, matching: find.textContaining('2 550 000')),
        findsWidgets,
      );
      await tapAndSettle(tester, _key('home-open-planner'));
      final planner = find.byType(SavingsPlannerScreen);
      expect(
        find.descendant(of: planner, matching: find.text('2 550 000 UZS')),
        findsOneWidget,
      );
      Navigator.of(tester.element(planner)).pop();
      await settleWithIo(tester);

      await tapAndSettle(tester, _nav('История'));
      final reopened = _history(tester);
      expect(reopened.filter.isDefault, isTrue);
      await tapAndSettle(tester, _key('history-kind-corrections'));
      expect(reopened.entries.length, 4);
      final original = reopened.entries.singleWhere(
        (e) => e.transaction.id == transactionId,
      );
      final correction = reopened.entries.singleWhere(
        (e) => e.transaction.reversedTransactionId == transactionId,
      );
      expect(original.reversedById, correction.transaction.id);
      expect(correction.transaction.amountMinor, 120177);
      expect(
        correction.transaction.rateDisplay,
        original.transaction.rateDisplay,
      );
      expect(reopened.summary.single.count, 4);
      expect(reopened.summary.single.netMinor.toInt(), 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search, filter and database failures have distinct recovery UI',
    (tester) async {
      final fixture = await setUpFixture(
        tester,
        const Size(390, 844),
        tab: 2,
        seed: seedLedger,
      );
      await _search(tester, 'no matching note');
      expect(find.text('Поиск ничего не нашёл'), findsOneWidget);
      await tapAndSettle(tester, find.byTooltip('Очистить поиск'));
      await tapAndSettle(tester, _key('history-kind-withdrawals'));
      await tapAndSettle(tester, _key('history-goal'));
      await tapAndSettle(tester, find.text('Ноутбук для учёбы').last);
      expect(find.text('Нет операций по этим фильтрам'), findsOneWidget);
      await tapAndSettle(tester, find.text('Сбросить фильтры'));
      expect(_history(tester).entries.length, 8);

      await tester.runAsync(fixture.db.close);
      await tapAndSettle(tester, _key('history-kind-deposits'));
      expect(find.text('Не удалось загрузить историю'), findsOneWidget);
      expect(find.text('Повторить'), findsOneWidget);
      expect(find.text('Операций пока нет'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
