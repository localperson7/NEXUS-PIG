import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show CurrencyDto, TransactionKindDto;

/// Which ledger rows the History Studio shows.
///
/// Deposits and withdrawals are the original operations. Corrections are the
/// compensating rows and the operations they cancelled, which stay visible.
enum HistoryKindFilter { all, deposits, withdrawals, corrections }

/// Read-only query over the ledger. Applying a filter never changes a row.
class HistoryFilter {
  const HistoryFilter({
    this.kind = HistoryKindFilter.all,
    this.goalId,
    this.from,
    this.to,
    this.query = '',
  });

  final HistoryKindFilter kind;
  final String? goalId;

  /// First local calendar day included.
  final DateTime? from;

  /// Last local calendar day included.
  final DateTime? to;

  /// Case-insensitive text matched against the note and the goal name.
  final String query;

  bool get hasDateRange => from != null || to != null;

  bool get isDefault =>
      kind == HistoryKindFilter.all &&
      goalId == null &&
      !hasDateRange &&
      query.trim().isEmpty;

  HistoryFilter copyWith({
    HistoryKindFilter? kind,
    String? goalId,
    bool clearGoal = false,
    DateTime? from,
    DateTime? to,
    bool clearDates = false,
    String? query,
  }) => HistoryFilter(
    kind: kind ?? this.kind,
    goalId: clearGoal ? null : goalId ?? this.goalId,
    from: clearDates ? null : from ?? this.from,
    to: clearDates ? null : to ?? this.to,
    query: query ?? this.query,
  );

  @override
  bool operator ==(Object other) =>
      other is HistoryFilter &&
      other.kind == kind &&
      other.goalId == goalId &&
      other.from == from &&
      other.to == to &&
      other.query == query;

  @override
  int get hashCode => Object.hash(kind, goalId, from, to, query);
}

/// A ledger row together with its goal and reversal status.
class HistoryEntry {
  const HistoryEntry({
    required this.transaction,
    required this.goalName,
    required this.goalCurrency,
    this.reversedById,
  });

  final SavingsTransaction transaction;
  final String goalName;
  final CurrencyDto goalCurrency;

  /// The correction that cancelled this row, when there is one.
  final String? reversedById;

  bool get isReversal => transaction.reversedTransactionId != null;
  bool get isReversed => reversedById != null;
  bool get isDeposit => transaction.kind == TransactionKindDto.deposit;

  /// An original operation that has not been cancelled yet.
  bool get canBeReversed => !isReversal && !isReversed;

  String get typeLabel {
    if (isReversal) {
      return isDeposit ? 'Отмена снятия' : 'Отмена пополнения';
    }
    return isDeposit ? 'Пополнение' : 'Снятие';
  }
}

/// Keyset position in newest-first order: `(created_at_ms, rowid)`.
class HistoryCursor {
  const HistoryCursor(this.createdAtMs, this.rowId);

  final int createdAtMs;
  final int rowId;
}

class HistoryPage {
  const HistoryPage({
    required this.entries,
    required this.nextCursor,
    required this.hasMore,
  });

  final List<HistoryEntry> entries;
  final HistoryCursor? nextCursor;
  final bool hasMore;
}
