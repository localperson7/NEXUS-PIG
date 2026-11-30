import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;

String _resolveRustLibraryPath() {
  final fileName = Platform.isLinux
      ? 'libnexus_pig_core.so'
      : Platform.isMacOS
      ? 'libnexus_pig_core.dylib'
      : 'nexus_pig_core.dll';

  final candidates = <String>[
    '${Directory.current.path}/rust/target/debug/$fileName',
    '${Directory.current.path}/../rust/target/debug/$fileName',
  ];

  for (final candidate in candidates) {
    if (File(candidate).existsSync()) {
      return candidate;
    }
  }

  throw StateError(
    'Could not find compiled Rust shared library ($fileName). '
    'Run `cargo build` inside `rust/` first. Checked: $candidates',
  );
}

void main() {
  const engine = RustSavingsEngine();

  setUpAll(() async {
    final libPath = _resolveRustLibraryPath();
    await RustLib.init(externalLibrary: ExternalLibrary.open(libPath));
    GoalsDatabase.ensurePlatformFactoryInitialized();
  });

  group('Stage 03 SQLite v2 migration, auditable ledger & GoalsController', () {
    late Directory tempDir;
    late String dbPath;
    late GoalsDatabase database;
    late SqliteGoalsRepository goalsRepository;
    late SqliteTransactionsRepository transactionsRepository;
    late LocalGoalImageStore imageStore;
    late DateTime fakeNow;
    late GoalsController controller;

    Future<void> openStack() async {
      database = await GoalsDatabase.open(customPath: dbPath);
      goalsRepository = SqliteGoalsRepository(database);
      transactionsRepository = SqliteTransactionsRepository(database);
      imageStore = LocalGoalImageStore(baseDirectory: tempDir);
      controller = GoalsController(
        repository: goalsRepository,
        transactionsRepository: transactionsRepository,
        imageStore: imageStore,
        engine: engine,
        clock: () => fakeNow,
      );
      await controller.load();
    }

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('nexus_pig_stage03_');
      dbPath = p.join(tempDir.path, 'goals_v2.db');
      fakeNow = DateTime.utc(2026, 7, 1, 9, 0, 0);
      await openStack();
    });

    tearDown(() async {
      controller.dispose();
      await goalsRepository.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      '1. migrates a real v1 SQLite database to v2 without losing existing goals, deadlines, or image refs',
      () async {
        final v1Path = p.join(tempDir.path, 'legacy_v1.db');

        // Manually build a genuine Stage 02 v1 SQLite database (goals table only).
        final v1Db = await sqflite.openDatabase(
          v1Path,
          version: 1,
          onCreate: (sqflite.Database db, int version) async {
            await db.execute('''
              CREATE TABLE goals (
                id TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL,
                target_minor INTEGER NOT NULL CHECK(target_minor > 0),
                saved_minor INTEGER NOT NULL DEFAULT 0 CHECK(saved_minor >= 0),
                currency TEXT NOT NULL CHECK(currency IN ('UZS', 'USD', 'EUR')),
                deadline_iso TEXT,
                image_ref TEXT,
                is_featured INTEGER NOT NULL DEFAULT 0 CHECK(is_featured IN (0, 1)),
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL
              );
            ''');
            await db.execute('''
              CREATE INDEX idx_goals_featured_updated
              ON goals (is_featured DESC, updated_at_ms DESC);
            ''');
          },
        );

        final createdMs = DateTime.utc(2026, 5, 1, 12, 0, 0).millisecondsSinceEpoch;
        await v1Db.insert('goals', <String, Object?>{
          'id': 'goal-v1-uzs',
          'name': 'Google Pixel 11 Pro',
          'target_minor': 17000000,
          'saved_minor': 0,
          'currency': 'UZS',
          'deadline_iso': '2027-03-15',
          'image_ref': 'legacy-pixel.png',
          'is_featured': 1,
          'created_at_ms': createdMs,
          'updated_at_ms': createdMs,
        });
        await v1Db.insert('goals', <String, Object?>{
          'id': 'goal-v1-usd',
          'name': 'MacBook Pro',
          'target_minor': 250000,
          'saved_minor': 0,
          'currency': 'USD',
          'deadline_iso': null,
          'image_ref': null,
          'is_featured': 0,
          'created_at_ms': createdMs - 1000,
          'updated_at_ms': createdMs - 1000,
        });
        await v1Db.close();

        // Open with current GoalsDatabase (migrates incrementally v1 -> latest).
        final migratedDb = await GoalsDatabase.open(customPath: v1Path);
        addTearDown(migratedDb.close);

        final versionRows = await migratedDb.rawDatabase.rawQuery(
          'PRAGMA user_version;',
        );
        expect(
          sqflite.Sqflite.firstIntValue(versionRows),
          GoalsDatabase.schemaVersion,
        );

        final migratedGoalsRepo = SqliteGoalsRepository(migratedDb);
        final migratedTxRepo = SqliteTransactionsRepository(migratedDb);
        final migratedController = GoalsController(
          repository: migratedGoalsRepo,
          transactionsRepository: migratedTxRepo,
          imageStore: imageStore,
          engine: engine,
          clock: () => fakeNow,
        );
        addTearDown(migratedController.dispose);
        await migratedController.load();

        // All v1 goals survive completely intact.
        expect(migratedController.goals.length, 2);
        final pixel = migratedController.goals.firstWhere(
          (g) => g.id == 'goal-v1-uzs',
        );
        expect(pixel.name, 'Google Pixel 11 Pro');
        expect(pixel.targetMinor, 17000000);
        expect(pixel.savedMinor, 0);
        expect(pixel.currency, CurrencyDto.uzs);
        expect(pixel.deadline, DateTime.utc(2027, 3, 15));
        expect(pixel.imagePath, 'legacy-pixel.png');
        expect(pixel.isFeatured, isTrue);

        // Deposits and withdrawals commit cleanly on the migrated database.
        final deposit = await migratedController.recordDeposit(
          goalId: 'goal-v1-uzs',
          rawAmount: '5 000 000',
          rawNote: 'Стартовый взнос',
        );
        expect(deposit.updatedGoal.savedMinor, 5000000);
        expect(deposit.wasDuplicate, isFalse);

        fakeNow = fakeNow.add(const Duration(minutes: 5));
        final withdrawal = await migratedController.recordWithdrawal(
          goalId: 'goal-v1-uzs',
          rawAmount: '750 000',
          rawNote: 'Небольшой расход',
        );
        expect(withdrawal.updatedGoal.savedMinor, 4250000);
        expect(withdrawal.progress.clampedProgressBps, 2500);
        expect(migratedController.recentTransactionsForGoal('goal-v1-uzs').length, 2);
      },
    );

    test(
      '2. handles deposits, withdrawals, overdraft rollback, invalid amounts, and currency mismatch',
      () async {
        final goal = await controller.createGoal(
          rawName: 'Поездка в Самарканд',
          rawTargetAmount: '4 000 000',
          currency: CurrencyDto.uzs,
        );

        // Single deposit
        final d1 = await controller.recordDeposit(
          goalId: goal.id,
          rawAmount: '1 000 000',
          rawNote: '  Зарплата  ',
        );
        expect(d1.transaction.amountMinor, 1000000);
        expect(d1.transaction.note, 'Зарплата');
        expect(d1.updatedGoal.savedMinor, 1000000);
        expect(d1.progress.clampedProgressBps, 2500);

        // Second deposit
        fakeNow = fakeNow.add(const Duration(minutes: 10));
        final d2 = await controller.recordDeposit(
          goalId: goal.id,
          rawAmount: '500 000',
        );
        expect(d2.updatedGoal.savedMinor, 1500000);

        // Valid withdrawal
        fakeNow = fakeNow.add(const Duration(minutes: 10));
        final w1 = await controller.recordWithdrawal(
          goalId: goal.id,
          rawAmount: '300 000',
          rawNote: 'Билеты',
        );
        expect(w1.updatedGoal.savedMinor, 1200000);
        expect(controller.recentTransactionsForGoal(goal.id).length, 3);

        Future<void> expectCleanValidationRejection(
          Future<Object?> Function() action,
        ) async {
          try {
            await action();
            fail('Expected GoalValidationException');
          } on GoalValidationException catch (e) {
            expect(e.message.trim(), isNotEmpty);
            expect(e.message, isNot(contains('AnyhowException')));
            expect(e.message, isNot(contains('FrbException')));
            expect(e.message, isNot(contains('Stack backtrace')));
          }
        }

        // Withdrawal exceeding balance -> rejected & rolled back (0 rows added)
        await expectCleanValidationRejection(
          () => controller.recordWithdrawal(
            goalId: goal.id,
            rawAmount: '1 200 001',
          ),
        );

        // Zero amount rejected
        await expectCleanValidationRejection(
          () => controller.recordDeposit(goalId: goal.id, rawAmount: '0'),
        );

        // Negative amount rejected
        await expectCleanValidationRejection(
          () => controller.recordDeposit(goalId: goal.id, rawAmount: '-50000'),
        );

        // Currency mismatch rejected
        await expectCleanValidationRejection(
          () => controller.recordDeposit(
            goalId: goal.id,
            rawAmount: '100',
            requestedCurrency: CurrencyDto.usd,
          ),
        );

        // Balance and row count remained strictly unchanged after all failures.
        expect(controller.featuredGoal?.savedMinor, 1200000);
        final persistedRows = await transactionsRepository
            .listChronologicalForGoal(goal.id);
        expect(persistedRows.length, 3);
      },
    );

    test(
      '3. persists 100% fully funded and >100% overfunded goals preserving extra savings',
      () async {
        final goal = await controller.createGoal(
          rawName: 'Наушники',
          rawTargetAmount: '200.00',
          currency: CurrencyDto.usd,
        );

        // Reach exact 100%
        final funded = await controller.recordDeposit(
          goalId: goal.id,
          rawAmount: '200.00',
        );
        expect(funded.updatedGoal.savedMinor, 20000);
        expect(funded.progress.isCompleted, isTrue);
        expect(funded.progress.isOverfunded, isFalse);
        expect(funded.progress.remainingMinor, 0);
        expect(funded.progress.overfundedMinor, 0);
        expect(funded.progress.clampedProgressBps, 10000);

        // Exceed 100% -> extra savings preserved accurately
        fakeNow = fakeNow.add(const Duration(minutes: 5));
        final overfunded = await controller.recordDeposit(
          goalId: goal.id,
          rawAmount: '45.50',
          rawNote: 'Запас на чехол',
        );
        expect(overfunded.updatedGoal.savedMinor, 24550);
        expect(overfunded.progress.isCompleted, isTrue);
        expect(overfunded.progress.isOverfunded, isTrue);
        expect(overfunded.progress.remainingMinor, 0);
        expect(overfunded.progress.overfundedMinor, 4550);
        expect(overfunded.progress.clampedProgressBps, 10000);
        expect(overfunded.progress.rawProgressBps, BigInt.from(12275));

        final persistedGoal = await goalsRepository.getGoalById(goal.id);
        expect(persistedGoal?.savedMinor, 24550);
      },
    );

    test(
      '4. deduplicates repeated submissions via idempotencyKey without doubling balance',
      () async {
        final goal = await controller.createGoal(
          rawName: 'Велосипед',
          rawTargetAmount: '500',
          currency: CurrencyDto.eur,
        );

        const depositKey = 'idem-deposit-001';
        final first = await controller.recordDeposit(
          goalId: goal.id,
          rawAmount: '125,50',
          rawNote: 'Аванс',
          idempotencyKey: depositKey,
        );
        expect(first.wasDuplicate, isFalse);
        expect(first.updatedGoal.savedMinor, 12550);

        // Retry with the exact same idempotencyKey
        fakeNow = fakeNow.add(const Duration(seconds: 2));
        final retry = await controller.recordDeposit(
          goalId: goal.id,
          rawAmount: '125,50',
          rawNote: 'Аванс',
          idempotencyKey: depositKey,
        );
        expect(retry.wasDuplicate, isTrue);
        expect(retry.transaction.id, first.transaction.id);
        expect(retry.updatedGoal.savedMinor, 12550);
        expect(controller.featuredGoal?.savedMinor, 12550);
        expect(
          (await transactionsRepository.listChronologicalForGoal(goal.id))
              .length,
          1,
        );

        // Same deduplication guarantee for reversal idempotencyKey
        const reversalKey = 'idem-reversal-001';
        final rev1 = await controller.reverseTransaction(
          goalId: goal.id,
          targetTransactionId: first.transaction.id,
          idempotencyKey: reversalKey,
        );
        expect(rev1.wasDuplicate, isFalse);
        expect(rev1.updatedGoal.savedMinor, 0);

        final rev2 = await controller.reverseTransaction(
          goalId: goal.id,
          targetTransactionId: first.transaction.id,
          idempotencyKey: reversalKey,
        );
        expect(rev2.wasDuplicate, isTrue);
        expect(rev2.transaction.id, rev1.transaction.id);
        expect(rev2.updatedGoal.savedMinor, 0);
        expect(
          (await transactionsRepository.listChronologicalForGoal(goal.id))
              .length,
          2,
        );
      },
    );

    test(
      '5. survives app restart and reconciles drifted goal saved_minor from ledger via Rust',
      () async {
        final goal = await controller.createGoal(
          rawName: 'Фотоаппарат',
          rawTargetAmount: '1 200',
          currency: CurrencyDto.usd,
        );

        await controller.recordDeposit(
          goalId: goal.id,
          rawAmount: '400.00',
          rawNote: 'Депозит 1',
        );
        fakeNow = fakeNow.add(const Duration(minutes: 10));
        await controller.recordDeposit(
          goalId: goal.id,
          rawAmount: '250.50',
          rawNote: 'Депозит 2',
        );
        fakeNow = fakeNow.add(const Duration(minutes: 10));
        await controller.recordWithdrawal(
          goalId: goal.id,
          rawAmount: '50.25',
          rawNote: 'Снятие 1',
        );

        // Intentionally corrupt cached goals.saved_minor projection to verify
        // startup reconcileGoalBalances() repairs it from the ledger.
        await database.rawDatabase.update(
          GoalsDatabase.goalsTable,
          const <String, Object?>{'saved_minor': 999999},
          where: 'id = ?',
          whereArgs: <Object>[goal.id],
        );

        // Simulate full app restart: close DB, reopen at same path, load().
        controller.dispose();
        await goalsRepository.close();
        expect(database.isOpen, isFalse);

        await openStack();

        expect(controller.loadError, isNull);
        final reloaded = controller.goals.single;
        expect(reloaded.id, goal.id);
        expect(reloaded.savedMinor, 60025); // 400.00 + 250.50 - 50.25 = 600.25

        final progress = controller.progressForGoal(reloaded);
        expect(progress.savedMinor, 60025);
        expect(progress.remainingMinor, 59975);

        final recent = controller.recentTransactionsForGoal(goal.id);
        expect(recent.length, 3);
        expect(recent[0].note, 'Снятие 1');
        expect(recent[1].note, 'Депозит 2');
        expect(recent[2].note, 'Депозит 1');
      },
    );

    test(
      '6. performs auditable reversals of deposits and withdrawals and blocks invalid reversals',
      () async {
        final goal = await controller.createGoal(
          rawName: 'Резервный фонд',
          rawTargetAmount: '10 000 000',
          currency: CurrencyDto.uzs,
        );

        final dep1 = await controller.recordDeposit(
          goalId: goal.id,
          rawAmount: '3 000 000',
          rawNote: 'Первое пополнение',
        );
        fakeNow = fakeNow.add(const Duration(minutes: 5));
        final dep2 = await controller.recordDeposit(
          goalId: goal.id,
          rawAmount: '1 000 000',
          rawNote: 'Ошибочное пополнение',
        );
        fakeNow = fakeNow.add(const Duration(minutes: 5));
        final wdr1 = await controller.recordWithdrawal(
          goalId: goal.id,
          rawAmount: '2 500 000',
          rawNote: 'Срочное снятие',
        );
        // Current balance: 3_000_000 + 1_000_000 - 2_500_000 = 1_500_000.
        expect(controller.featuredGoal?.savedMinor, 1500000);

        // Blocking deposit reversal when remaining balance (1_500_000) < dep1 (3_000_000)
        await expectLater(
          () => controller.reverseTransaction(
            goalId: goal.id,
            targetTransactionId: dep1.transaction.id,
          ),
          throwsA(isA<GoalValidationException>()),
        );
        expect(controller.isTransactionReversed(goal.id, dep1.transaction.id), isFalse);

        // Reverse dep2 (1_000_000) -> appends a withdrawal, balance becomes 500_000
        fakeNow = fakeNow.add(const Duration(minutes: 5));
        final revDep2 = await controller.reverseTransaction(
          goalId: goal.id,
          targetTransactionId: dep2.transaction.id,
        );
        expect(revDep2.transaction.isReversal, isTrue);
        expect(revDep2.transaction.kind, TransactionKindDto.withdrawal);
        expect(revDep2.transaction.amountMinor, 1000000);
        expect(revDep2.transaction.reversedTransactionId, dep2.transaction.id);
        expect(revDep2.transaction.note, 'Исправление операции');
        expect(revDep2.updatedGoal.savedMinor, 500000);
        expect(controller.isTransactionReversed(goal.id, dep2.transaction.id), isTrue);

        // Blocking duplicate reversal of dep2 (with a new idempotencyKey)
        await expectLater(
          () => controller.reverseTransaction(
            goalId: goal.id,
            targetTransactionId: dep2.transaction.id,
          ),
          throwsA(isA<GoalValidationException>()),
        );

        // Blocking reversing a reversal entry
        await expectLater(
          () => controller.reverseTransaction(
            goalId: goal.id,
            targetTransactionId: revDep2.transaction.id,
          ),
          throwsA(isA<GoalValidationException>()),
        );

        // Reverse withdrawal wdr1 (2_500_000) -> appends a deposit, balance becomes 3_000_000
        fakeNow = fakeNow.add(const Duration(minutes: 5));
        final revWdr1 = await controller.reverseTransaction(
          goalId: goal.id,
          targetTransactionId: wdr1.transaction.id,
          rawNote: '  Возврат снятия  ',
        );
        expect(revWdr1.transaction.isReversal, isTrue);
        expect(revWdr1.transaction.kind, TransactionKindDto.deposit);
        expect(revWdr1.transaction.amountMinor, 2500000);
        expect(revWdr1.transaction.reversedTransactionId, wdr1.transaction.id);
        expect(revWdr1.transaction.note, 'Возврат снятия');
        expect(revWdr1.updatedGoal.savedMinor, 3000000);
        expect(controller.isTransactionReversed(goal.id, wdr1.transaction.id), isTrue);

        // Append-only: all 5 entries exist in chronological ledger.
        final allRows = await transactionsRepository.listChronologicalForGoal(
          goal.id,
        );
        expect(allRows.length, 5);
      },
    );

    test(
      '7. isolates multi-goal balances across currencies (UZS vs USD)',
      () async {
        final uzsGoal = await controller.createGoal(
          rawName: 'Смартфон UZS',
          rawTargetAmount: '10 000 000',
          currency: CurrencyDto.uzs,
        );
        final usdGoal = await controller.createGoal(
          rawName: 'Ноутбук USD',
          rawTargetAmount: '2 000.00',
          currency: CurrencyDto.usd,
        );

        await controller.recordDeposit(
          goalId: uzsGoal.id,
          rawAmount: '2 500 000',
        );
        await controller.recordWithdrawal(
          goalId: uzsGoal.id,
          rawAmount: '500 000',
        );

        final reloadedUzs = controller.goals.firstWhere(
          (g) => g.id == uzsGoal.id,
        );
        final reloadedUsd = controller.goals.firstWhere(
          (g) => g.id == usdGoal.id,
        );

        expect(reloadedUzs.savedMinor, 2000000);
        expect(reloadedUsd.savedMinor, 0);
        expect(controller.recentTransactionsForGoal(uzsGoal.id).length, 2);
        expect(controller.recentTransactionsForGoal(usdGoal.id), isEmpty);

        await controller.recordDeposit(
          goalId: usdGoal.id,
          rawAmount: '350.75',
        );
        expect(
          controller.goals.firstWhere((g) => g.id == uzsGoal.id).savedMinor,
          2000000,
        );
        expect(
          controller.goals.firstWhere((g) => g.id == usdGoal.id).savedMinor,
          35075,
        );
      },
    );

    test(
      '8. deleting a goal cascades its transaction rows while preserving other goals transactions',
      () async {
        final goalA = await controller.createGoal(
          rawName: 'Цель A',
          rawTargetAmount: '1 000 000',
          currency: CurrencyDto.uzs,
        );
        final goalB = await controller.createGoal(
          rawName: 'Цель B',
          rawTargetAmount: '500.00',
          currency: CurrencyDto.usd,
        );

        await controller.recordDeposit(
          goalId: goalA.id,
          rawAmount: '200 000',
        );
        await controller.recordDeposit(
          goalId: goalA.id,
          rawAmount: '100 000',
        );
        await controller.recordDeposit(
          goalId: goalB.id,
          rawAmount: '120.00',
        );

        await controller.deleteGoal(goalA.id);

        // Direct SQL verification: goalA rows cascaded away, goalB rows intact.
        final remainingA = await database.rawDatabase.query(
          GoalsDatabase.transactionsTable,
          where: 'goal_id = ?',
          whereArgs: <Object>[goalA.id],
        );
        final remainingB = await database.rawDatabase.query(
          GoalsDatabase.transactionsTable,
          where: 'goal_id = ?',
          whereArgs: <Object>[goalB.id],
        );

        expect(remainingA, isEmpty);
        expect(remainingB.length, 1);
        expect(controller.recentTransactionsForGoal(goalA.id), isEmpty);
        expect(controller.hasTransactionsForGoal(goalA.id), isFalse);
        expect(controller.recentTransactionsForGoal(goalB.id).length, 1);
        expect(controller.featuredGoal?.id, goalB.id);
        expect(controller.featuredGoal?.savedMinor, 12000);
      },
    );

    test(
      '9. blocks changing currency on a goal with transactions while allowing it on empty goals',
      () async {
        final emptyGoal = await controller.createGoal(
          rawName: 'Без операций',
          rawTargetAmount: '1 000 000',
          currency: CurrencyDto.uzs,
        );

        // Goal without transactions CAN change currency freely.
        final changed = await controller.updateGoal(
          existing: emptyGoal,
          rawName: 'Без операций',
          rawTargetAmount: '100.00',
          currency: CurrencyDto.usd,
        );
        expect(changed.currency, CurrencyDto.usd);
        expect(changed.targetMinor, 10000);

        // Once a deposit occurs, currency change is blocked.
        final dep = await controller.recordDeposit(
          goalId: changed.id,
          rawAmount: '25.00',
        );
        await expectLater(
          () => controller.updateGoal(
            existing: dep.updatedGoal,
            rawName: dep.updatedGoal.name,
            rawTargetAmount: '100.00',
            currency: CurrencyDto.eur,
          ),
          throwsA(
            isA<GoalValidationException>().having(
              (e) => e.message,
              'message',
              'Нельзя изменить валюту цели с операциями. '
                  'Конвертация валют появится на Этапе 04',
            ),
          ),
        );

        // Even if the balance is withdrawn back to 0, history still exists ->
        // currency change remains blocked so ledger currency stays consistent.
        final wdr = await controller.recordWithdrawal(
          goalId: changed.id,
          rawAmount: '25.00',
        );
        expect(wdr.updatedGoal.savedMinor, 0);
        expect(controller.hasTransactionsForGoal(changed.id), isTrue);

        await expectLater(
          () => controller.updateGoal(
            existing: wdr.updatedGoal,
            rawName: wdr.updatedGoal.name,
            rawTargetAmount: '100.00',
            currency: CurrencyDto.uzs,
          ),
          throwsA(
            isA<GoalValidationException>().having(
              (e) => e.message,
              'message',
              'Нельзя изменить валюту цели с операциями. '
                  'Конвертация валют появится на Этапе 04',
            ),
          ),
        );
      },
    );
  });
}
