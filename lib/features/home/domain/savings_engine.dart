import 'package:nexus_pig/src/rust/api/savings.dart' as rust_api;
import 'package:nexus_pig/src/rust/api/savings.dart'
    show CurrencyDto, GoalInputDto, GoalProgressDto, PortfolioSummaryDto;

/// Abstraction over the NEXUS PIG calculation engine (implemented by Rust FFI).
abstract class SavingsCalculationEngine {
  GoalProgressDto demoFeaturedGoalProgress();

  GoalProgressDto computeGoalProgress({
    required int savedMinor,
    required int targetMinor,
    required CurrencyDto currency,
  });

  PortfolioSummaryDto computePortfolioSummary({
    required List<GoalInputDto> goals,
    required CurrencyDto currency,
  });

  String engineVersion();
}

/// Production calculation engine delegating all savings math to Rust via FRB.
class RustSavingsEngine implements SavingsCalculationEngine {
  const RustSavingsEngine();

  @override
  GoalProgressDto demoFeaturedGoalProgress() {
    return rust_api.demoFeaturedGoalProgress();
  }

  @override
  GoalProgressDto computeGoalProgress({
    required int savedMinor,
    required int targetMinor,
    required CurrencyDto currency,
  }) {
    return rust_api.computeGoalProgress(
      savedMinor: savedMinor,
      targetMinor: targetMinor,
      currency: currency,
    );
  }

  @override
  PortfolioSummaryDto computePortfolioSummary({
    required List<GoalInputDto> goals,
    required CurrencyDto currency,
  }) {
    return rust_api.computePortfolioSummary(
      goals: goals,
      currency: currency,
    );
  }

  @override
  String engineVersion() {
    return rust_api.engineVersion();
  }
}
