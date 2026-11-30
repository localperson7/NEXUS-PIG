import 'package:nexus_pig/src/rust/api/planner.dart' show PlannerFrequencyDto;
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Converts a calendar date to the planner engine's YYYYMMDD representation.
///
/// The caller supplies local calendar dates or UTC date-only values. No instant
/// conversion occurs here, so the selected calendar day remains unchanged.
int plannerDateCode(DateTime date) =>
    date.year * 10000 + date.month * 100 + date.day;

/// Decodes a calendar date returned by the Rust planner as UTC date-only.
DateTime plannerDateFromCode(int code) =>
    DateTime.utc(code ~/ 10000, (code ~/ 100) % 100, code % 100);

/// An immutable revision of the plan a user explicitly accepted.
class SavedSavingsPlan {
  const SavedSavingsPlan({
    required this.id,
    required this.goalId,
    required this.revision,
    required this.createdAt,
    required this.baselineDate,
    required this.baselineTargetMinor,
    required this.baselineSavedMinor,
    required this.currency,
    required this.startDate,
    required this.deadline,
    required this.frequency,
    required this.originalRegularMinor,
    required this.followsGoalDeadline,
  });

  final String id;
  final String goalId;
  final int revision;
  final DateTime createdAt;
  final DateTime baselineDate;
  final int baselineTargetMinor;
  final int baselineSavedMinor;
  final CurrencyDto currency;
  final DateTime startDate;
  final DateTime deadline;
  final PlannerFrequencyDto frequency;
  final int originalRegularMinor;
  final bool followsGoalDeadline;
}

/// A real ledger change in the goal's accounting currency.
///
/// Withdrawals and compensating entries already carry their signed effects.
/// [createdAt] is the recorded UTC instant.
class SavingsPlanLedgerEvent {
  const SavingsPlanLedgerEvent({
    required this.createdAt,
    required this.deltaMinor,
  });

  final DateTime createdAt;
  final int deltaMinor;
}

/// A coherent snapshot of a goal, its latest plan, and its ledger.
class SavingsPlanContext {
  const SavingsPlanContext({
    required this.goalId,
    required this.goalName,
    required this.targetMinor,
    required this.savedMinor,
    required this.currency,
    required this.goalDeadline,
    required this.plan,
    required this.transactions,
    required this.latestTransactionId,
  });

  final String goalId;
  final String goalName;
  final int targetMinor;
  final int savedMinor;
  final CurrencyDto currency;
  final DateTime? goalDeadline;
  final SavedSavingsPlan? plan;
  final List<SavingsPlanLedgerEvent> transactions;

  /// Stable ledger position used to detect a stale save preview.
  final String? latestTransactionId;
}

/// The goal, ledger, plan, or recommendation changed after the preview.
class SavingsPlanConflictException implements Exception {
  const SavingsPlanConflictException();
}

/// The selected goal was deleted or does not exist.
class SavingsPlanGoalNotFoundException implements Exception {
  const SavingsPlanGoalNotFoundException();
}
