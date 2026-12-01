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
  /// If the deleted goal was featured and other goals remain, the most
  /// recently updated remaining goal is automatically promoted to featured.
  Future<void> deleteGoal(String id);

  /// Atomically marks the goal with [id] as the sole featured goal.
  Future<void> setFeaturedGoal(String id);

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
