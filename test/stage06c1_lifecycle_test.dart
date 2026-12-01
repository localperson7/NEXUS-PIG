import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_lifecycle.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/presentation/goals_screen.dart';
import 'package:nexus_pig/features/history/presentation/history_screen.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/widgets/featured_goal_card.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/planner/presentation/savings_planner_screen.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import 'support/history_app_fixture.dart';
import 'support/stage06c_fixture.dart';
import 'support/theme_app_fixture.dart';

SavingsGoal _makeGoal({
  required String id,
  required String name,
  required int targetMinor,
  required int savedMinor,
  CurrencyDto currency = CurrencyDto.uzs,
  DateTime? deadline,
  bool isFeatured = false,
  DateTime? createdAt,
  DateTime? updatedAt,
}) {
  final base = createdAt ?? DateTime.utc(2026, 6, 1, 10, 0);
  return SavingsGoal(
    id: id,
    name: name,
    targetMinor: targetMinor,
    savedMinor: savedMinor,
    currency: currency,
    deadline: deadline,
    isFeatured: isFeatured,
    createdAt: base,
    updatedAt: updatedAt ?? base,
  );
}

Future<Fixture> _openUnitFixture() async {
  final dir = await Directory.systemTemp.createTemp('nexus_06c1_unit_');
  final f = Fixture(dir);
  await f.open();
  addTearDown(() async {
    await f.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  });
  return f;
}

void main() {
  setUpAll(initializeHistoryRust);

  group('Stage 06C.1 — GoalLifecycle exact integer rules & ranking', () {
    final today = DateTime.utc(2026, 6, 15);

    test('exact 100% and overfunded >100% are completed; 99.99% stays active', () {
      final exact = _makeGoal(
        id: 'exact',
        name: 'Exact',
        targetMinor: 10000,
        savedMinor: 10000,
      );
      final overfunded = _makeGoal(
        id: 'over',
        name: 'Over',
        targetMinor: 10000,
        savedMinor: 11500,
      );
      final almost = _makeGoal(
        id: 'almost',
        name: 'Almost',
        targetMinor: 10000,
        savedMinor: 9999,
      );

      expect(GoalLifecycle.isCompleted(exact), isTrue);
      expect(GoalLifecycle.isActive(exact), isFalse);
      expect(exact.isCompleted, isTrue);

      expect(GoalLifecycle.isCompleted(overfunded), isTrue);
      expect(GoalLifecycle.isActive(overfunded), isFalse);

      expect(GoalLifecycle.isCompleted(almost), isFalse);
      expect(GoalLifecycle.isActive(almost), isTrue);
      expect(almost.isActive, isTrue);

      final all = [exact, overfunded, almost];
      expect(GoalLifecycle.activeGoals(all).map((g) => g.id), ['almost']);
      expect(GoalLifecycle.completedGoals(all).map((g) => g.id), [
        'exact',
        'over',
      ]);
    });

    test('BigInt cross-multiplication ranks exact progress ratios without overflow or float error', () {
      // Values large enough that 64-bit integer multiplication would overflow,
      // and ratios close enough to test exact rational comparison.
      const largeTargetA = 1000000000000; // 10^12
      const largeSavedA = 999999999998; // 1 - 2e-12
      const largeTargetB = 1000000000000;
      const largeSavedB = 999999999999; // 1 - 1e-12 (strictly closer!)

      final a = _makeGoal(
        id: 'a',
        name: 'A',
        targetMinor: largeTargetA,
        savedMinor: largeSavedA,
        currency: CurrencyDto.uzs,
      );
      final b = _makeGoal(
        id: 'b',
        name: 'B',
        targetMinor: largeTargetB,
        savedMinor: largeSavedB,
        currency: CurrencyDto.usd,
      );
      final c = _makeGoal(
        id: 'c',
        name: 'C',
        targetMinor: 1000,
        savedMinor: 1000, // completed -> ineligible
      );

      final best = GoalLifecycle.selectBestActiveGoal([a, b, c], today: today);
      expect(best?.id, 'b');
    });

    test('deterministic tie-breaking: earliest upcoming deadline > no/past deadline > createdAt > id', () {
      final pastDeadline = _makeGoal(
        id: 'g-past',
        name: 'Past',
        targetMinor: 1000,
        savedMinor: 500,
        deadline: DateTime.utc(2026, 6, 1), // before today -> not upcoming
        createdAt: DateTime.utc(2026, 1, 1),
      );
      final noDeadline = _makeGoal(
        id: 'g-none',
        name: 'No deadline',
        targetMinor: 1000,
        savedMinor: 500,
        createdAt: DateTime.utc(2026, 1, 2),
      );
      final laterDeadline = _makeGoal(
        id: 'g-later',
        name: 'Later deadline',
        targetMinor: 1000,
        savedMinor: 500,
        deadline: DateTime.utc(2026, 9, 1),
        createdAt: DateTime.utc(2026, 1, 3),
      );
      final earlierDeadline = _makeGoal(
        id: 'g-earlier',
        name: 'Earlier deadline',
        targetMinor: 1000,
        savedMinor: 500,
        deadline: DateTime.utc(2026, 7, 1),
        createdAt: DateTime.utc(2026, 5, 1),
      );

      // Earliest upcoming deadline wins among equal 50% goals.
      expect(
        GoalLifecycle.selectBestActiveGoal([
          pastDeadline,
          noDeadline,
          laterDeadline,
          earlierDeadline,
        ], today: today)?.id,
        'g-earlier',
      );

      // Without upcoming deadlines, earlier createdAt wins (goals without
      // deadlines remain fully eligible).
      expect(
        GoalLifecycle.selectBestActiveGoal([
          noDeadline,
          pastDeadline,
        ], today: today)?.id,
        'g-past',
      );

      // Identical progress, identical deadline, identical createdAt -> id.
      final sameTimeB = _makeGoal(
        id: 'id-b',
        name: 'B',
        targetMinor: 1000,
        savedMinor: 500,
        deadline: DateTime.utc(2026, 8, 1),
        createdAt: DateTime.utc(2026, 3, 1),
      );
      final sameTimeA = _makeGoal(
        id: 'id-a',
        name: 'A',
        targetMinor: 1000,
        savedMinor: 500,
        deadline: DateTime.utc(2026, 8, 1),
        createdAt: DateTime.utc(2026, 3, 1),
      );
      expect(
        GoalLifecycle.selectBestActiveGoal([
          sameTimeB,
          sameTimeA,
        ], today: today)?.id,
        'id-a',
      );
    });

    test('resolveFeaturedGoalId preserves manual active selection & honors holdFeaturedGoalId', () {
      final manualActive = _makeGoal(
        id: 'manual',
        name: 'Manual',
        targetMinor: 1000,
        savedMinor: 200, // 20%
        isFeatured: true,
      );
      final higherActive = _makeGoal(
        id: 'higher',
        name: 'Higher',
        targetMinor: 1000,
        savedMinor: 850, // 85%
        isFeatured: false,
      );

      // Manual active featured goal is preserved even when higherActive is 85%.
      expect(
        GoalLifecycle.resolveFeaturedGoalId([
          manualActive,
          higherActive,
        ], today: today),
        'manual',
      );

      // Completed featured goal held during celebration stays until released.
      final justCompleted = manualActive.copyWith(savedMinor: 1000);
      expect(
        GoalLifecycle.resolveFeaturedGoalId(
          [justCompleted, higherActive],
          today: today,
          holdFeaturedGoalId: justCompleted.id,
        ),
        justCompleted.id,
      );

      // Once hold is released, higherActive is selected automatically.
      expect(
        GoalLifecycle.resolveFeaturedGoalId([
          justCompleted,
          higherActive,
        ], today: today),
        higherActive.id,
      );

      // When all goals are completed and no hold is active, returns null.
      final allDone = [
        justCompleted,
        higherActive.copyWith(savedMinor: 1000),
      ];
      expect(
        GoalLifecycle.resolveFeaturedGoalId(allDone, today: today),
        isNull,
      );
    });
  });

  group('Stage 06C.1 — Persistence, Controller & Lifecycle Edge Cases', () {
    test(
      'auto-rotation, non-featured completion, target edit, cross-currency, reactivation, deletion & startup recovery',
      () async {
        final f = await _openUnitFixture();

        final computer = await f.goals.createGoal(
          rawName: 'Компьютер',
          rawTargetAmount: '10 000 000',
          currency: CurrencyDto.uzs,
          futureMe: const FutureMeEdit('Ты справился!'),
        );
        final iphone = await f.goals.createGoal(
          rawName: 'iPhone',
          rawTargetAmount: '10 000 000',
          currency: CurrencyDto.uzs,
        );
        final vacation = await f.goals.createGoal(
          rawName: 'Отпуск',
          rawTargetAmount: '10 000 000',
          currency: CurrencyDto.uzs,
        );

        await f.goals.recordDeposit(goalId: iphone.id, rawAmount: '7 800 000');
        await f.goals.recordDeposit(
          goalId: vacation.id,
          rawAmount: '4 200 000',
        );
        await f.goals.recordDeposit(
          goalId: computer.id,
          rawAmount: '9 900 000',
        );

        // Manual featured goal (Computer) stays featured even when below 100%.
        expect(f.goals.featuredGoal?.id, computer.id);
        expect(f.goals.activeGoals.length, 3);
        expect(f.goals.completedGoals, isEmpty);

        // Non-featured goal completing does NOT disturb active featured goal.
        await f.goals.recordDeposit(
          goalId: vacation.id,
          rawAmount: '5 800 000',
        );
        expect(f.goals.featuredGoal?.id, computer.id);
        expect(f.goals.completedGoals.map((g) => g.id), [vacation.id]);

        // Completed goal cannot be manually pinned as featured.
        await expectLater(
          f.goals.setFeaturedGoal(vacation.id),
          throwsA(isA<GoalValidationException>()),
        );

        // Featured goal completion with deferFeaturedRotation=true holds focus
        // until completeCelebrationRotation() is called.
        final completing = await f.goals.recordDeposit(
          goalId: computer.id,
          rawAmount: '100 000',
          idempotencyKey: 'complete-computer',
          deferFeaturedRotation: true,
        );
        expect(completing.reachedGoal, isTrue);
        expect(f.goals.featuredGoal?.id, computer.id);
        expect(f.goals.celebrationHeldGoalId, computer.id);

        // Duplicate idempotent retry does NOT trigger duplicate celebration or switch.
        final dup = await f.goals.recordDeposit(
          goalId: computer.id,
          rawAmount: '100 000',
          idempotencyKey: 'complete-computer',
          deferFeaturedRotation: true,
        );
        expect(dup.wasDuplicate, isTrue);
        expect(dup.reachedGoal, isFalse);
        expect(f.goals.featuredGoal?.id, computer.id);

        // Release celebration hold -> Home rotates automatically to iPhone (78%).
        await f.goals.completeCelebrationRotation(completedGoalId: computer.id);
        expect(f.goals.featuredGoal?.id, iphone.id);
        expect(f.goals.activeGoals.map((g) => g.id), [iphone.id]);
        expect(
          f.goals.completedGoals.map((g) => g.id).toSet(),
          {computer.id, vacation.id},
        );

        // Balances are never altered by featured-goal selection/rotation.
        final beforePinSaved = {
          for (final g in f.goals.goals) g.id: g.savedMinor,
        };

        // Reveal Computer's Future Me letter, then withdraw to drop below 100%.
        final revealed = await f.goals.revealFutureMe(computer.id);
        expect(revealed?.body, 'Ты справился!');
        await f.goals.recordWithdrawal(
          goalId: computer.id,
          rawAmount: '1 000 000',
        );

        // Computer returns to Active (90%), keeps revealed letter & history,
        // and does NOT steal Home focus from active featured iPhone (78%)!
        expect(f.goals.featuredGoal?.id, iphone.id);
        expect(
          f.goals.activeGoals.map((g) => g.id).toSet(),
          {iphone.id, computer.id},
        );
        final reactivated = f.goals.goals.firstWhere(
          (g) => g.id == computer.id,
        );
        expect(reactivated.savedMinor, 9000000);
        expect(reactivated.canOpenFutureMe, isTrue);
        expect(f.goals.recentTransactionsForGoal(computer.id).length, 3);

        // User can still manually select reactivated Computer -> balances untouched.
        await f.goals.setFeaturedGoal(computer.id);
        expect(f.goals.featuredGoal?.id, computer.id);
        expect(
          f.goals.goals.firstWhere((g) => g.id == iphone.id).savedMinor,
          beforePinSaved[iphone.id],
        );

        // Lowering target on Computer via updateGoal completes it & rotates
        // Home to iPhone without triggering celebration.
        await f.goals.updateGoal(
          existing: f.goals.goals.firstWhere((g) => g.id == computer.id),
          rawName: 'Компьютер',
          rawTargetAmount: '9 000 000',
          currency: CurrencyDto.uzs,
        );
        expect(f.goals.featuredGoal?.id, iphone.id);
        expect(
          f.goals.completedGoals.any((g) => g.id == computer.id),
          isTrue,
        );

        // Cross-currency deposit completing iPhone rotates to all-completed state.
        final usdToUzs = f.rates.rateFor(CurrencyDto.usd, CurrencyDto.uzs)!;
        final cross = await f.goals.recordCrossCurrencyDeposit(
          goalId: iphone.id,
          rawAmount: '200.00',
          originalCurrency: CurrencyDto.usd,
          rateSnapshot: usdToUzs,
        );
        expect(cross.reachedGoal, isTrue);
        expect(f.goals.featuredGoal, isNull);
        expect(f.goals.allGoalsCompleted, isTrue);

        // Reversal on a completed goal when Home has NO active featured goal
        // reactivates it and automatically promotes it onto Home!
        await f.goals.reverseTransaction(
          goalId: iphone.id,
          targetTransactionId: cross.transaction.id,
        );
        expect(f.goals.featuredGoal?.id, iphone.id);
        expect(f.goals.allGoalsCompleted, isFalse);

        // Deleting the featured active goal when only completed goals remain
        // cleanly yields all-completed state (featuredGoal == null).
        await f.goals.deleteGoal(iphone.id);
        expect(f.goals.featuredGoal, isNull);
        expect(f.goals.allGoalsCompleted, isTrue);

        // Simulate stale persisted is_featured=1 on a completed goal in SQLite
        // (e.g. crash during celebration) + a newly created active goal ->
        // startup load() resolves it cleanly.
        await f.db.rawDatabase.update(
          'goals',
          {'is_featured': 1},
          where: 'id = ?',
          whereArgs: [computer.id],
        );
        await f.close();
        await f.open();
        expect(f.goals.featuredGoal, isNull);
        expect(f.goals.allGoalsCompleted, isTrue);
        expect(f.goals.goals.every((g) => !g.isFeatured), isTrue);
      },
    );
  });

  group('Stage 06C.1 — Full 20-Step End-to-End Lifecycle & All-Completed Flow', () {
    testWidgets(
      '20-step E2E: completion -> celebration hold -> Future Me reveal -> auto-rotation -> Completed tab -> restart -> withdrawal reactivation -> manual pin -> re-completion',
      (tester) async {
        final fixture = await setUpFixture(tester, const Size(390, 844));
        final plansRepo = SqliteSavingsPlanRepository(fixture.db);
        const letterBody = 'Я сделал это ради нового рабочего пространства!';

        late SavingsGoal computer;
        late SavingsGoal iphone;
        late SavingsGoal vacation;

        // Steps 1–5: Seed 3 goals: Computer (featured, 99%, with Future Me +
        // savings plan), iPhone (78%), Vacation (42%).
        await tester.runAsync(() async {
          computer = await fixture.goals.createGoal(
            rawName: 'Компьютер',
            rawTargetAmount: '10 000 000',
            currency: CurrencyDto.uzs,
            deadline: DateTime.utc(2027, 12, 31),
            futureMe: const FutureMeEdit(letterBody),
          );
          iphone = await fixture.goals.createGoal(
            rawName: 'iPhone',
            rawTargetAmount: '10 000 000',
            currency: CurrencyDto.uzs,
          );
          vacation = await fixture.goals.createGoal(
            rawName: 'Отпуск',
            rawTargetAmount: '10 000 000',
            currency: CurrencyDto.uzs,
          );
          await fixture.goals.recordDeposit(
            goalId: iphone.id,
            rawAmount: '7 800 000',
          );
          await fixture.goals.recordDeposit(
            goalId: vacation.id,
            rawAmount: '4 200 000',
          );
          await fixture.goals.recordDeposit(
            goalId: computer.id,
            rawAmount: '9 900 000',
          );
          final planCtx = await plansRepo.load(computer.id);
          final planRec = calculateSavingsPlanApi(
            input: PlannerInputDto(
              currency: CurrencyDto.uzs,
              targetMinor: planCtx.targetMinor,
              savedMinor: planCtx.savedMinor,
              today: plannerDateCode(fixture.now),
              startDate: plannerDateCode(fixture.now),
              deadline: plannerDateCode(DateTime.utc(2027, 12, 31)),
              frequency: PlannerFrequencyDto.weekly,
            ),
          );
          await plansRepo.save(
            expected: planCtx,
            now: fixture.now,
            startDate: fixture.now,
            deadline: DateTime.utc(2027, 12, 31),
            frequency: PlannerFrequencyDto.weekly,
            originalRegularMinor: planRec.regularMinor,
            updateGoalDeadline: false,
          );
        });
        await settleWithIo(tester);

        // Verify Step 5: Computer is featured at 99%, no celebration yet.
        expect(fixture.goals.featuredGoal?.id, computer.id);
        expect(
          find.descendant(
            of: find.byType(FeaturedGoalCard),
            matching: find.text('Компьютер'),
          ),
          findsOneWidget,
        );
        expect(celebration, findsNothing);

        // Step 6–7: Deposit final 100 000 UZS -> Goal Celebration plays AND
        // Home has NOT rotated behind it while celebration is active.
        await prepareDeposit(tester, '100 000');
        await waitForCelebrationStart(tester);
        await tester.pumpAndSettle();
        expect(fixture.goals.featuredGoal?.id, computer.id);
        expect(fixture.goals.celebrationHeldGoalId, computer.id);

        // Step 8: Reveal Future Me letter inside celebration.
        await tapAndSettle(tester, stageKey('celebration-reveal'));
        expect(stageKey('future-me-revealed'), findsOneWidget);
        expect(find.text(letterBody, findRichText: true), findsOneWidget);

        // Step 9–10: Dismiss celebration -> Home automatically rotates to iPhone (78%)!
        await tapAndSettle(tester, stageKey('celebration-close'));
        await settleWithIo(tester);
        expect(celebration, findsNothing);
        expect(fixture.goals.featuredGoal?.id, iphone.id);
        expect(
          find.descendant(
            of: find.byType(FeaturedGoalCard),
            matching: find.text('iPhone'),
          ),
          findsOneWidget,
        );

        // Step 11: Open Goals -> Active: iPhone & Vacation appear; Computer does NOT.
        await tapAndSettle(tester, stageNav('Цели'));
        expect(find.byType(GoalsScreen), findsOneWidget);
        expect(find.text('iPhone'), findsWidgets);
        expect(find.text('Отпуск'), findsOneWidget);
        expect(find.byKey(ValueKey('goal-card-${computer.id}')), findsNothing);

        // Step 12: Open Goals -> Completed: Computer appears, no "На главную".
        await tapAndSettle(tester, stageKey('goals-segment-completed'));
        expect(
          find.byKey(ValueKey('goal-card-${computer.id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('goal-set-featured-${computer.id}')),
          findsNothing,
        );

        // Step 13: Open Future Me letter from Completed -> NO celebration replay!
        await tapAndSettle(tester, stageKey('goal-open-letter-${computer.id}'));
        expect(find.text(letterBody, findRichText: true), findsOneWidget);
        expect(celebration, findsNothing);
        await tapAndSettle(tester, find.byTooltip('Закрыть письмо'));
        expect(celebration, findsNothing);

        // Step 14a: Open History filtered to Computer -> transactions intact.
        await tapAndSettle(
          tester,
          stageKey('goal-open-history-${computer.id}'),
        );
        expect(find.byType(HistoryScreen), findsOneWidget);

        // Step 14b: Return to Goals -> Completed -> open Savings Planner -> intact.
        await tapAndSettle(tester, stageNav('Цели'));
        await tapAndSettle(tester, stageKey('goals-segment-completed'));
        await tapAndSettle(
          tester,
          stageKey('goal-open-planner-${computer.id}'),
        );
        expect(find.byType(SavingsPlannerScreen), findsOneWidget);
        await tester.pageBack();
        await settleWithIo(tester);

        // Step 15: Restart app cleanly -> Home still features iPhone (78%),
        // Computer stays in Completed.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await fixture.close();
          await fixture.open();
        });
        await fixture.mount(tester);
        expect(fixture.goals.featuredGoal?.id, iphone.id);
        expect(
          fixture.goals.completedGoals.map((g) => g.id),
          [computer.id],
        );
        expect(
          find.descendant(
            of: find.byType(FeaturedGoalCard),
            matching: find.text('iPhone'),
          ),
          findsOneWidget,
        );

        // Step 16: Withdraw 1 000 000 from Computer via Goals -> Completed -> Забрать.
        await tapAndSettle(tester, stageNav('Цели'));
        await tapAndSettle(tester, stageKey('goals-segment-completed'));
        await tapAndSettle(tester, stageKey('goal-withdraw-${computer.id}'));
        await tester.enterText(find.byType(TextFormField).first, '1 000 000');
        await tester.pumpAndSettle();
        final confirmWithdraw = find.widgetWithText(
          FilledButton,
          'Забрать из копилки',
        );
        await tester.ensureVisible(confirmWithdraw);
        await tester.pumpAndSettle();
        await tester.tap(confirmWithdraw);
        await settleWithIo(tester);

        // Step 17: Computer returns to Active (90%), keeps history & revealed
        // Future Me letter, and does NOT steal Home focus from iPhone!
        expect(fixture.goals.featuredGoal?.id, iphone.id);
        expect(fixture.goals.completedGoals, isEmpty);
        expect(
          fixture.goals.activeGoals.map((g) => g.id).toSet(),
          {iphone.id, computer.id, vacation.id},
        );
        final reactivatedComputer = fixture.goals.goals.firstWhere(
          (g) => g.id == computer.id,
        );
        expect(reactivatedComputer.savedMinor, 9000000);
        expect(reactivatedComputer.canOpenFutureMe, isTrue);

        // Step 18: Switch to Active tab and manually select Computer as featured.
        await tapAndSettle(tester, stageKey('goals-segment-active'));
        await tapAndSettle(
          tester,
          stageKey('goal-set-featured-${computer.id}'),
        );
        await tapAndSettle(tester, stageNav('Главная'));
        expect(fixture.goals.featuredGoal?.id, computer.id);
        expect(
          find.descendant(
            of: find.byType(FeaturedGoalCard),
            matching: find.text('Компьютер'),
          ),
          findsOneWidget,
        );

        // Step 19: Deposit 1 000 000 again -> reaches 100% -> celebration plays
        // -> dismiss -> Home automatically rotates back to iPhone (78%)!
        await prepareDeposit(tester, '1 000 000');
        await waitForCelebrationStart(tester);
        await tester.pumpAndSettle();
        expect(fixture.goals.featuredGoal?.id, computer.id);
        await tapAndSettle(tester, stageKey('celebration-done'));
        await settleWithIo(tester);
        expect(celebration, findsNothing);
        expect(fixture.goals.featuredGoal?.id, iphone.id);
        expect(
          find.descendant(
            of: find.byType(FeaturedGoalCard),
            matching: find.text('iPhone'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'All-goals-completed E2E: clean Home state, jump to Completed goals, and creating a new goal restores active Home',
      (tester) async {
        final fixture = await setUpFixture(
          tester,
          const Size(390, 844),
          seed: (f) async {
            final g1 = await f.goals.createGoal(
              rawName: 'Наушники',
              rawTargetAmount: '2 000 000',
              currency: CurrencyDto.uzs,
            );
            final g2 = await f.goals.createGoal(
              rawName: 'Часы',
              rawTargetAmount: '1 000 000',
              currency: CurrencyDto.uzs,
            );
            await f.goals.recordDeposit(goalId: g1.id, rawAmount: '2 000 000');
            await f.goals.recordDeposit(goalId: g2.id, rawAmount: '900 000');
          },
        );

        // Only Часы (90%) is active and featured.
        expect(fixture.goals.featuredGoal?.name, 'Часы');

        // Complete the final active goal via Home -> celebration -> dismiss.
        await prepareDeposit(tester, '100 000');
        await waitForCelebrationStart(tester);
        await tester.pumpAndSettle();
        await tapAndSettle(tester, stageKey('celebration-done'));
        await settleWithIo(tester);

        // Home shows clean All-Goals-Completed state (zero active goals featured).
        expect(fixture.goals.featuredGoal, isNull);
        expect(fixture.goals.allGoalsCompleted, isTrue);
        expect(stageKey('home-all-completed-state'), findsOneWidget);
        expect(find.text('Все цели достигнуты'), findsOneWidget);
        expect(find.text('Выполненные цели (2)'), findsOneWidget);

        // Tapping "Выполненные цели (2)" opens Goals directly on Completed tab.
        await tapAndSettle(tester, stageKey('home-open-completed-goals'));
        expect(find.byType(GoalsScreen), findsOneWidget);
        expect(find.text('Наушники'), findsOneWidget);
        expect(find.text('Часы'), findsOneWidget);

        // Return to Home -> Create a new goal -> automatically featured on Home.
        await tapAndSettle(tester, stageNav('Главная'));
        await tapAndSettle(tester, stageKey('home-all-completed-create'));
        final fields = find.descendant(
          of: find.byType(GoalStudioScreen),
          matching: find.byType(TextFormField),
        );
        await tester.enterText(fields.at(0), 'Велосипед');
        await tester.enterText(fields.at(1), '5 000 000');
        await tester.pumpAndSettle();
        await tapAndSettle(
          tester,
          find.widgetWithText(FilledButton, 'Создать цель'),
        );
        await settleWithIo(tester);

        expect(fixture.goals.featuredGoal?.name, 'Велосипед');
        expect(fixture.goals.allGoalsCompleted, isFalse);
        expect(
          find.descendant(
            of: find.byType(FeaturedGoalCard),
            matching: find.text('Велосипед'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Stage 06C.1 — Themes, Reduced Motion & 150% Text Scale', () {
    for (final theme in NexusThemeId.values) {
      testWidgets(
        'renders All-Completed Home and Goals Completed tab cleanly in theme ${theme.name} at 150% text scale',
        (tester) async {
          final app = await mountThemeApp(
            tester,
            theme: theme,
            size: const Size(360, 800),
            textScale: 1.5,
            reducedMotion: true,
            seed: false,
          );
          await tester.runAsync(() async {
            final g = await app.ledger.goals.createGoal(
              rawName: 'Ноутбук для работы',
              rawTargetAmount: '15 000 000',
              currency: CurrencyDto.uzs,
              futureMe: const FutureMeEdit('Отличная работа!'),
            );
            await app.ledger.goals.recordDeposit(
              goalId: g.id,
              rawAmount: '15 000 000',
            );
          });
          await settleWithIo(tester);

          expect(stageKey('home-all-completed-state'), findsOneWidget);
          expect(find.text('Все цели достигнуты'), findsOneWidget);

          await tapAndSettle(tester, stageKey('home-open-completed-goals'));
          expect(find.byType(GoalsScreen), findsOneWidget);
          expect(find.text('Ноутбук для работы'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
