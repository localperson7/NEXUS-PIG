import 'package:nexus_pig/src/rust/api/planner.dart';

/// Platform-neutral contract for savings plan calculation and progress evaluation.
abstract interface class SavingsPlannerEngine {
  PlannerRecommendationDto calculatePlan(PlannerInputDto input);

  PlannerProgressDto evaluatePlan(PlannerProgressInputDto input);
}

/// Native Rust FFI implementation backed by `rust/src/engine/planner.rs`.
class RustSavingsPlannerEngine implements SavingsPlannerEngine {
  const RustSavingsPlannerEngine();

  @override
  PlannerRecommendationDto calculatePlan(PlannerInputDto input) =>
      calculateSavingsPlanApi(input: input);

  @override
  PlannerProgressDto evaluatePlan(PlannerProgressInputDto input) =>
      evaluateSavingsPlanApi(input: input);
}
