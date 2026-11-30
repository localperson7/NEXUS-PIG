import 'package:nexus_pig/src/rust/api/savings.dart'
    show CurrencyDto, LedgerEntryDto, TransactionKindDto;

/// Converts [TransactionKindDto] into its canonical database code.
String transactionKindToDbCode(TransactionKindDto kind) {
  switch (kind) {
    case TransactionKindDto.deposit:
      return 'deposit';
    case TransactionKindDto.withdrawal:
      return 'withdrawal';
  }
}

/// Parses a database transaction kind string into [TransactionKindDto].
TransactionKindDto transactionKindFromDbCode(String code) {
  switch (code) {
    case 'deposit':
      return TransactionKindDto.deposit;
    case 'withdrawal':
      return TransactionKindDto.withdrawal;
    default:
      throw FormatException(
        'Неподдерживаемый тип операции в базе данных: "$code".',
      );
  }
}

/// Immutable auditable ledger entry representing a deposit, withdrawal, or
/// compensating reversal for a savings goal.
///
/// Entries are strictly append-only; corrections are represented by appending
/// a compensating transaction whose [reversedTransactionId] references the
/// original entry's [id].
class SavingsTransaction {
  SavingsTransaction({
    required this.id,
    required this.goalId,
    required this.kind,
    required this.amountMinor,
    required this.currency,
    this.note,
    required DateTime createdAt,
    this.reversedTransactionId,
    this.idempotencyKey,
  }) : assert(id.isNotEmpty, 'Transaction id must not be empty'),
       assert(goalId.isNotEmpty, 'Transaction goalId must not be empty'),
       assert(amountMinor > 0, 'Transaction amountMinor must be > 0'),
       createdAt = DateTime.fromMillisecondsSinceEpoch(
         createdAt.millisecondsSinceEpoch,
         isUtc: true,
       );

  /// Stable unique transaction identifier (UUID v4).
  final String id;

  /// Identifier of the owning [SavingsGoal].
  final String goalId;

  /// Direction of funds (`deposit` or `withdrawal`).
  final TransactionKindDto kind;

  /// Positive amount in integer minor units.
  final int amountMinor;

  /// Currency of [amountMinor] (must match the owning goal's currency).
  final CurrencyDto currency;

  /// Optional normalized user note (or reversal reason).
  final String? note;

  /// UTC creation timestamp at millisecond precision.
  final DateTime createdAt;

  /// If non-null, ID of the original transaction reversed by this entry.
  final String? reversedTransactionId;

  /// Optional deduplication key preventing double-submit duplicate rows.
  final String? idempotencyKey;

  /// Whether this entry is an append-only compensating reversal.
  bool get isReversal => reversedTransactionId != null;

  /// Converts this domain record into the FFI DTO expected by the Rust ledger
  /// replay and reversal planning engine.
  LedgerEntryDto toLedgerEntryDto() {
    return LedgerEntryDto(
      id: id,
      goalId: goalId,
      kind: kind,
      amountMinor: amountMinor,
      currency: currency,
      reversedTransactionId: reversedTransactionId,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SavingsTransaction &&
            runtimeType == other.runtimeType &&
            id == other.id &&
            goalId == other.goalId &&
            kind == other.kind &&
            amountMinor == other.amountMinor &&
            currency == other.currency &&
            note == other.note &&
            createdAt == other.createdAt &&
            reversedTransactionId == other.reversedTransactionId &&
            idempotencyKey == other.idempotencyKey;
  }

  @override
  int get hashCode => Object.hash(
    id,
    goalId,
    kind,
    amountMinor,
    currency,
    note,
    createdAt,
    reversedTransactionId,
    idempotencyKey,
  );

  @override
  String toString() {
    return 'SavingsTransaction('
        'id: $id, '
        'goalId: $goalId, '
        'kind: $kind, '
        'amountMinor: $amountMinor, '
        'currency: $currency, '
        'note: $note, '
        'createdAt: ${createdAt.toIso8601String()}, '
        'reversedTransactionId: $reversedTransactionId'
        ')';
  }
}
