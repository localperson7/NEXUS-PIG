import 'package:nexus_pig/features/goals/domain/goal_entity.dart';

/// Deterministic lifecycle rules for goal completion and automatic featured
/// goal selection.
///
/// All completion checks and progress-ratio comparisons use exact integer /
/// [BigInt] arithmetic in each goal's native accounting currency — never
/// floating-point numbers, rounded display percentages, or display exchange
/// rates.
abstract final class GoalLifecycle {
  /// Returns `true` when [goal] has reached or exceeded its target in its
  /// native accounting currency (`savedMinor >= targetMinor`).
  static bool isCompleted(SavingsGoal goal) =>
      goal.savedMinor >= goal.targetMinor;

  /// Returns `true` when [goal] is still unfinished (`savedMinor < targetMinor`).
  static bool isActive(SavingsGoal goal) => goal.savedMinor < goal.targetMinor;

  /// Filters [goals] to unfinished goals, preserving input order.
  static List<SavingsGoal> activeGoals(Iterable<SavingsGoal> goals) {
    return goals.where(isActive).toList(growable: false);
  }

  /// Filters [goals] to completed goals (`savedMinor >= targetMinor`),
  /// preserving input order.
  static List<SavingsGoal> completedGoals(Iterable<SavingsGoal> goals) {
    return goals.where(isCompleted).toList(growable: false);
  }

  /// Compares two unfinished goals [a] and [b] for automatic featured-goal
  /// priority (negative means [a] should be preferred over [b]).
  ///
  /// Ranking order:
  /// 1. Highest exact completion ratio (`savedMinor / targetMinor`), compared
  ///    via overflow-safe [BigInt] cross-multiplication:
  ///    `a.savedMinor * b.targetMinor` vs `b.savedMinor * a.targetMinor`.
  /// 2. Earliest valid upcoming deadline (`deadline != null && deadline >= today`).
  ///    Goals with a valid upcoming deadline rank ahead of goals without one
  ///    (or with an already-passed deadline); goals without deadlines remain
  ///    fully eligible.
  /// 3. Earlier creation timestamp (`createdAt`).
  /// 4. Stable lexicographical goal identifier (`id`).
  static int compareActiveGoalsForFeatured(
    SavingsGoal a,
    SavingsGoal b, {
    required DateTime today,
  }) {
    // 1. Exact rational ratio comparison via BigInt cross-multiplication.
    final lhs = BigInt.from(a.savedMinor) * BigInt.from(b.targetMinor);
    final rhs = BigInt.from(b.savedMinor) * BigInt.from(a.targetMinor);
    if (lhs != rhs) {
      return rhs.compareTo(lhs);
    }

    // 2. Earliest valid upcoming deadline (>= today).
    final normalizedToday = SavingsGoal.normalizeDateOnly(today);
    final aUpcoming = _validUpcomingDeadline(a.deadline, normalizedToday);
    final bUpcoming = _validUpcomingDeadline(b.deadline, normalizedToday);
    if (aUpcoming != null && bUpcoming == null) {
      return -1;
    }
    if (aUpcoming == null && bUpcoming != null) {
      return 1;
    }
    if (aUpcoming != null && bUpcoming != null) {
      final deadlineCmp = aUpcoming.compareTo(bUpcoming);
      if (deadlineCmp != 0) {
        return deadlineCmp;
      }
    }

    // 3. Earlier creation time.
    final createdCmp = a.createdAt.compareTo(b.createdAt);
    if (createdCmp != 0) {
      return createdCmp;
    }

    // 4. Stable goal identifier.
    return a.id.compareTo(b.id);
  }

  /// Selects the single best unfinished goal to feature automatically, or
  /// `null` if no unfinished goals exist.
  static SavingsGoal? selectBestActiveGoal(
    Iterable<SavingsGoal> goals, {
    required DateTime today,
  }) {
    SavingsGoal? best;
    for (final goal in goals) {
      if (!isActive(goal)) {
        continue;
      }
      if (best == null ||
          compareActiveGoalsForFeatured(goal, best, today: today) < 0) {
        best = goal;
      }
    }
    return best;
  }

  /// Resolves which goal ID should be marked `isFeatured` across [goals].
  ///
  /// - If [holdFeaturedGoalId] matches an existing goal (e.g., while Goal
  ///   Celebration is still presented for a newly completed goal), that goal
  ///   remains featured until the hold is released.
  /// - Otherwise, if an unfinished goal is already marked `isFeatured`, that
  ///   manual/current active selection is preserved.
  /// - Otherwise, the highest-ranked unfinished goal from
  ///   [selectBestActiveGoal] is selected (or `null` when all goals are
  ///   completed or the list is empty).
  static String? resolveFeaturedGoalId(
    Iterable<SavingsGoal> goals, {
    required DateTime today,
    String? holdFeaturedGoalId,
  }) {
    if (holdFeaturedGoalId != null) {
      for (final goal in goals) {
        if (goal.id == holdFeaturedGoalId) {
          return goal.id;
        }
      }
    }

    for (final goal in goals) {
      if (goal.isFeatured && isActive(goal)) {
        return goal.id;
      }
    }

    return selectBestActiveGoal(goals, today: today)?.id;
  }

  static DateTime? _validUpcomingDeadline(
    DateTime? deadline,
    DateTime normalizedToday,
  ) {
    if (deadline == null) {
      return null;
    }
    final normalized = SavingsGoal.normalizeDateOnly(deadline);
    return normalized.isBefore(normalizedToday) ? null : normalized;
  }
}
