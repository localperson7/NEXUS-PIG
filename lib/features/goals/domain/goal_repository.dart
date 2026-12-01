import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';

/// Persistence contract for locally stored savings goals.
///
/// Implementations must guarantee transactional integrity and maintain the
/// single-featured-goal invariant: whenever at least one goal exists, exactly
/// one goal has `isFeatured == true`.
abstract class GoalsRepository {
  /// Returns all goals ordered with the featured goal first, followed by
  /// most recently updated/created goals.
  Future<List<SavingsGoal>> listGoals();

  /// Returns the goal matching [id], or `null` if it does not exist.
  Future<SavingsGoal?> getGoalById(String id);

  /// Persists a new [goal] inside a transaction.
  ///
  /// If [goal.isFeatured] is `true` or this is the first stored goal, it is
  /// saved as the sole featured goal.
  Future<SavingsGoal> createGoal(SavingsGoal goal);

  /// Updates an existing [goal] inside a transaction while preserving the
  /// single-featured-goal invariant.
  Future<SavingsGoal> updateGoal(SavingsGoal goal);

  /// Deletes the goal with [id] inside a transaction.
  ///
  /// If the deleted goal was featured and unfinished goals remain, the
  /// highest-priority remaining unfinished goal is promoted automatically.
  Future<void> deleteGoal(String id, {DateTime? today});

  /// Atomically marks the unfinished goal with [id] as the sole featured goal.
  Future<void> setFeaturedGoal(String id);

  /// Atomically reconciles the persisted `is_featured` selection so that:
  /// - an existing active (`savedMinor < targetMinor`) featured goal is kept,
  /// - if the featured goal is completed or missing, the highest-progress
  ///   active goal is promoted deterministically,
  /// - if all goals are completed, no goal remains marked featured.
  ///
  /// When [holdFeaturedGoalId] is provided and exists, it is retained until
  /// the celebration lifecycle releases the hold.
  Future<String?> reconcileFeaturedGoal({
    required DateTime today,
    String? holdFeaturedGoalId,
  });

  /// Counts how many goals currently reference [managedImageRef].
  Future<int> countImageReferences(String managedImageRef);

  /// Releases underlying database resources.
  Future<void> close();
}

/// Persistence with atomic support for a goal and its optional private letter.
abstract interface class FutureMeGoalsRepository implements GoalsRepository {
  Future<SavingsGoal> createGoalWithLetter(SavingsGoal goal, FutureMeEdit edit);
  Future<SavingsGoal> updateGoalWithLetter(SavingsGoal goal, FutureMeEdit edit);
  Future<FutureMeLetter?> readLetterForEditing(String goalId);
  Future<FutureMeLetter?> revealLetter(String goalId, DateTime now);
}
