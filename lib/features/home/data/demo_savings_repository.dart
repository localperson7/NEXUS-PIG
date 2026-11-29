import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/domain/savings_models.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

/// Builds Stage 01 Home dashboard demo data exclusively through
/// [SavingsCalculationEngine] so every derived figure is computed by Rust.
class DemoSavingsRepository {
  const DemoSavingsRepository(this._engine);

  final SavingsCalculationEngine _engine;

  HomeDashboardData loadDashboard() {
    final featuredProgress = _engine.demoFeaturedGoalProgress();
    final summary = _engine.computePortfolioSummary(
      goals: <GoalInputDto>[
        GoalInputDto(
          targetMinor: featuredProgress.targetMinor,
          savedMinor: featuredProgress.savedMinor,
          currency: featuredProgress.currency,
        ),
      ],
      currency: featuredProgress.currency,
    );
    final version = _engine.engineVersion();

    return HomeDashboardData(
      summary: summary,
      featuredGoal: FeaturedGoalViewModel(
        title: 'Google Pixel 11 Pro',
        subtitle: 'Флагманский смартфон • Виртуальная копилка',
        targetDateLabel: 'Цель 2026',
        isDemo: true,
        progress: featuredProgress,
      ),
      engineVersion: version,
    );
  }
}
