import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart' show BottomSheet, Navigator, Size;
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/app/startup_failure.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

import 'support/history_app_fixture.dart';

/// Stage 07 regression tests for defects found during the stabilization pass.
void main() {
  setUpAll(initializeHistoryRust);

  Future<Fixture> openFixture() async {
    final dir = await Directory.systemTemp.createTemp('nexus_stage07_');
    final f = Fixture(dir);
    await f.open();
    addTearDown(() async {
      await f.close();
      if (dir.existsSync()) await dir.delete(recursive: true);
    });
    return f;
  }

  group('S07-01 ledger stays replayable when the device clock moves back', () {
    test(
      'withdrawal stamped earlier than its deposit is clamped, app reloads',
      () async {
        final f = await openFixture();
        final goal = await f.goals.createGoal(
          rawName: 'Часы назад',
          rawTargetAmount: '1 000 000',
          currency: CurrencyDto.uzs,
        );

        final t0 = DateTime.utc(2027, 3, 12, 12);
        await f.record(goal.id, TransactionKindDto.deposit, '1 000', t0);
        // The clock is corrected one hour back before the next operation.
        final withdrawal = await f.record(
          goal.id,
          TransactionKindDto.withdrawal,
          '400',
          t0.subtract(const Duration(hours: 1)),
        );

        // A cold start must still load and reconcile the goal.
        await f.close();
        await f.open();
        expect(f.goals.loadError, isNull);
        final reloaded = f.goals.goals.single;
        expect(reloaded.savedMinor, 600);

        final ledger = await f.ledger.listChronologicalForGoal(goal.id);
        expect(ledger.map((e) => e.kind), [
          TransactionKindDto.deposit,
          TransactionKindDto.withdrawal,
        ]);
        final stamped = ledger.last;
        expect(stamped.id, withdrawal);
        expect(stamped.createdAt.isBefore(ledger.first.createdAt), isFalse);

        // Reversal after the same clock regression is also safe.
        await f.goals.reverseTransaction(
          goalId: goal.id,
          targetTransactionId: withdrawal,
        );
        expect(f.goals.goals.single.savedMinor, 1000);
      },
    );
  });

  group('S07-02 databases written by older builds with an inverted ledger heal on load', () {
    test('out-of-order timestamps are restored from insertion order', () async {
      final f = await openFixture();
      final goal = await f.goals.createGoal(
        rawName: 'Старая запись',
        rawTargetAmount: '1 000 000',
        currency: CurrencyDto.uzs,
      );
      final t0 = DateTime.utc(2027, 3, 12, 12).millisecondsSinceEpoch;
      final raw = f.db.rawDatabase;
      Map<String, Object?> row(String id, String kind, int amount, int ms) => {
        'id': id,
        'goal_id': goal.id,
        'kind': kind,
        'amount_minor': amount,
        'currency': 'UZS',
        'created_at_ms': ms,
        'idempotency_key': 'k-$id',
      };
      // Inserted deposit first, withdrawal second, but stamped an hour earlier.
      await raw.insert('transactions', row('d1', 'deposit', 1000, t0));
      await raw.insert(
        'transactions',
        row('w1', 'withdrawal', 400, t0 - 3600000),
      );
      await raw.update(
        'goals',
        {'saved_minor': 600},
        where: 'id = ?',
        whereArgs: [goal.id],
      );

      await f.close();
      await f.open();

      expect(f.goals.loadError, isNull);
      expect(f.goals.goals.single.savedMinor, 600);
      final ledger = await f.ledger.listChronologicalForGoal(goal.id);
      expect(ledger.map((e) => e.id), ['d1', 'w1']);
      expect(ledger.last.createdAt.millisecondsSinceEpoch, t0);
    });

    test(
      'a genuinely corrupt goal does not block the others from loading',
      () async {
        final f = await openFixture();
        final bad = await f.goals.createGoal(
          rawName: 'Повреждена',
          rawTargetAmount: '1 000 000',
          currency: CurrencyDto.uzs,
        );
        final good = await f.goals.createGoal(
          rawName: 'Исправна',
          rawTargetAmount: '1 000 000',
          currency: CurrencyDto.uzs,
        );
        await f.record(
          good.id,
          TransactionKindDto.deposit,
          '700',
          DateTime.utc(2027, 1, 1),
        );
        // A withdrawal with no funds in either order cannot be replayed.
        await f.db.rawDatabase.insert('transactions', {
          'id': 'bad-w',
          'goal_id': bad.id,
          'kind': 'withdrawal',
          'amount_minor': 50,
          'currency': 'UZS',
          'created_at_ms': 1000,
          'idempotency_key': 'k-bad',
        });

        await f.close();
        await f.open();

        expect(f.goals.loadError, isNull);
        expect(
          f.goals.goals.firstWhere((g) => g.id == good.id).savedMinor,
          700,
        );
        expect(f.goals.goals, hasLength(2));
      },
    );
  });

  group('S07-03 startup failures are explained and recoverable', () {
    test('error classification never exposes raw exception text', () {
      expect(
        describeStartupFailure(UnsupportedError('Понижение версии (v8 -> v7)')),
        contains('более новой версией'),
      );
      expect(
        describeStartupFailure(Exception('database or disk is full')),
        contains('свободного места'),
      );
      expect(
        describeStartupFailure(
          Exception('file is not a database /secret/path'),
        ),
        isNot(contains('/secret/path')),
      );
      expect(
        describeStartupFailure(Exception('database is locked')),
        contains('занят'),
      );
      expect(
        describeStartupFailure(StateError('boom')),
        contains('Закройте NEXUS PIG'),
      );
    });

    testWidgets('failure screen offers a single in-flight retry', (
      tester,
    ) async {
      var attempts = 0;
      final gate = Completer<void>();
      await tester.pumpWidget(
        StartupFailureApp(
          message: describeStartupFailure(StateError('x')),
          onRetry: () async {
            attempts++;
            await gate.future;
          },
        ),
      );
      expect(
        find.byKey(const ValueKey('startup-failure-title')),
        findsOneWidget,
      );
      expect(
        find.text('Ваши записи не изменены и не удалены.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('startup-failure-retry')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('startup-failure-retry')));
      await tester.pump();
      expect(attempts, 1);
      expect(find.text('Повторяем…'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Повторить'), findsOneWidget);
    });
  });

  group('S07-04 a Home hold is released when the receipt never arrives', () {
    testWidgets('dismissing the sheet rotates away from the completed goal', (
      tester,
    ) async {
      late String computerId;
      final f = await setUpFixture(
        tester,
        const Size(390, 844),
        seed: (f) async {
          final computer = await f.goals.createGoal(
            rawName: 'Компьютер',
            rawTargetAmount: '1 000',
            currency: CurrencyDto.uzs,
          );
          computerId = computer.id;
          final phone = await f.goals.createGoal(
            rawName: 'Телефон',
            rawTargetAmount: '1 000',
            currency: CurrencyDto.uzs,
          );
          await f.goals.recordDeposit(goalId: phone.id, rawAmount: '500');
          await f.goals.recordDeposit(goalId: computer.id, rawAmount: '900');
        },
      );
      expect(f.goals.featuredGoal?.id, computerId);

      // The deposit commits and holds the goal, but its receipt is lost.
      await tester.runAsync(
        () => f.goals.recordDeposit(
          goalId: computerId,
          rawAmount: '100',
          deferFeaturedRotation: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(f.goals.celebrationHeldGoalId, computerId);
      expect(f.goals.featuredGoal?.id, computerId);

      // Opening and dismissing the sheet on Home must free the hold.
      await tapAndSettle(tester, find.text('Добавить деньги'));
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await settleWithIo(tester);

      expect(f.goals.celebrationHeldGoalId, isNull);
      expect(f.goals.featuredGoal?.name, 'Телефон');
    });
  });

  group('S07-05 GoalsController load errors never expose raw exception text', () {
    test('repository failure sets a sanitized Russian loadError', () async {
      final f = await openFixture();
      await f.db.close();

      await f.goals.load();

      expect(f.goals.loadError, isNotNull);
      expect(f.goals.loadError, isNot(contains('DatabaseException')));
      expect(f.goals.loadError, isNot(contains(f.dir.path)));
      expect(f.goals.loadError, contains('Не удалось загрузить сохранённые цели'));
    });
  });
}
