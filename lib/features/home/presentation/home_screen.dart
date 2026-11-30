import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/home/data/demo_savings_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/domain/savings_models.dart';
import 'package:nexus_pig/features/home/presentation/widgets/add_money_sheet.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';
import 'package:nexus_pig/features/home/presentation/widgets/featured_goal_card.dart';
import 'package:nexus_pig/features/home/presentation/widgets/home_header.dart';
import 'package:nexus_pig/features/home/presentation/widgets/piggy_bank_visualizer.dart';

/// Stage 01 Home Screen for NEXUS PIG.
///
/// Composes a single unified Savings Hero directly on the OLED-black canvas,
/// followed by a refined graphite Featured Goal section and an honest
/// local-first footer without duplicating headline numbers across cards.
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
    final horizontalPadding = screenWidth >= 390
        ? NexusSpacing.xl
        : NexusSpacing.lg;
    final piggyHeight = screenWidth < 380 ? 184.0 : 204.0;

    final summary = _dashboard.summary;
    final savedNumber = MoneyFormatter.formatNumberOnly(
      summary.totalSavedMinor,
      summary.currency,
    );
    final currencyCode = MoneyFormatter.currencyCode(summary.currency);
    final totalTargetFormatted = MoneyFormatter.formatAmount(
      summary.totalTargetMinor,
      summary.currency,
    );
    final activeGoalsLabel = MoneyFormatter.formatActiveGoalCountRu(
      summary.goalCount,
    );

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
            NexusSpacing.md,
            horizontalPadding,
            NexusSpacing.xxl,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // A. Compact Header
                  StaggeredEntrance(
                    index: 0,
                    duration: NexusMotion.pageEntrance,
                    child: HomeHeader(
                      onSettingsTap: () =>
                          _showUpcomingNotice('Настройки', 'Этап 06'),
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.xxl),

                  // B. Primary Savings Hero (directly on #0A0B0B canvas)
                  StaggeredEntrance(
                    index: 1,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            const Flexible(
                              child: Text(
                                'Всего накоплено',
                                style: NexusTypography.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: NexusSpacing.sm),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  'Демо · $currencyCode',
                                  style: NexusTypography.monoMeta,
                                  maxLines: 1,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: NexusSpacing.xs),
                        SizedBox(
                          width: double.infinity,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  savedNumber,
                                  style: NexusTypography.displayAmount,
                                  maxLines: 1,
                                ),
                                const SizedBox(width: NexusSpacing.sm),
                                Text(
                                  currencyCode,
                                  style: NexusTypography.currencyTag,
                                  maxLines: 1,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '$activeGoalsLabel · из $totalTargetFormatted',
                            style: NexusTypography.bodySmall,
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.lg),

                  // Sculptural 2.5D Piggy Bank directly on canvas
                  StaggeredEntrance(
                    index: 2,
                    child: PiggyBankVisualizer(
                      clampedProgressBps:
                          _dashboard.featuredGoal.progress.clampedProgressBps,
                      height: piggyHeight,
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.xl),

                  // Primary CTA with crisp fintech geometry (50px height, 12px radius)
                  StaggeredEntrance(
                    index: 3,
                    child: PressableScale(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: double.infinity,
                          minHeight: 50,
                        ),
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: NexusColors.ctaBackground,
                            foregroundColor: NexusColors.ctaForeground,
                            minimumSize: const Size(double.infinity, 50),
                            shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(12),
                              ),
                            ),
                            textStyle: const TextStyle(
                              fontFamily: NexusTypography.sansFamily,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                            elevation: 0,
                          ),
                          onPressed: () => showAddMoneySheet(context),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Добавить деньги'),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.xxxl),

                  // C. Featured Goal Section (non-redundant)
                  StaggeredEntrance(
                    index: 4,
                    child: FeaturedGoalCard(
                      goal: _dashboard.featuredGoal,
                      goalCount: summary.goalCount,
                      engineVersion: _dashboard.engineVersion,
                    ),
                  ),
                  const SizedBox(height: NexusSpacing.xl),

                  // D. Honest local-first footer
                  StaggeredEntrance(
                    index: 5,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Padding(
                          padding: EdgeInsets.only(top: 1),
                          child: Icon(
                            Icons.lock_outline_rounded,
                            size: 14,
                            color: NexusColors.textMuted,
                          ),
                        ),
                        const SizedBox(width: NexusSpacing.sm),
                        Expanded(
                          child: Text(
                            'Локальный виртуальный трекер · Данные хранятся только на устройстве',
                            style: NexusTypography.caption.copyWith(
                              fontSize: 12,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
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
