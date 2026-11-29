import 'package:nexus_pig/src/rust/api/savings.dart';

/// Presentation-ready view model for the featured goal on the Home screen.
///
/// All monetary totals, remaining amounts, and progress percentages come from
/// [progress], computed by the Rust calculation engine.
class FeaturedGoalViewModel {
  const FeaturedGoalViewModel({
    required this.title,
    required this.subtitle,
    required this.targetDateLabel,
    required this.isDemo,
    required this.progress,
  });

  final String title;
  final String subtitle;
  final String targetDateLabel;
  final bool isDemo;
  final GoalProgressDto progress;
}

/// Complete immutable snapshot for the Stage 01 Home dashboard.
class HomeDashboardData {
  const HomeDashboardData({
    required this.summary,
    required this.featuredGoal,
    required this.engineVersion,
  });

  final PortfolioSummaryDto summary;
  final FeaturedGoalViewModel featuredGoal;
  final String engineVersion;
}
