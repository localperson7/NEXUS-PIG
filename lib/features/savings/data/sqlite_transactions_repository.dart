import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/features/savings/domain/transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show CurrencyDto, LedgerEntryDto, TransactionKindDto;
import 'package:sqflite/sqflite.dart';

/// Transactional SQLite implementation of [TransactionsRepository].
///
/// Enforces append-only ledger invariants inside SQLite transactions while
/// delegating every validation, ledger replay, and reversal plan to Rust
/// ([SavingsCalculationEngine]).
class SqliteTransactionsRepository implements TransactionsRepository {
  SqliteTransactionsRepository(this._goalsDatabase);

  static const String defaultReversalNote = 'Исправление операции';

  final GoalsDatabase _goalsDatabase;

  Database get _db => _goalsDatabase.rawDatabase;

  @override
  Future<List<SavingsTransaction>> listRecentForGoal(
    String goalId, {
    int limit = 20,
  }) async {
    final rows = await _db.query(
      GoalsDatabase.transactionsTable,
      where: 'goal_id = ?',
      whereArgs: <Object>[goalId],
      orderBy: 'created_at_ms DESC, rowid DESC',
      limit: limit,
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  @override
  Future<List<SavingsTransaction>> listChronologicalForGoal(
    String goalId,
  ) async {
    final rows = await _db.query(
      GoalsDatabase.transactionsTable,
      where: 'goal_id = ?',
      whereArgs: <Object>[goalId],
      orderBy: 'created_at_ms ASC, rowid ASC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  @override
  Future<TransactionCommitResult> recordTransaction({
    required String goalId,
    required TransactionKindDto kind,
    required String rawAmount,
    required CurrencyDto requestedCurrency,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) async {
    final normalizedKey = idempotencyKey.trim();
    if (normalizedKey.isEmpty) {
      throw ArgumentError.value(
        idempotencyKey,
        'idempotencyKey',
        'Ключ идемпотентности не может быть пустым.',
      );
    }

    return _db.transaction((Transaction txn) async {
      // 1. Idempotency deduplication check before mutating anything.
      final duplicate = await _findByIdempotencyKeyInTxn(txn, normalizedKey);
      if (duplicate != null) {
        return _buildDuplicateResultInTxn(
          txn: txn,
          existingTransaction: duplicate,
          engine: engine,
        );
      }

      // 2. Load owning goal.
      final goal = await _loadGoalInTxn(txn, goalId);
      if (goal == null) {
        throw StateError('Цель с идентификатором "$goalId" не найдена.');
      }

      // 3. Load chronological ledger and replay authoritative current state via Rust.
      final existingTransactions = await _loadChronologicalInTxn(txn, goal.id);
      final existingEntries = _toLedgerEntries(existingTransactions);
      final currentProgress = engine.replayGoalLedger(
        goalId: goal.id,
        targetMinor: goal.targetMinor,
        goalCurrency: goal.currency,
        entries: existingEntries,
      );

      // 4. Validate the candidate transaction via Rust.
      final validated = engine.validateTransaction(
        rawAmount: rawAmount,
        kind: kind,
        goalCurrency: goal.currency,
        requestedCurrency: requestedCurrency,
        currentSavedMinor: currentProgress.savedMinor,
        targetMinor: goal.targetMinor,
        rawNote: rawNote,
      );

      // 5. Build new append-only ledger entry and replay full history via Rust.
      final committedAt = DateTime.fromMillisecondsSinceEpoch(
        (timestamp ?? DateTime.now()).millisecondsSinceEpoch,
        isUtc: true,
      );
      final newTransaction = SavingsTransaction(
        id: SavingsGoal.generateId(),
        goalId: goal.id,
        kind: validated.kind,
        amountMinor: validated.amountMinor,
        currency: validated.currency,
        note: validated.normalizedNote,
        createdAt: committedAt,
        idempotencyKey: normalizedKey,
      );

      final finalProgress = engine.replayGoalLedger(
        goalId: goal.id,
        targetMinor: goal.targetMinor,
        goalCurrency: goal.currency,
        entries: <LedgerEntryDto>[
          ...existingEntries,
          newTransaction.toLedgerEntryDto(),
        ],
      );

      // 6. Atomically insert ledger row and sync goals.saved_minor projection.
      await txn.insert(
        GoalsDatabase.transactionsTable,
        _toRow(newTransaction),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );

      await txn.update(
        GoalsDatabase.goalsTable,
        <String, Object?>{
          'saved_minor': finalProgress.savedMinor,
          'updated_at_ms': committedAt.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: <Object>[goal.id],
      );

      final updatedGoal = goal.copyWith(
        savedMinor: finalProgress.savedMinor,
        updatedAt: committedAt,
      );

      return TransactionCommitResult(
        transaction: newTransaction,
        updatedGoal: updatedGoal,
        progress: finalProgress,
        wasDuplicate: false,
      );
    });
  }

  @override
  Future<TransactionCommitResult> reverseTransaction({
    required String goalId,
    required String targetTransactionId,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) async {
    final normalizedKey = idempotencyKey.trim();
    if (normalizedKey.isEmpty) {
      throw ArgumentError.value(
        idempotencyKey,
        'idempotencyKey',
        'Ключ идемпотентности не может быть пустым.',
      );
    }

    return _db.transaction((Transaction txn) async {
      // 1. Idempotency deduplication check.
      final duplicate = await _findByIdempotencyKeyInTxn(txn, normalizedKey);
      if (duplicate != null) {
        return _buildDuplicateResultInTxn(
          txn: txn,
          existingTransaction: duplicate,
          engine: engine,
        );
      }

      // 2. Load owning goal and chronological ledger.
      final goal = await _loadGoalInTxn(txn, goalId);
      if (goal == null) {
        throw StateError('Цель с идентификатором "$goalId" не найдена.');
      }

      final existingTransactions = await _loadChronologicalInTxn(txn, goal.id);
      final existingEntries = _toLedgerEntries(existingTransactions);

      // 3. Plan reversal via Rust (enforces target existence, single reversal,
      //    non-reversal target, and sufficient balance).
      final plan = engine.planTransactionReversal(
        goalId: goal.id,
        targetMinor: goal.targetMinor,
        goalCurrency: goal.currency,
        entries: existingEntries,
        targetTransactionId: targetTransactionId,
      );

      // 4. Validate optional note via Rust (or use default reversal note).
      final String effectiveNote;
      if (rawNote == null || rawNote.trim().isEmpty) {
        effectiveNote = defaultReversalNote;
      } else {
        final currentProgress = engine.replayGoalLedger(
          goalId: goal.id,
          targetMinor: goal.targetMinor,
          goalCurrency: goal.currency,
          entries: existingEntries,
        );
        final noteCheck = engine.validateTransaction(
          rawAmount: MoneyFormatter.formatNumberOnly(
            plan.amountMinor,
            plan.currency,
          ),
          kind: plan.reversalKind,
          goalCurrency: goal.currency,
          requestedCurrency: plan.currency,
          currentSavedMinor: currentProgress.savedMinor,
          targetMinor: goal.targetMinor,
          rawNote: rawNote,
        );
        effectiveNote = noteCheck.normalizedNote ?? defaultReversalNote;
      }

      // 5. Build compensating entry and replay full ledger via Rust.
      final committedAt = DateTime.fromMillisecondsSinceEpoch(
        (timestamp ?? DateTime.now()).millisecondsSinceEpoch,
        isUtc: true,
      );
      final reversalTransaction = SavingsTransaction(
        id: SavingsGoal.generateId(),
        goalId: goal.id,
        kind: plan.reversalKind,
        amountMinor: plan.amountMinor,
        currency: plan.currency,
        note: effectiveNote,
        createdAt: committedAt,
        reversedTransactionId: plan.targetTransactionId,
        idempotencyKey: normalizedKey,
      );

      final finalProgress = engine.replayGoalLedger(
        goalId: goal.id,
        targetMinor: goal.targetMinor,
        goalCurrency: goal.currency,
        entries: <LedgerEntryDto>[
          ...existingEntries,
          reversalTransaction.toLedgerEntryDto(),
        ],
      );

      // 6. Atomically insert compensating entry and sync goals.saved_minor.
      await txn.insert(
        GoalsDatabase.transactionsTable,
        _toRow(reversalTransaction),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );

      await txn.update(
        GoalsDatabase.goalsTable,
        <String, Object?>{
          'saved_minor': finalProgress.savedMinor,
          'updated_at_ms': committedAt.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: <Object>[goal.id],
      );

      final updatedGoal = goal.copyWith(
        savedMinor: finalProgress.savedMinor,
        updatedAt: committedAt,
      );

      return TransactionCommitResult(
        transaction: reversalTransaction,
        updatedGoal: updatedGoal,
        progress: finalProgress,
        wasDuplicate: false,
      );
    });
  }

  @override
  Future<void> reconcileGoalBalances(SavingsCalculationEngine engine) async {
    await _db.transaction((Transaction txn) async {
      final goalRows = await txn.query(GoalsDatabase.goalsTable);
      for (final row in goalRows) {
        final goal = SqliteGoalsRepository.goalFromRow(row);
        final ledger = await _loadChronologicalInTxn(txn, goal.id);
        final progress = engine.replayGoalLedger(
          goalId: goal.id,
          targetMinor: goal.targetMinor,
          goalCurrency: goal.currency,
          entries: _toLedgerEntries(ledger),
        );

        if (progress.savedMinor != goal.savedMinor) {
          await txn.update(
            GoalsDatabase.goalsTable,
            <String, Object?>{'saved_minor': progress.savedMinor},
            where: 'id = ?',
            whereArgs: <Object>[goal.id],
          );
        }
      }
    });
  }

  Future<SavingsGoal?> _loadGoalInTxn(Transaction txn, String goalId) async {
    final rows = await txn.query(
      GoalsDatabase.goalsTable,
      where: 'id = ?',
      whereArgs: <Object>[goalId],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    return SqliteGoalsRepository.goalFromRow(rows.first);
  }

  Future<SavingsTransaction?> _findByIdempotencyKeyInTxn(
    Transaction txn,
    String idempotencyKey,
  ) async {
    final rows = await txn.query(
      GoalsDatabase.transactionsTable,
      where: 'idempotency_key = ?',
      whereArgs: <Object>[idempotencyKey],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    return _fromRow(rows.first);
  }

  Future<List<SavingsTransaction>> _loadChronologicalInTxn(
    Transaction txn,
    String goalId,
  ) async {
    final rows = await txn.query(
      GoalsDatabase.transactionsTable,
      where: 'goal_id = ?',
      whereArgs: <Object>[goalId],
      orderBy: 'created_at_ms ASC, rowid ASC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  Future<TransactionCommitResult> _buildDuplicateResultInTxn({
    required Transaction txn,
    required SavingsTransaction existingTransaction,
    required SavingsCalculationEngine engine,
  }) async {
    final goal = await _loadGoalInTxn(txn, existingTransaction.goalId);
    if (goal == null) {
      throw StateError(
        'Цель с идентификатором "${existingTransaction.goalId}" не найдена.',
      );
    }

    final ledger = await _loadChronologicalInTxn(txn, goal.id);
    final progress = engine.replayGoalLedger(
      goalId: goal.id,
      targetMinor: goal.targetMinor,
      goalCurrency: goal.currency,
      entries: _toLedgerEntries(ledger),
    );

    return TransactionCommitResult(
      transaction: existingTransaction,
      updatedGoal: goal.copyWith(savedMinor: progress.savedMinor),
      progress: progress,
      wasDuplicate: true,
    );
  }

  static List<LedgerEntryDto> _toLedgerEntries(
    List<SavingsTransaction> transactions,
  ) {
    return transactions
        .map((SavingsTransaction tx) => tx.toLedgerEntryDto())
        .toList(growable: false);
  }

  static Map<String, Object?> _toRow(SavingsTransaction tx) {
    return <String, Object?>{
      'id': tx.id,
      'goal_id': tx.goalId,
      'kind': transactionKindToDbCode(tx.kind),
      'amount_minor': tx.amountMinor,
      'currency': currencyDtoToDbCode(tx.currency),
      'note': tx.note,
      'created_at_ms': tx.createdAt.millisecondsSinceEpoch,
      'reversed_transaction_id': tx.reversedTransactionId,
      'idempotency_key': tx.idempotencyKey,
    };
  }

  static SavingsTransaction _fromRow(Map<String, Object?> row) {
    return SavingsTransaction(
      id: row['id'] as String,
      goalId: row['goal_id'] as String,
      kind: transactionKindFromDbCode(row['kind'] as String),
      amountMinor: (row['amount_minor'] as num).toInt(),
      currency: currencyDtoFromDbCode(row['currency'] as String),
      note: row['note'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (row['created_at_ms'] as num).toInt(),
        isUtc: true,
      ),
      reversedTransactionId: row['reversed_transaction_id'] as String?,
      idempotencyKey: row['idempotency_key'] as String?,
    );
  }
}
