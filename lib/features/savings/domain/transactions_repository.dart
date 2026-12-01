import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show CurrencyDto, GoalProgressDto, TransactionKindDto;

/// Atomic outcome returned after recording or reversing a savings transaction.
class TransactionCommitResult {
  const TransactionCommitResult({
    required this.transaction,
    required this.updatedGoal,
    required this.progress,
    required this.wasDuplicate,
    this.previousProgress,
  });

  /// Persisted (or previously deduplicated) ledger entry.
  final SavingsTransaction transaction;

  /// Goal snapshot whose `savedMinor` reflects the authoritative Rust replay.
  final SavingsGoal updatedGoal;

  /// Authoritative Rust-computed progress snapshot for [updatedGoal].
  final GoalProgressDto progress;

  /// `true` when [idempotencyKey] matched an already-committed entry and no
  /// duplicate write occurred.
  final bool wasDuplicate;

  /// Rust replay from before the write, under the same SQLite transaction.
  final GoalProgressDto? previousProgress;

  /// This transaction ID identifies the one live completion event.
  bool get reachedGoal =>
      !wasDuplicate &&
      transaction.kind == TransactionKindDto.deposit &&
      transaction.reversedTransactionId == null &&
      previousProgress?.isCompleted == false &&
      progress.isCompleted;
}

/// Persistence contract for the append-only, auditable savings transaction
/// ledger.
abstract class TransactionsRepository {
  /// Returns the most recent transactions for [goalId], ordered newest first
  /// (`created_at_ms DESC, rowid DESC`).
  Future<List<SavingsTransaction>> listRecentForGoal(
    String goalId, {
    int limit = 20,
  });

  /// Returns the full transaction history for [goalId] in chronological
  /// (oldest-first) replay order (`created_at_ms ASC, rowid ASC`).
  Future<List<SavingsTransaction>> listChronologicalForGoal(String goalId);

  /// Atomically validates via Rust, appends a same-currency deposit or
  /// withdrawal to the ledger, and updates the goal's `saved_minor` projection.
  ///
  /// Repeated calls with the same [idempotencyKey] return
  /// `wasDuplicate: true` without writing duplicate rows or double-counting.
  Future<TransactionCommitResult> recordTransaction({
    required String goalId,
    required TransactionKindDto kind,
    required String rawAmount,
    required CurrencyDto requestedCurrency,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  });

  /// Atomically validates and converts a cross-currency deposit via Rust using
  /// the locked [rateSnapshot], appends the immutable converted accounting
  /// amount plus original/rate audit metadata to the ledger, and updates
  /// `goals.saved_minor`.
  ///
  /// Repeated calls with the same [idempotencyKey] return `wasDuplicate: true`.
  Future<TransactionCommitResult> recordCrossCurrencyDeposit({
    required String goalId,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required ExchangeRateSnapshot rateSnapshot,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  });

  /// Atomically validates and converts a deposit or withdrawal entered in
  /// [originalCurrency] via Rust using the locked [rateSnapshot]. Persists the
  /// converted accounting amount, the original amount and currency, and the
  /// exact rate snapshot. Withdrawals above the balance are rejected inside the
  /// same transaction.
  ///
  /// Repeated calls with the same [idempotencyKey] return `wasDuplicate: true`.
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
  });

  /// Atomically plans via Rust and appends a compensating reversal entry for
  /// [targetTransactionId], updating the goal's `saved_minor` projection.
  ///
  /// Always reverses the exact historical recorded accounting amount — never
  /// revalued against today's exchange rate. Never deletes or mutates existing
  /// ledger rows.
  Future<TransactionCommitResult> reverseTransaction({
    required String goalId,
    required String targetTransactionId,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  });

  /// Replays the chronological ledger via Rust for every stored goal and
  /// synchronizes `goals.saved_minor` if the projection drifted.
  ///
  /// Never discards user goals or transactions.
  Future<void> reconcileGoalBalances(SavingsCalculationEngine engine);
}
