import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/features/home/data/demo_savings_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/domain/savings_models.dart';
import 'package:nexus_pig/features/home/presentation/widgets/add_money_sheet.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';
import 'package:nexus_pig/features/home/presentation/widgets/featured_goal_card.dart';
import 'package:nexus_pig/features/home/presentation/widgets/home_header.dart';
import 'package:nexus_pig/features/home/presentation/widgets/savings_summary_card.dart';

/// Stage 01 Home Screen for NEXUS PIG.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.engine});

  final SavingsCalculationEngine engine;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late HomeDashboardData _dashboard;

  @override
  void initState() {
    super.initState();
    _dashboard = DemoSavingsRepository(widget.engine).loadDashboard();
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engine != widget.engine) {
      _dashboard = DemoSavingsRepository(widget.engine).loadDashboard();
    }
  }

  void _showUpcomingNotice(String sectionName, String stageLabel) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Раздел «$sectionName» запланирован на $stageLabel.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final horizontalPadding = screenWidth >= 412
        ? NexusSpacing.xl
        : NexusSpacing.lg;

    return Scaffold(
      backgroundColor: NexusColors.background,
      bottomNavigationBar: NexusBottomNavBar(
        onUpcomingTap: _showUpcomingNotice,
      ),
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            NexusSpacing.lg,
            horizontalPadding,
            NexusSpacing.xxl,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  StaggeredEntrance(
                    index: 0,
                    duration: NexusMotion.pageEntrance,
                    child: HomeHeader(
                      onSettingsTap: () =>
                          _showUpcomingNotice('Настройки', 'Этап 06'),
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.xl),
                  StaggeredEntrance(
                    index: 1,
                    child: SavingsSummaryCard(
                      summary: _dashboard.summary,
                      engineVersion: _dashboard.engineVersion,
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.lg),
                  StaggeredEntrance(
                    index: 2,
                    child: FeaturedGoalCard(goal: _dashboard.featuredGoal),
                  ),
                  const SizedBox(height: NexusSpacing.xl),
                  StaggeredEntrance(
                    index: 3,
                    child: PressableScale(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: double.infinity,
                          minHeight: 56,
                        ),
                        child: FilledButton.icon(
                          onPressed: () => showAddMoneySheet(context),
                          icon: const Icon(Icons.add_rounded, size: 22),
                          label: const Text('Добавить деньги'),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
