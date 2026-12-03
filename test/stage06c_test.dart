import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/history/presentation/history_screen.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/planner/presentation/savings_planner_screen.dart';
import 'package:nexus_pig/features/settings/data/data_export_service.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import 'support/history_app_fixture.dart';
import 'support/stage06c_fixture.dart';
import 'support/theme_app_fixture.dart';

const _letter = 'От первого взноса до самого конца. Запомни это чувство.';
const _goal = 'Компьютер для учёбы';

void main() {
  setUpAll(initializeHistoryRust);

  testWidgets(
    'create, restart, reach exactly 100%, read and reopen without replay',
    (tester) async {
      final fixture = await setUpFixture(tester, const Size(390, 844));
      final semantics = tester.ensureSemantics();
      await openGoalStudio(tester, _goal, '100');
      await tapAndSettle(tester, stageKey('goal-future-me'));
      await tester.enterText(stageKey('future-me-text'), _letter);
      await tapAndSettle(tester, stageKey('future-me-editor-save'));
      expect(find.text(_letter), findsNothing);
      await tapAndSettle(tester, find.text('Создать цель'));

      Future<void> restart() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await fixture.close();
          fixture.now = fixture.now.add(const Duration(days: 1));
          await fixture.open();
        });
        await fixture.mount(tester);
      }

      await restart();
      expect(fixture.goals.featuredGoal!.futureMe, isNotNull);
      expect(fixture.goals.featuredGoal!.canOpenFutureMe, isFalse);
      expect(find.text(_letter), findsNothing);
      expect(stageKey('home-future-me'), findsNothing);
      await prepareDeposit(tester, '99');
      await settleWithIo(tester);
      expect(fixture.goals.featuredGoal!.savedMinor, 99);
      expect(celebration, findsNothing);

      await prepareDeposit(tester, '1');
      await waitForCelebrationStart(tester);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Цель достигнута!'), findsOneWidget);
      expect(find.text(_letter, findRichText: true), findsNothing);
      expect(fixture.goals.featuredGoal!.savedMinor, 100);
      await tester.pump(const Duration(seconds: 3));
      expect(celebration, findsOneWidget);
      await tapAndSettle(tester, stageKey('celebration-reveal'));
      expect(stageKey('future-me-revealed'), findsOneWidget);
      expect(find.text(_letter, findRichText: true), findsOneWidget);
      final firstReveal = fixture.goals.featuredGoal!.futureMe!.revealedAt;
      expect(firstReveal, fixture.now.toUtc());

      final completedGoalId = fixture.goals.featuredGoal!.id;
      await tapAndSettle(tester, stageKey('celebration-close'));
      expect(celebration, findsNothing);
      expect(stageKey('home-all-completed-state'), findsOneWidget);
      await tapAndSettle(tester, stageKey('home-open-completed-goals'));
      await tapAndSettle(tester, stageKey('goal-open-letter-$completedGoalId'));
      expect(find.text(_letter, findRichText: true), findsOneWidget);
      await restart();
      expect(celebration, findsNothing);
      expect(find.text(_letter, findRichText: true), findsNothing);
      expect(
        fixture.goals.completedGoals.single.futureMe!.revealedAt,
        firstReveal,
      );

      await tapAndSettle(tester, stageNav('История'));
      expect(find.byType(HistoryScreen), findsOneWidget);
      expect(find.text(_letter, findRichText: true), findsNothing);
      await tapAndSettle(tester, stageNav('Главная'));
      await tapAndSettle(tester, stageKey('home-open-completed-goals'));
      await tapAndSettle(
        tester,
        stageKey('goal-open-planner-$completedGoalId'),
      );
      expect(find.byType(SavingsPlannerScreen), findsOneWidget);
      expect(find.text(_letter, findRichText: true), findsNothing);
      final export = await tester.runAsync(
        () => _export(fixture).buildDocument(),
      );
      expect(export!['schema_version'], 2);
      final letters = export['future_me_letters'] as List;
      expect((letters.single as Map)['body'], _letter);
      expect(export['transactions'], hasLength(2));
      semantics.dispose();
    },
  );

  for (final currency in [CurrencyDto.rub, CurrencyDto.byn]) {
    testWidgets('celebrates and reveals a hidden ${currency.name} goal', (
      tester,
    ) async {
      final app = await mountThemeApp(
        tester,
        size: const Size(360, 800),
        systemReducedMotion: true,
        textScale: 1.5,
        seed: false,
      );
      final fixture = app.ledger;
      await tester.runAsync(() async {
        await app.settings.setCurrencyVisible(currency, false);
        await fixture.goals.createGoal(
          rawName: _goal,
          rawTargetAmount: '1.01',
          currency: currency,
          futureMe: const FutureMeEdit(_letter),
        );
        await fixture.goals.load();
      });
      await tester.pumpAndSettle();
      await prepareDeposit(tester, '1.01');
      await waitForCelebrationStart(tester);
      expect(fixture.goals.featuredGoal!.savedMinor, 101);
      expect(fixture.goals.featuredGoal!.currency, currency);
      expect(find.text(_letter, findRichText: true), findsNothing);
      await tapAndSettle(tester, stageKey('celebration-reveal'));
      expect(find.text(_letter, findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'cross-currency completion without a letter renders instantly with reduced motion',
    (tester) async {
      final fixture = await setUpFixture(
        tester,
        const Size(360, 800),
        reducedMotion: true,
        textScale: 1.5,
        seed: (fixture) async {
          await fixture.goals.createGoal(
            rawName: _goal,
            rawTargetAmount: '12017',
            currency: CurrencyDto.uzs,
          );
        },
      );
      await prepareDeposit(tester, '1.00', usd: true);
      await waitForCelebrationStart(tester);
      expect(stageKey('celebration-title'), findsOneWidget);
      expect(find.textContaining('Сверх цели'), findsOneWidget);
      expect(stageKey('celebration-reveal'), findsNothing);
      expect(fixture.goals.featuredGoal!.savedMinor, 12018);
      await tapAndSettle(tester, stageKey('celebration-done'));
      expect(celebration, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cancel and clear the editor, reject a deposit and edit a target without celebrating',
    (tester) async {
      final f = await setUpFixture(
        tester,
        const Size(390, 844),
        seed: (f) async {
          final goal = await f.goals.createGoal(
            rawName: _goal,
            rawTargetAmount: '1000000',
            currency: CurrencyDto.uzs,
            futureMe: const FutureMeEdit(_letter),
          );
          await f.record(goal.id, TransactionKindDto.deposit, '990000', f.now);
        },
      );
      await prepareDeposit(tester, '0');
      await settleWithIo(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(f.goals.featuredGoal!.savedMinor, 990000);
      expect(celebration, findsNothing);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await settleWithIo(tester);
      await tapAndSettle(tester, stageNav('Цели'));
      await tapAndSettle(tester, find.text('Изменить'));
      await tapAndSettle(tester, stageKey('goal-future-me'));
      expect(
        tester.widget<TextField>(stageKey('future-me-text')).controller!.text,
        _letter,
      );
      await tester.enterText(stageKey('future-me-text'), 'Отменённый черновик');
      await tapAndSettle(tester, find.byTooltip('Отмена'));
      await tapAndSettle(tester, stageKey('goal-future-me'));
      expect(
        tester.widget<TextField>(stageKey('future-me-text')).controller!.text,
        _letter,
      );
      await tapAndSettle(tester, find.text('Очистить'));
      await tapAndSettle(tester, stageKey('future-me-editor-save'));
      expect(find.text('Письмо будет удалено при сохранении'), findsOneWidget);
      final fields = find.descendant(
        of: find.byType(GoalStudioScreen),
        matching: find.byType(TextFormField),
      );
      await tester.enterText(fields.at(1), '990000');
      await tester.pumpAndSettle();
      await tapAndSettle(tester, find.text('Сохранить изменения'));
      expect(celebration, findsNothing);
      final goal = f.goals.completedGoals.single;
      expect(goal.futureMe, isNull);
      expect(goal.savedMinor, 990000);
      expect(goal.targetMinor, 990000);
    },
  );

  for (final reduceMotion in [true, false]) {
    final preference = reduceMotion
        ? 'reduced motion'
        : 'decorative animations off';
    testWidgets(
      'celebration is immediately actionable with app preference: $preference',
      (tester) async {
        final app = await mountThemeApp(
          tester,
          seed: false,
          reducedMotion: reduceMotion,
        );
        await tester.runAsync(() async {
          if (!reduceMotion) await app.settings.setDecorativeAnimations(false);
          await app.ledger.goals.createGoal(
            rawName: _goal,
            rawTargetAmount: '100',
            currency: CurrencyDto.uzs,
          );
        });
        await settleWithIo(tester);
        await prepareDeposit(tester, '100');
        await waitForCelebrationStart(tester);
        expect(stageKey('celebration-done').hitTestable(), findsOneWidget);
        expect(stageKey('celebration-close').hitTestable(), findsOneWidget);
        await tapAndSettle(tester, stageKey('celebration-done'));
        expect(celebration, findsNothing);
      },
    );
  }

  test('commit receipts handle concurrent deposits, duplicates, reversals and new crossings', () async {
    final f = await _newFixture();
    final goal = await f.goals.createGoal(
      rawName: _goal,
      rawTargetAmount: '100',
      currency: CurrencyDto.uzs,
    );
    final id = goal.id;
    await expectLater(
      f.goals.recordDeposit(goalId: id, rawAmount: '0'),
      throwsA(isA<Exception>()),
    );
    expect(f.goals.featuredGoal!.savedMinor, 0);
    expect(
      (await f.goals.recordDeposit(goalId: id, rawAmount: '99')).reachedGoal,
      isFalse,
    );
    final receipts = await Future.wait([
      f.goals.recordDeposit(goalId: id, rawAmount: '1', idempotencyKey: 'one'),
      f.goals.recordDeposit(goalId: id, rawAmount: '1', idempotencyKey: 'two'),
    ]);
    final first = receipts.singleWhere((receipt) => receipt.reachedGoal);
    expect(first.progress.savedMinor, 100);
    final retry = await f.goals.recordDeposit(
      goalId: id,
      rawAmount: '1',
      idempotencyKey: first.transaction.idempotencyKey,
    );
    expect(retry.wasDuplicate, isTrue);
    expect(retry.reachedGoal, isFalse);
    expect(retry.transaction.id, first.transaction.id);
    final withdrawal = await f.goals.recordWithdrawal(
      goalId: id,
      rawAmount: '10',
    );
    expect(withdrawal.reachedGoal, isFalse);
    expect(withdrawal.progress.savedMinor, 91);
    final undo = await f.goals.reverseTransaction(
      goalId: id,
      targetTransactionId: withdrawal.transaction.id,
    );
    expect(undo.progress.savedMinor, 101);
    expect(undo.reachedGoal, isFalse);
    await f.goals.recordWithdrawal(goalId: id, rawAmount: '10');
    final second = await f.goals.recordDeposit(goalId: id, rawAmount: '12');
    expect(second.reachedGoal, isTrue);
    expect(second.progress.savedMinor, 103);
    expect(second.transaction.id, isNot(first.transaction.id));
    await f.goals.recordWithdrawal(goalId: id, rawAmount: '10');
    await f.goals.updateGoal(
      existing: f.goals.featuredGoal!,
      rawName: _goal,
      rawTargetAmount: '93',
      currency: CurrencyDto.uzs,
    );
    expect(
      (await f.goals.recordDeposit(goalId: id, rawAmount: '1')).reachedGoal,
      isFalse,
    );
  });

  test('letter edits, explicit reveal, withdrawals and goal deletion preserve the intended privacy', () async {
    final f = await _newFixture();
    final goal = await f.goals.createGoal(
      rawName: _goal,
      rawTargetAmount: '100',
      currency: CurrencyDto.uzs,
      futureMe: const FutureMeEdit('Черновик'),
    );
    final createdAt = goal.futureMe!.createdAt;
    Future<void> change(String? body) async {
      await f.goals.updateGoal(
        existing: f.goals.featuredGoal!,
        rawName: _goal,
        rawTargetAmount: '100',
        currency: CurrencyDto.uzs,
        futureMe: FutureMeEdit(body),
      );
    }

    expect(await f.goals.revealFutureMe(goal.id), isNull);
    f.now = f.now.add(const Duration(days: 1));
    await change(_letter);
    final edited = (await f.goals.readFutureMeForEditing(goal.id))!;
    expect(edited.body, _letter);
    expect(edited.createdAt, createdAt);
    expect(edited.updatedAt, f.now.toUtc());
    await change('  ');
    expect(await f.goals.readFutureMeForEditing(goal.id), isNull);
    await change(_letter);
    await f.goals.recordDeposit(goalId: goal.id, rawAmount: '100');
    expect(await f.goals.readFutureMeForEditing(goal.id), isNull);
    await f.goals.recordWithdrawal(goalId: goal.id, rawAmount: '1');
    expect(await f.goals.revealFutureMe(goal.id), isNull);
    await f.goals.recordDeposit(goalId: goal.id, rawAmount: '1');
    final first = (await f.goals.revealFutureMe(goal.id))!;
    f.now = f.now.add(const Duration(days: 1));
    await f.goals.recordWithdrawal(goalId: goal.id, rawAmount: '1');
    expect(f.goals.featuredGoal!.canOpenFutureMe, isTrue);
    final reopened = (await f.goals.revealFutureMe(goal.id))!;
    expect(reopened.revealedAt, first.revealedAt);
    await f.goals.deleteGoal(goal.id);
    expect((await _export(f).buildDocument())['future_me_letters'], isEmpty);
    final complete = await f.goals.createGoal(
      rawName: 'Уже достигнутая цель',
      rawTargetAmount: '50',
      currency: CurrencyDto.uzs,
    );
    await f.goals.recordDeposit(goalId: complete.id, rawAmount: '50');
    f.now = f.now.add(const Duration(days: 12));
    final withLateLetter = await f.goals.updateGoal(
      existing: f.goals.completedGoals.single,
      rawName: complete.name,
      rawTargetAmount: '50',
      currency: CurrencyDto.uzs,
      futureMe: const FutureMeEdit(_letter),
    );
    expect(withLateLetter.canOpenFutureMe, isTrue);
    final lateLetter = await f.goals.revealFutureMe(complete.id);
    expect(lateLetter!.createdAt, f.now.toUtc());
    expect(lateLetter.createdAt.isAfter(complete.createdAt), isTrue);
  });

  test('v6 migration preserves the complete existing export and accepts new letters', () async {
    final f = await _newFixture();
    await seedLedger(f);
    await f.db.rawDatabase.insert('app_settings', {
      'key': 'color_theme',
      'value': 'ocean',
      'updated_at_ms': f.now.millisecondsSinceEpoch,
    }, conflictAlgorithm: null);
    await f.goals.load();
    final plans = SqliteSavingsPlanRepository(f.db);
    final expected = await plans.load(f.goals.featuredGoal!.id);
    final deadline = DateTime(2027, 8, 20);
    final recommendation = calculateSavingsPlanApi(
      input: PlannerInputDto(
        currency: expected.currency,
        targetMinor: expected.targetMinor,
        savedMinor: expected.savedMinor,
        today: plannerDateCode(f.now),
        startDate: plannerDateCode(f.now),
        deadline: plannerDateCode(deadline),
        frequency: PlannerFrequencyDto.monthly,
      ),
    );
    await plans.save(
      expected: expected,
      now: f.now,
      startDate: f.now,
      deadline: deadline,
      frequency: PlannerFrequencyDto.monthly,
      originalRegularMinor: recommendation.regularMinor,
      updateGoalDeadline: false,
    );
    final before = await _export(f).buildDocument();
    expect(before['savings_plans'], hasLength(1));
    await f.db.rawDatabase.execute('DROP TABLE future_me_letters');
    await f.db.rawDatabase.execute('PRAGMA user_version = 6');
    await f.close();
    await f.open();
    expect(
      (await f.db.rawDatabase.rawQuery('PRAGMA user_version'))
          .single['user_version'],
      GoalsDatabase.schemaVersion,
    );
    final after = await _export(f).buildDocument();
    for (final section in [
      'goals',
      'transactions',
      'preferences',
      'savings_plans',
    ]) {
      expect(after[section], before[section], reason: section);
    }
    expect(after['future_me_letters'], isEmpty);
    final oldGoal = f.goals.featuredGoal!;
    final edited = await f.goals.updateGoal(
      existing: oldGoal,
      rawName: oldGoal.name,
      rawTargetAmount: '6000000',
      currency: oldGoal.currency,
      futureMe: const FutureMeEdit(_letter),
    );
    expect(edited.savedMinor, oldGoal.savedMinor);
    expect(edited.futureMe, isNotNull);
  });
}

DataExportService _export(Fixture fixture) => DataExportService(
  fixture.db,
  appInfo: const AppInfo(
    version: '0.0.0',
    buildNumber: '1',
    rustCoreVersion: 'test',
  ),
  clock: () => fixture.now,
);

Future<Fixture> _newFixture() async {
  final dir = await Directory.systemTemp.createTemp('nexus_stage06c_');
  final fixture = Fixture(dir);
  await fixture.open();
  addTearDown(() async {
    await fixture.close();
    await dir.delete(recursive: true);
  });
  return fixture;
}
