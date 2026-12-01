import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';

/// Platform-neutral contract for persisting and loading savings plan revisions.
abstract class SavingsPlanRepository {
  Future<SavingsPlanContext> load(String goalId);

  Future<List<SavedSavingsPlan>> history(String goalId);

  Future<SavedSavingsPlan> save({
    required SavingsPlanContext expected,
    required DateTime now,
    required DateTime startDate,
    required DateTime deadline,
    required PlannerFrequencyDto frequency,
    required int originalRegularMinor,
    required bool updateGoalDeadline,
  });
}
