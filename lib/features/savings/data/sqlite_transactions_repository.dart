import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/features/savings/domain/transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show CurrencyDto, GoalProgressDto, LedgerEntryDto, TransactionKindDto;
import 'package:sqflite/sqflite.dart';

/// Transactional SQLite implementation of [TransactionsRepository].
///
/// Enforces append-only ledger invariants inside SQLite transactions while
/// delegating every validation, cross-currency conversion, ledger replay, and
/// reversal plan to Rust ([SavingsCalculationEngine]).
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
    final normalizedKey = _requireIdempotencyKey(idempotencyKey);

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
      final committedAt = await _monotonicCommitTimeInTxn(
        txn,
        goal.id,
        timestamp ?? DateTime.now(),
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
        previousProgress: currentProgress,
        wasDuplicate: false,
      );
    });
  }

  @override
  Future<TransactionCommitResult> recordCrossCurrencyDeposit({
    required String goalId,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required ExchangeRateSnapshot rateSnapshot,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) => recordCrossCurrencyTransaction(
    kind: TransactionKindDto.deposit,
    goalId: goalId,
    rawAmount: rawAmount,
    originalCurrency: originalCurrency,
    rateSnapshot: rateSnapshot,
    rawNote: rawNote,
    idempotencyKey: idempotencyKey,
    engine: engine,
    timestamp: timestamp,
  );

  @override
  Future<TransactionCommitResult> recordCrossCurrencyTransaction({
    required TransactionKindDto kind,
    required String goalId,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required ExchangeRateSnapshot rateSnapshot,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) async {
    final normalizedKey = _requireIdempotencyKey(idempotencyKey);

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

      // 2. Load owning goal and ensure snapshot pair matches.
      final goal = await _loadGoalInTxn(txn, goalId);
      if (goal == null) {
        throw StateError('Цель с идентификатором "$goalId" не найдена.');
      }

      if (rateSnapshot.sourceCurrency != originalCurrency ||
          rateSnapshot.targetCurrency != goal.currency) {
        throw const GoalValidationException(
          'Переданный курс не соответствует паре валют операции.',
        );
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

      // 4. Validate and convert via Rust exact rational math.
      final validated = engine.validateCrossCurrencyTransaction(
        kind: kind,
        rawAmount: rawAmount,
        originalCurrency: originalCurrency,
        goalCurrency: goal.currency,
        currentSavedMinor: currentProgress.savedMinor,
        targetMinor: goal.targetMinor,
        rateNumerator: rateSnapshot.rateNumerator,
        rateDenominator: rateSnapshot.rateDenominator,
        rawNote: rawNote,
      );

      // 5. Persist fixed converted accounting amount + original & rate snapshot.
      final committedAt = await _monotonicCommitTimeInTxn(
        txn,
        goal.id,
        timestamp ?? DateTime.now(),
      );
      final isCross = originalCurrency != goal.currency;
      final newTransaction = SavingsTransaction(
        id: SavingsGoal.generateId(),
        goalId: goal.id,
        kind: kind,
        amountMinor: validated.convertedAmountMinor,
        currency: goal.currency,
        note: validated.normalizedNote,
        createdAt: committedAt,
        idempotencyKey: normalizedKey,
        originalAmountMinor: isCross ? validated.originalAmountMinor : null,
        originalCurrency: isCross ? validated.originalCurrency : null,
        rateNumerator: isCross ? validated.rateNumerator : null,
        rateDenominator: isCross ? validated.rateDenominator : null,
        rateDisplay: isCross
            ? (rateSnapshot.rateDisplay.trim().isNotEmpty
                  ? rateSnapshot.rateDisplay
                  : validated.rateDisplay)
            : null,
        rateProvider: isCross ? rateSnapshot.providerLabel : null,
        rateEffectiveAt: isCross ? rateSnapshot.effectiveAt : null,
        rateRetrievedAt: isCross ? rateSnapshot.retrievedAt : null,
      );

      // 6. Final authoritative replay via Rust.
      final finalProgress = engine.replayGoalLedger(
        goalId: goal.id,
        targetMinor: goal.targetMinor,
        goalCurrency: goal.currency,
        entries: <LedgerEntryDto>[
          ...existingEntries,
          newTransaction.toLedgerEntryDto(),
        ],
      );

      // 7. Atomically insert ledger row and sync goals.saved_minor.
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
        previousProgress: currentProgress,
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
    final normalizedKey = _requireIdempotencyKey(idempotencyKey);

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

      // 3. Plan reversal via Rust — always reverses the exact historical
      //    recorded accounting `amountMinor`, NEVER today's exchange rate.
      final plan = engine.planTransactionReversal(
        goalId: goal.id,
        targetMinor: goal.targetMinor,
        goalCurrency: goal.currency,
        entries: existingEntries,
        targetTransactionId: targetTransactionId,
      );

      SavingsTransaction? targetTx;
      for (final tx in existingTransactions) {
        if (tx.id == plan.targetTransactionId) {
          targetTx = tx;
          break;
        }
      }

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

      // 5. Build compensating entry (carrying historical cross-currency audit
      //    reference if the reversed deposit was cross-currency) and replay.
      final committedAt = await _monotonicCommitTimeInTxn(
        txn,
        goal.id,
        timestamp ?? DateTime.now(),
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
        originalAmountMinor: targetTx?.originalAmountMinor,
        originalCurrency: targetTx?.originalCurrency,
        rateNumerator: targetTx?.rateNumerator,
        rateDenominator: targetTx?.rateDenominator,
        rateDisplay: targetTx?.rateDisplay,
        rateProvider: targetTx?.rateProvider,
        rateEffectiveAt: targetTx?.rateEffectiveAt,
        rateRetrievedAt: targetTx?.rateRetrievedAt,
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
        GoalProgressDto progress;
        try {
          progress = await _replayInTxn(txn, goal, engine);
        } on GoalValidationException {
          // Builds before Stage 07 could stamp an entry earlier than the
          // entries it follows after the device clock moved back. Insertion
          // order (rowid) is the order in which each balance was validated,
          // so restore chronological timestamps from it and replay again.
          final healed = await _healLedgerOrderInTxn(txn, goal, engine);
          if (!healed) {
            // Leave this goal's stored balance untouched instead of
            // blocking every other goal from loading.
            continue;
          }
          progress = await _replayInTxn(txn, goal, engine);
        }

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

  Future<GoalProgressDto> _replayInTxn(
    Transaction txn,
    SavingsGoal goal,
    SavingsCalculationEngine engine,
  ) async {
    final ledger = await _loadChronologicalInTxn(txn, goal.id);
    return engine.replayGoalLedger(
      goalId: goal.id,
      targetMinor: goal.targetMinor,
      goalCurrency: goal.currency,
      entries: _toLedgerEntries(ledger),
    );
  }

  /// Raises out-of-order `created_at_ms` values to the running maximum in
  /// insertion order, but only if the insertion-order ledger is itself valid.
  Future<bool> _healLedgerOrderInTxn(
    Transaction txn,
    SavingsGoal goal,
    SavingsCalculationEngine engine,
  ) async {
    final rows = await txn.query(
      GoalsDatabase.transactionsTable,
      where: 'goal_id = ?',
      whereArgs: <Object>[goal.id],
      orderBy: 'rowid ASC',
    );
    final inserted = rows.map(_fromRow).toList(growable: false);
    try {
      engine.replayGoalLedger(
        goalId: goal.id,
        targetMinor: goal.targetMinor,
        goalCurrency: goal.currency,
        entries: _toLedgerEntries(inserted),
      );
    } on GoalValidationException {
      return false;
    }
    var runningMax = 0;
    for (final tx in inserted) {
      final ms = tx.createdAt.millisecondsSinceEpoch;
      if (ms < runningMax) {
        await txn.update(
          GoalsDatabase.transactionsTable,
          <String, Object?>{'created_at_ms': runningMax},
          where: 'id = ?',
          whereArgs: <Object>[tx.id],
        );
      } else {
        runningMax = ms;
      }
    }
    return true;
  }

  static String _requireIdempotencyKey(String idempotencyKey) {
    final normalizedKey = idempotencyKey.trim();
    if (normalizedKey.isEmpty) {
      throw ArgumentError.value(
        idempotencyKey,
        'idempotencyKey',
        'Ключ идемпотентности не может быть пустым.',
      );
    }
    return normalizedKey;
  }

  /// Returns [desired] unless it would sort before the goal's newest ledger
  /// entry (for example after the device clock was moved back). Replay,
  /// History and the planner all order by `created_at_ms, rowid`, so a new
  /// entry must never be stamped earlier than an entry that already exists,
  /// or the ledger could become impossible to replay on the next launch.
  Future<DateTime> _monotonicCommitTimeInTxn(
    Transaction txn,
    String goalId,
    DateTime desired,
  ) async {
    final rows = await txn.rawQuery(
      'SELECT MAX(created_at_ms) AS latest FROM ${GoalsDatabase.transactionsTable} '
      'WHERE goal_id = ?',
      <Object>[goalId],
    );
    final latest = rows.isEmpty
        ? null
        : (rows.first['latest'] as num?)?.toInt();
    final desiredUtc = _utcMillis(desired);
    if (latest != null && desiredUtc.millisecondsSinceEpoch < latest) {
      return DateTime.fromMillisecondsSinceEpoch(latest, isUtc: true);
    }
    return desiredUtc;
  }

  static DateTime _utcMillis(DateTime dt) =>
      DateTime.fromMillisecondsSinceEpoch(
        dt.millisecondsSinceEpoch,
        isUtc: true,
      );

  Future<SavingsGoal?> _loadGoalInTxn(Transaction txn, String goalId) =>
      SqliteGoalsRepository.readGoal(txn, goalId);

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
      'original_amount_minor': tx.originalAmountMinor,
      'original_currency': tx.originalCurrency == null
          ? null
          : currencyDtoToDbCode(tx.originalCurrency!),
      'rate_numerator': tx.rateNumerator,
      'rate_denominator': tx.rateDenominator,
      'rate_display': tx.rateDisplay,
      'rate_provider': tx.rateProvider,
      'rate_effective_at_ms': tx.rateEffectiveAt?.millisecondsSinceEpoch,
      'rate_retrieved_at_ms': tx.rateRetrievedAt?.millisecondsSinceEpoch,
    };
  }

  /// Maps a `transactions` row to the domain model (shared with History).
  static SavingsTransaction transactionFromRow(Map<String, Object?> row) =>
      _fromRow(row);

  static SavingsTransaction _fromRow(Map<String, Object?> row) {
    final rawOrigCurrency = row['original_currency'] as String?;
    final rawEffectiveMs = row['rate_effective_at_ms'] as num?;
    final rawRetrievedMs = row['rate_retrieved_at_ms'] as num?;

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
      originalAmountMinor: (row['original_amount_minor'] as num?)?.toInt(),
      originalCurrency: rawOrigCurrency == null
          ? null
          : currencyDtoFromDbCode(rawOrigCurrency),
      rateNumerator: (row['rate_numerator'] as num?)?.toInt(),
      rateDenominator: (row['rate_denominator'] as num?)?.toInt(),
      rateDisplay: row['rate_display'] as String?,
      rateProvider: row['rate_provider'] as String?,
      rateEffectiveAt: rawEffectiveMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              rawEffectiveMs.toInt(),
              isUtc: true,
            ),
      rateRetrievedAt: rawRetrievedMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              rawRetrievedMs.toInt(),
              isUtc: true,
            ),
    );
  }
}
