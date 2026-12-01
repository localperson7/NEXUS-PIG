import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan_repository.dart';
import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show TransactionKindDto;
import 'package:sqflite/sqflite.dart';

/// Persists plan revisions independently of the append-only savings ledger.
class SqliteSavingsPlanRepository implements SavingsPlanRepository {
  SqliteSavingsPlanRepository(this._goalsDatabase);

  final GoalsDatabase _goalsDatabase;

  // Schedule version 1 anchors weekly and monthly dates to the start date
  // and uses the last day in shorter months.
  static const _scheduleVersion = 1;

  @override
  Future<SavingsPlanContext> load(String goalId) {
    return _goalsDatabase.rawDatabase.transaction((txn) async {
      final goal = await _loadGoal(txn, goalId);
      final planRow = await _latestPlanRow(txn, goalId);
      final plan = planRow == null ? null : _planFromRow(planRow);
      final latestTransactionId = await _latestTransactionId(txn, goalId);
      final transactions = plan == null || plan.currency != goal.currency
          ? const <SavingsPlanLedgerEvent>[]
          : await _loadLedgerEvents(
              txn,
              goal,
              planRow!['baseline_transaction_id'] as String?,
            );
      return SavingsPlanContext(
        goalId: goal.id,
        goalName: goal.name,
        targetMinor: goal.targetMinor,
        savedMinor: goal.savedMinor,
        currency: goal.currency,
        goalDeadline: goal.deadline,
        plan: plan,
        transactions: transactions,
        latestTransactionId: latestTransactionId,
      );
    });
  }

  /// Returns all accepted revisions for this goal, newest first.
  @override
  Future<List<SavedSavingsPlan>> history(String goalId) async {
    final rows = await _goalsDatabase.rawDatabase.query(
      GoalsDatabase.savingsPlansTable,
      where: 'goal_id = ?',
      whereArgs: [goalId],
      orderBy: 'revision DESC',
    );
    return List.unmodifiable(rows.map(_planFromRow));
  }

  /// Appends a new immutable revision if the reviewed inputs still agree.
  ///
  /// The optional goal deadline edit and the new revision share one database
  /// transaction. The ledger is read-only in this operation.
  @override
  Future<SavedSavingsPlan> save({
    required SavingsPlanContext expected,
    required DateTime now,
    required DateTime startDate,
    required DateTime deadline,
    required PlannerFrequencyDto frequency,
    required int originalRegularMinor,
    required bool updateGoalDeadline,
  }) {
    return _goalsDatabase.rawDatabase.transaction((txn) async {
      final goal = await _loadGoal(txn, expected.goalId);
      final currentPlan = await _latestPlanRow(txn, goal.id);
      final latestTransactionId = await _latestTransactionId(txn, goal.id);
      if (goal.targetMinor != expected.targetMinor ||
          goal.savedMinor != expected.savedMinor ||
          goal.currency != expected.currency ||
          goal.deadline != expected.goalDeadline ||
          currentPlan?['id'] != expected.plan?.id ||
          latestTransactionId != expected.latestTransactionId) {
        throw const SavingsPlanConflictException();
      }

      final baselineDate = SavingsGoal.normalizeDateOnly(now);
      final normalizedStart = SavingsGoal.normalizeDateOnly(startDate);
      final normalizedDeadline = SavingsGoal.normalizeDateOnly(deadline);
      final recommendation = calculateSavingsPlanApi(
        input: PlannerInputDto(
          targetMinor: goal.targetMinor,
          savedMinor: goal.savedMinor,
          currency: goal.currency,
          today: plannerDateCode(baselineDate),
          startDate: plannerDateCode(normalizedStart),
          deadline: plannerDateCode(normalizedDeadline),
          frequency: frequency,
        ),
      );
      if (!recommendation.isFeasible ||
          recommendation.regularMinor != originalRegularMinor) {
        throw const SavingsPlanConflictException();
      }

      final followsGoalDeadline =
          updateGoalDeadline || goal.deadline == normalizedDeadline;
      final row = <String, Object?>{
        'id': SavingsGoal.generateId(),
        'goal_id': goal.id,
        'revision': ((currentPlan?['revision'] as int?) ?? 0) + 1,
        'created_at_ms': now.millisecondsSinceEpoch,
        'baseline_date_iso': SavingsGoal.formatDeadlineIso(baselineDate),
        'baseline_target_minor': goal.targetMinor,
        'baseline_saved_minor': goal.savedMinor,
        'currency': currencyDtoToDbCode(goal.currency),
        'start_date_iso': SavingsGoal.formatDeadlineIso(normalizedStart),
        'deadline_iso': SavingsGoal.formatDeadlineIso(normalizedDeadline),
        'frequency': frequency.name,
        'schedule_version': _scheduleVersion,
        'original_regular_minor': recommendation.regularMinor,
        'follows_goal_deadline': followsGoalDeadline ? 1 : 0,
        'baseline_transaction_id': latestTransactionId,
      };
      if (updateGoalDeadline && goal.deadline != normalizedDeadline) {
        await txn.update(
          GoalsDatabase.goalsTable,
          {
            'deadline_iso': row['deadline_iso'],
            'updated_at_ms': now.millisecondsSinceEpoch,
          },
          where: 'id = ?',
          whereArgs: [goal.id],
        );
      }
      await txn.insert(GoalsDatabase.savingsPlansTable, row);
      return _planFromRow(row);
    });
  }

  static Future<SavingsGoal> _loadGoal(Transaction txn, String goalId) async {
    final rows = await txn.query(
      GoalsDatabase.goalsTable,
      where: 'id = ?',
      whereArgs: [goalId],
      limit: 1,
    );
    if (rows.isEmpty) throw const SavingsPlanGoalNotFoundException();
    return SqliteGoalsRepository.goalFromRow(rows.single);
  }

  static Future<Map<String, Object?>?> _latestPlanRow(
    Transaction txn,
    String goalId,
  ) async {
    final rows = await txn.query(
      GoalsDatabase.savingsPlansTable,
      where: 'goal_id = ?',
      whereArgs: [goalId],
      orderBy: 'revision DESC',
      limit: 1,
    );
    return rows.firstOrNull;
  }

  static Future<String?> _latestTransactionId(
    Transaction txn,
    String goalId,
  ) async {
    final rows = await txn.query(
      GoalsDatabase.transactionsTable,
      columns: ['id'],
      where: 'goal_id = ?',
      whereArgs: [goalId],
      orderBy: 'rowid DESC',
      limit: 1,
    );
    return rows.firstOrNull?['id'] as String?;
  }

  static Future<List<SavingsPlanLedgerEvent>> _loadLedgerEvents(
    Transaction txn,
    SavingsGoal goal,
    String? baselineTransactionId,
  ) async {
    final args = <Object>[goal.id];
    var where = 'goal_id = ?';
    if (baselineTransactionId != null) {
      // Resolve the stable ID to its current rowid. A SQLite rebuild can
      // renumber rowids even though the surviving ledger order is preserved.
      final cutoff = await txn.query(
        GoalsDatabase.transactionsTable,
        columns: ['rowid'],
        where: 'id = ? AND goal_id = ?',
        whereArgs: [baselineTransactionId, goal.id],
      );
      if (cutoff.isEmpty) {
        throw StateError('Исходная операция плана не найдена.');
      }
      where += ' AND rowid > ?';
      args.add(cutoff.single['rowid'] as int);
    }
    final rows = await txn.query(
      GoalsDatabase.transactionsTable,
      columns: ['kind', 'amount_minor', 'currency', 'created_at_ms'],
      where: where,
      whereArgs: args,
      orderBy: 'created_at_ms ASC, rowid ASC',
    );
    return List.unmodifiable(
      rows.map((row) {
        if (row['currency'] != currencyDtoToDbCode(goal.currency)) {
          throw StateError('Валюта операции не совпадает с валютой цели.');
        }
        final amountMinor = row['amount_minor'] as int;
        final kind = transactionKindFromDbCode(row['kind'] as String);
        return SavingsPlanLedgerEvent(
          createdAt: _utcTimestamp(row['created_at_ms'] as int),
          deltaMinor: kind == TransactionKindDto.deposit
              ? amountMinor
              : -amountMinor,
        );
      }),
    );
  }

  static SavedSavingsPlan _planFromRow(Map<String, Object?> row) {
    final scheduleVersion = row['schedule_version'] as int;
    if (scheduleVersion != _scheduleVersion) {
      throw StateError('Неизвестная версия графика накоплений.');
    }
    return SavedSavingsPlan(
      id: row['id'] as String,
      goalId: row['goal_id'] as String,
      revision: row['revision'] as int,
      createdAt: _utcTimestamp(row['created_at_ms'] as int),
      baselineDate: _dateOnly(row, 'baseline_date_iso'),
      baselineTargetMinor: row['baseline_target_minor'] as int,
      baselineSavedMinor: row['baseline_saved_minor'] as int,
      currency: currencyDtoFromDbCode(row['currency'] as String),
      startDate: _dateOnly(row, 'start_date_iso'),
      deadline: _dateOnly(row, 'deadline_iso'),
      frequency: PlannerFrequencyDto.values.byName(row['frequency'] as String),
      originalRegularMinor: row['original_regular_minor'] as int,
      followsGoalDeadline: row['follows_goal_deadline'] == 1,
    );
  }

  static DateTime _dateOnly(Map<String, Object?> row, String column) =>
      SavingsGoal.parseDeadlineIso(row[column] as String)!;

  static DateTime _utcTimestamp(int milliseconds) =>
      DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);
}
