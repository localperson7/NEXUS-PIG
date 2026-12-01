import 'package:nexus_pig/core/platform/platform_int.dart';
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

/// Immutable auditable ledger entry representing a deposit, withdrawal,
/// cross-currency deposit, or compensating reversal for a savings goal.
///
/// Entries are strictly append-only; corrections are represented by appending
/// a compensating transaction whose [reversedTransactionId] references the
/// original entry's [id].
///
/// For cross-currency deposits (Stage 04), [amountMinor] and [currency] record
/// the immutable converted accounting amount in the goal's currency, while
/// [originalAmountMinor], [originalCurrency], and the `rate*` fields preserve
/// the exact historical exchange-rate snapshot used at commit time.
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
    this.originalAmountMinor,
    this.originalCurrency,
    this.rateNumerator,
    this.rateDenominator,
    this.rateDisplay,
    this.rateProvider,
    DateTime? rateEffectiveAt,
    DateTime? rateRetrievedAt,
  }) : assert(id.isNotEmpty, 'Transaction id must not be empty'),
       assert(goalId.isNotEmpty, 'Transaction goalId must not be empty'),
       assert(amountMinor > 0, 'Transaction amountMinor must be > 0'),
       createdAt = DateTime.fromMillisecondsSinceEpoch(
         createdAt.millisecondsSinceEpoch,
         isUtc: true,
       ),
       rateEffectiveAt = rateEffectiveAt == null
           ? null
           : DateTime.fromMillisecondsSinceEpoch(
               rateEffectiveAt.millisecondsSinceEpoch,
               isUtc: true,
             ),
       rateRetrievedAt = rateRetrievedAt == null
           ? null
           : DateTime.fromMillisecondsSinceEpoch(
               rateRetrievedAt.millisecondsSinceEpoch,
               isUtc: true,
             );

  /// Stable unique transaction identifier (UUID v4).
  final String id;

  /// Identifier of the owning [SavingsGoal].
  final String goalId;

  /// Direction of funds (`deposit` or `withdrawal`).
  final TransactionKindDto kind;

  /// Positive accounting amount in the owning goal's minor units.
  final int amountMinor;

  /// Accounting currency of [amountMinor] (always matches the owning goal).
  final CurrencyDto currency;

  /// Optional normalized user note (or reversal reason).
  final String? note;

  /// UTC creation timestamp at millisecond precision.
  final DateTime createdAt;

  /// If non-null, ID of the original transaction reversed by this entry.
  final String? reversedTransactionId;

  /// Optional deduplication key preventing double-submit duplicate rows.
  final String? idempotencyKey;

  /// Original deposit amount in [originalCurrency] minor units (`null` for
  /// same-currency transactions).
  final int? originalAmountMinor;

  /// Original user-entered currency (`null` for same-currency transactions).
  final CurrencyDto? originalCurrency;

  /// Exact rational numerator locked at commit time.
  final int? rateNumerator;

  /// Exact rational denominator locked at commit time.
  final int? rateDenominator;

  /// Human-readable exchange-rate label locked at commit time.
  final String? rateDisplay;

  /// Provider label/ID locked at commit time (e.g. `"ЦБ РУз (cbu.uz)"`).
  final String? rateProvider;

  /// Official rate effective date/time locked at commit time (UTC).
  final DateTime? rateEffectiveAt;

  /// Local device retrieval timestamp of the rate locked at commit time (UTC).
  final DateTime? rateRetrievedAt;

  /// Whether this entry is an append-only compensating reversal.
  bool get isReversal => reversedTransactionId != null;

  /// Whether this entry recorded a cross-currency conversion snapshot.
  bool get isCrossCurrency =>
      originalCurrency != null &&
      originalCurrency != currency &&
      originalAmountMinor != null;

  /// Converts this domain record into the FFI DTO expected by the Rust ledger
  /// replay and reversal planning engine.
  LedgerEntryDto toLedgerEntryDto() {
    return LedgerEntryDto(
      id: id,
      goalId: goalId,
      kind: kind,
      amountMinor: toPlatformInt64(amountMinor),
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
            idempotencyKey == other.idempotencyKey &&
            originalAmountMinor == other.originalAmountMinor &&
            originalCurrency == other.originalCurrency &&
            rateNumerator == other.rateNumerator &&
            rateDenominator == other.rateDenominator &&
            rateDisplay == other.rateDisplay &&
            rateProvider == other.rateProvider &&
            rateEffectiveAt == other.rateEffectiveAt &&
            rateRetrievedAt == other.rateRetrievedAt;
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
    originalAmountMinor,
    originalCurrency,
    rateNumerator,
    rateDenominator,
    rateDisplay,
    rateProvider,
    rateEffectiveAt,
    rateRetrievedAt,
  );

  @override
  String toString() {
    return 'SavingsTransaction('
        'id: $id, '
        'goalId: $goalId, '
        'kind: $kind, '
        'amountMinor: $amountMinor, '
        'currency: $currency, '
        'originalAmountMinor: $originalAmountMinor, '
        'originalCurrency: $originalCurrency, '
        'rateDisplay: $rateDisplay, '
        'note: $note, '
        'createdAt: ${createdAt.toIso8601String()}, '
        'reversedTransactionId: $reversedTransactionId'
        ')';
  }
}
