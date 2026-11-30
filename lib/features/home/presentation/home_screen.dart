import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/data/demo_savings_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_models.dart';
import 'package:nexus_pig/features/home/presentation/widgets/add_money_sheet.dart';
import 'package:nexus_pig/features/home/presentation/widgets/featured_goal_card.dart';
import 'package:nexus_pig/features/home/presentation/widgets/home_header.dart';
import 'package:nexus_pig/features/home/presentation/widgets/piggy_bank_visualizer.dart';

/// Stage 02 Home Screen backed by local-first [GoalsController] and Rust math.
///
/// Renders:
/// - Empty State (0 goals, demo preview off)
/// - Explicit isolated Demo Preview (0 goals, demo preview on)
/// - Real Savings Hero + Featured Goal card (1+ persisted user goals)
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    required this.imagePicker,
    required this.onSettingsTap,
    required this.onOpenGoalsTab,
    required this.onShowMessage,
  });

  final GoalsController controller;
  final GoalImagePicker imagePicker;
  final VoidCallback onSettingsTap;
  final VoidCallback onOpenGoalsTab;
  final ValueChanged<String> onShowMessage;

  Future<void> _openGoalStudio(
    BuildContext context, {
    SavingsGoal? existingGoal,
  }) async {
    final result = await Navigator.of(context).push<GoalStudioResult>(
      NexusMotion.slideUpRoute<GoalStudioResult>(
        (_) => GoalStudioScreen(
          controller: controller,
          imagePicker: imagePicker,
          existingGoal: existingGoal,
        ),
      ),
    );
    if (result == null) return;
    if (result.wasDeleted) {
      onShowMessage('Цель удалена.');
    } else if (result.wasCreated && result.savedGoal != null) {
      onShowMessage('Цель «${result.savedGoal!.name}» создана.');
    } else if (result.savedGoal != null) {
      onShowMessage('Изменения сохранены.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final horizontalPadding = screenWidth >= 390
        ? NexusSpacing.xl
        : NexusSpacing.lg;
    final piggyHeight = screenWidth < 380 ? 184.0 : 204.0;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.isLoading && !controller.hasGoals) {
          return SafeArea(
            bottom: false,
            child: Padding(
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
                      HomeHeader(onSettingsTap: onSettingsTap),
                      const Expanded(
                        child: Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: NexusColors.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return SafeArea(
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
                child: controller.hasGoals
                    ? _buildRealGoalsHome(context, piggyHeight)
                    : controller.isDemoPreviewActive
                        ? _buildDemoPreviewHome(context, piggyHeight)
                        : _buildEmptyStateHome(context, piggyHeight),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmptyStateHome(BuildContext context, double piggyHeight) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        StaggeredEntrance(
          index: 0,
          duration: NexusMotion.pageEntrance,
          child: HomeHeader(onSettingsTap: onSettingsTap),
        ),
        const SizedBox(height: NexusSpacing.xxl),
        StaggeredEntrance(
          index: 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: const <Widget>[
                  Flexible(
                    child: Text(
                      'Ваши накопления',
                      style: NexusTypography.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  SizedBox(width: NexusSpacing.sm),
                  Flexible(
                    child: Text(
                      '0 целей',
                      style: NexusTypography.monoMeta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: NexusSpacing.sm),
              const Text(
                'Создайте первую цель',
                style: TextStyle(
                  fontFamily: NexusTypography.sansFamily,
                  fontSize: 30,
                  fontWeight: FontWeight.w500,
                  height: 1.15,
                  letterSpacing: -0.6,
                  color: NexusColors.textPrimary,
                ),
              ),
              const SizedBox(height: NexusSpacing.sm),
              const Text(
                'Укажите желаемую покупку, сумму и валюту — копилка покажет путь к цели',
                style: NexusTypography.bodyMedium,
              ),
            ],
          ),
        ),
        const SizedBox(height: NexusSpacing.lg),
        StaggeredEntrance(
          index: 2,
          child: PiggyBankVisualizer(
            clampedProgressBps: 0,
            height: piggyHeight,
          ),
        ),
        const SizedBox(height: NexusSpacing.xl),
        StaggeredEntrance(
          index: 3,
          child: PressableScale(
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: FilledButton.icon(
                style: _primaryCtaStyle,
                onPressed: () => _openGoalStudio(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Создать цель'),
              ),
            ),
          ),
        ),
        const SizedBox(height: NexusSpacing.md),
        StaggeredEntrance(
          index: 4,
          child: Center(
            child: TextButton(
              onPressed: () => controller.setDemoPreview(true),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                foregroundColor: NexusColors.textSecondary,
              ),
              child: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'Посмотреть демо-пример',
                  maxLines: 1,
                  style: TextStyle(
                    fontFamily: NexusTypography.sansFamily,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: NexusSpacing.xl),
        StaggeredEntrance(index: 5, child: _buildLocalFirstFooter()),
      ],
    );
  }

  Widget _buildDemoPreviewHome(BuildContext context, double piggyHeight) {
    final demo = DemoSavingsRepository(controller.engine).loadDashboard();
    final summary = demo.summary;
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        StaggeredEntrance(
          index: 0,
          duration: NexusMotion.pageEntrance,
          child: HomeHeader(onSettingsTap: onSettingsTap),
        ),
        const SizedBox(height: NexusSpacing.md),

        // Explicit isolated demo preview banner.
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: NexusSpacing.md,
            vertical: NexusSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: NexusColors.surface,
            borderRadius: const BorderRadius.all(Radius.circular(12)),
            border: Border.all(color: NexusColors.hairline),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: NexusSpacing.sm,
            runSpacing: NexusSpacing.xs,
            children: <Widget>[
              const Text(
                'Демо-предпросмотр · Не сохранено',
                style: NexusTypography.monoMeta,
              ),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: <Widget>[
                  TextButton(
                    onPressed: () => _openGoalStudio(context),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      foregroundColor: NexusColors.primary,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'Создать свою',
                      style: TextStyle(
                        fontFamily: NexusTypography.sansFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => controller.setDemoPreview(false),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      foregroundColor: NexusColors.textSecondary,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'Закрыть',
                      style: TextStyle(
                        fontFamily: NexusTypography.sansFamily,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: NexusSpacing.xl),

        // Savings Hero (Demo).
        _buildSavingsHeroHeader(
          topLeftLabel: 'Всего накоплено',
          topRightMeta: 'Демо · $currencyCode',
          savedNumber: savedNumber,
          currencyCode: currencyCode,
          subtitle: '$activeGoalsLabel · из $totalTargetFormatted',
        ),
        const SizedBox(height: NexusSpacing.lg),

        PiggyBankVisualizer(
          clampedProgressBps: demo.featuredGoal.progress.clampedProgressBps,
          height: piggyHeight,
        ),
        const SizedBox(height: NexusSpacing.xl),

        PressableScale(
          child: SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton.icon(
              style: _primaryCtaStyle,
              onPressed: () => showAddMoneySheet(context),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Добавить деньги'),
            ),
          ),
        ),
        const SizedBox(height: NexusSpacing.xxxl),

        FeaturedGoalCard(
          goal: demo.featuredGoal,
          goalCount: summary.goalCount,
          engineVersion: demo.engineVersion,
        ),
        const SizedBox(height: NexusSpacing.xl),
        _buildLocalFirstFooter(),
      ],
    );
  }

  Widget _buildRealGoalsHome(BuildContext context, double piggyHeight) {
    final featured = controller.featuredGoal!;
    final featuredProgress = controller.progressForGoal(featured);
    final goalCount = controller.goals.length;

    final savedNumber = MoneyFormatter.formatNumberOnly(
      featuredProgress.savedMinor,
      featuredProgress.currency,
    );
    final currencyCode = MoneyFormatter.currencyCode(featuredProgress.currency);
    final targetFormatted = MoneyFormatter.formatAmount(
      featuredProgress.targetMinor,
      featuredProgress.currency,
    );

    final String heroSubtitle;
    if (goalCount == 1) {
      heroSubtitle =
          '${MoneyFormatter.formatActiveGoalCountRu(1)} · из $targetFormatted';
    } else if (controller.hasMixedCurrencies) {
      heroSubtitle =
          'Главная цель · всего ${MoneyFormatter.formatGoalCountRu(goalCount)} · разные валюты';
    } else {
      heroSubtitle =
          'Главная цель · всего ${MoneyFormatter.formatGoalCountRu(goalCount)}';
    }

    final featuredViewModel = FeaturedGoalViewModel(
      title: featured.name,
      subtitle: '',
      targetDateLabel: featured.deadline != null
          ? MoneyFormatter.formatDeadlineRu(featured.deadline!)
          : '',
      isDemo: false,
      progress: featuredProgress,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        StaggeredEntrance(
          index: 0,
          duration: NexusMotion.pageEntrance,
          child: HomeHeader(
            onSettingsTap: onSettingsTap,
            onAddGoalTap: () => _openGoalStudio(context),
          ),
        ),
        const SizedBox(height: NexusSpacing.xxl),

        StaggeredEntrance(
          index: 1,
          child: _buildSavingsHeroHeader(
            topLeftLabel: goalCount == 1 ? 'Всего накоплено' : 'По главной цели',
            topRightMeta: currencyCode,
            savedNumber: savedNumber,
            currencyCode: currencyCode,
            subtitle: heroSubtitle,
          ),
        ),
        const SizedBox(height: NexusSpacing.lg),

        StaggeredEntrance(
          index: 2,
          child: PiggyBankVisualizer(
            clampedProgressBps: featuredProgress.clampedProgressBps,
            height: piggyHeight,
          ),
        ),
        const SizedBox(height: NexusSpacing.xl),

        StaggeredEntrance(
          index: 3,
          child: PressableScale(
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: FilledButton.icon(
                style: _primaryCtaStyle,
                onPressed: () => showAddMoneySheet(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Добавить деньги'),
              ),
            ),
          ),
        ),
        const SizedBox(height: NexusSpacing.xxxl),

        StaggeredEntrance(
          index: 4,
          child: FeaturedGoalCard(
            goal: featuredViewModel,
            goalCount: goalCount,
            engineVersion: controller.engine.engineVersion(),
            managedImageRef: featured.imagePath,
            imageStore: controller.imageStore,
            deadline: featured.deadline,
            onEditTap: () => _openGoalStudio(context, existingGoal: featured),
            onSeeAllTap: onOpenGoalsTab,
          ),
        ),
        const SizedBox(height: NexusSpacing.xl),

        StaggeredEntrance(index: 5, child: _buildLocalFirstFooter()),
      ],
    );
  }

  Widget _buildSavingsHeroHeader({
    required String topLeftLabel,
    required String topRightMeta,
    required String savedNumber,
    required String currencyCode,
    required String subtitle,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Flexible(
              child: Text(
                topLeftLabel,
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
                  topRightMeta,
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
            subtitle,
            style: NexusTypography.bodySmall,
            maxLines: 1,
          ),
        ),
      ],
    );
  }

  Widget _buildLocalFirstFooter() {
    return Row(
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
    );
  }

  static final ButtonStyle _primaryCtaStyle = FilledButton.styleFrom(
    backgroundColor: NexusColors.ctaBackground,
    foregroundColor: NexusColors.ctaForeground,
    minimumSize: const Size(double.infinity, 50),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
    ),
    textStyle: const TextStyle(
      fontFamily: NexusTypography.sansFamily,
      fontSize: 15,
      fontWeight: FontWeight.w600,
    ),
    elevation: 0,
  );
}
