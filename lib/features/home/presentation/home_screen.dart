import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_spacing.dart';
import 'package:nexus_pig/core/theme/nexus_typography.dart';
import 'package:nexus_pig/features/celebration/presentation/goal_celebration.dart';
import 'package:nexus_pig/features/exchange/presentation/widgets/display_currency_selector.dart';
import 'package:nexus_pig/features/exchange/presentation/widgets/exchange_rate_status_banner.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/future_me/presentation/future_me_views.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/data/demo_savings_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/domain/savings_models.dart';
import 'package:nexus_pig/features/home/presentation/widgets/add_money_sheet.dart';
import 'package:nexus_pig/features/home/presentation/widgets/featured_goal_card.dart';
import 'package:nexus_pig/features/home/presentation/widgets/home_header.dart';
import 'package:nexus_pig/features/home/presentation/widgets/piggy_bank_visualizer.dart';
import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/features/savings/presentation/widgets/animated_amount_text.dart';
import 'package:nexus_pig/features/savings/presentation/widgets/recent_transactions_section.dart';
import 'package:nexus_pig/features/savings/presentation/widgets/savings_transaction_sheet.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show ConvertedGoalDisplayDto, CurrencyDto, TransactionKindDto;

/// Stage 04 Home Screen backed by local-first [GoalsController],
/// [ExchangeRateController], append-only savings ledger, and Rust math.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    required this.exchangeRateController,
    required this.imagePicker,
    required this.onSettingsTap,
    required this.onOpenGoalsTab,
    required this.onShowMessage,
    this.onOpenCompletedGoals,
    this.onOpenPlanner,
    this.onDisplayCurrencyChanged,
  });

  final GoalsController controller;
  final ExchangeRateController exchangeRateController;
  final GoalImagePicker imagePicker;
  final VoidCallback onSettingsTap;
  final VoidCallback onOpenGoalsTab;
  final VoidCallback? onOpenCompletedGoals;
  final ValueChanged<String> onShowMessage;
  final ValueChanged<SavingsGoal>? onOpenPlanner;
  final ValueChanged<CurrencyDto?>? onDisplayCurrencyChanged;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ScrollController _scrollController = ScrollController();
  int _depositAnimationToken = 0;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToTopAfterRotation() {
    if (!mounted || !_scrollController.hasClients) return;
    if (_scrollController.offset <= 0) return;
    final duration = NexusMotion.resolveDecorative(
      context,
      const Duration(milliseconds: 220),
    );
    if (duration == Duration.zero) {
      _scrollController.jumpTo(0);
    } else {
      _scrollController.animateTo(
        0,
        duration: duration,
        curve: NexusMotion.curve,
      );
    }
  }

  void _setDisplayCurrency(CurrencyDto? currency) {
    final onChanged =
        widget.onDisplayCurrencyChanged ??
        widget.exchangeRateController.setDisplayCurrencyOverride;
    onChanged(currency);
  }

  Future<void> _openGoalStudio(
    BuildContext context, {
    SavingsGoal? existingGoal,
  }) async {
    final result = await Navigator.of(context).push<GoalStudioResult>(
      NexusMotion.slideUpRoute<GoalStudioResult>(
        (_) => GoalStudioScreen(
          controller: widget.controller,
          imagePicker: widget.imagePicker,
          existingGoal: existingGoal,
        ),
      ),
    );
    if (result == null) return;
    if (result.wasDeleted) {
      widget.onShowMessage('Цель удалена.');
    } else if (result.wasCreated && result.savedGoal != null) {
      widget.onShowMessage('Цель «${result.savedGoal!.name}» создана.');
    } else if (result.savedGoal != null) {
      widget.onShowMessage('Изменения сохранены.');
    }
  }

  Future<void> _openTransactionSheet(
    BuildContext context, {
    required SavingsGoal goal,
    required TransactionKindDto kind,
  }) async {
    final result = await showSavingsTransactionSheet(
      context: context,
      controller: widget.controller,
      exchangeRateController: widget.exchangeRateController,
      initialGoalId: goal.id,
      initialKind: kind,
      deferFeaturedRotation: true,
    );
    if (result == null || !mounted) {
      // A completing deposit can be committed while the sheet is being
      // dismissed, so the receipt may never arrive. Never leave the finished
      // goal pinned to Home because of a hold nobody will release.
      if (widget.controller.celebrationHeldGoalId != null) {
        await widget.controller.completeCelebrationRotation();
      }
      return;
    }

    final tx = result.transaction;
    final formatted = MoneyFormatter.formatAmount(tx.amountMinor, tx.currency);
    final isFeatured = widget.controller.featuredGoal?.id == tx.goalId;

    if (tx.kind == TransactionKindDto.deposit) {
      if (isFeatured && !result.wasDuplicate) {
        setState(() => _depositAnimationToken++);
      }
      if (result.reachedGoal) {
        try {
          ScaffoldMessenger.of(this.context)
            ..clearSnackBars()
            ..removeCurrentSnackBar();
          await showGoalCelebration(this.context, result, widget.controller);
        } finally {
          await widget.controller.completeCelebrationRotation(
            completedGoalId: result.updatedGoal.id,
          );
          _scrollToTopAfterRotation();
        }
      } else {
        widget.onShowMessage('Пополнено на $formatted.');
      }
    } else {
      widget.onShowMessage('Снято $formatted из копилки.');
    }
  }

  Future<void> _handleReverseTransaction(SavingsTransaction tx) async {
    try {
      final result = await widget.controller.reverseTransaction(
        goalId: tx.goalId,
        targetTransactionId: tx.id,
      );
      if (!mounted) return;
      final formatted = MoneyFormatter.formatAmount(
        result.transaction.amountMinor,
        result.transaction.currency,
      );
      widget.onShowMessage('Операция отменена ($formatted).');
    } on GoalValidationException catch (error) {
      if (!mounted) return;
      widget.onShowMessage(error.message);
    } catch (_) {
      if (!mounted) return;
      widget.onShowMessage('Не удалось отменить операцию.');
    }
  }

  Future<void> _handleDemoAddMoney(BuildContext context) async {
    final wantsCreate = await showAddMoneySheet(context);
    if (wantsCreate == true && context.mounted) {
      await _openGoalStudio(context);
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
      listenable: Listenable.merge(<Listenable>[
        widget.controller,
        widget.exchangeRateController,
      ]),
      builder: (context, _) {
        if (widget.controller.isLoading && !widget.controller.hasGoals) {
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
                      HomeHeader(onSettingsTap: widget.onSettingsTap),
                      Expanded(
                        child: Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: context.nexusColors.primary,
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

        final featured = widget.controller.featuredGoal;
        final String contentKey;
        final Widget content;
        if (widget.controller.hasGoals) {
          if (featured != null) {
            contentKey = 'home-goal-${featured.id}';
            content = _buildRealGoalsHome(context, piggyHeight);
          } else {
            contentKey = 'home-all-completed';
            content = _buildAllCompletedHome(context, piggyHeight);
          }
        } else if (widget.controller.isDemoPreviewActive) {
          contentKey = 'home-demo';
          content = _buildDemoPreviewHome(context, piggyHeight);
        } else {
          contentKey = 'home-empty';
          content = _buildEmptyStateHome(context, piggyHeight);
        }

        final switchDuration = NexusMotion.resolveDecorative(
          context,
          const Duration(milliseconds: 240),
        );

        return SafeArea(
          bottom: false,
          child: SingleChildScrollView(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              NexusSpacing.md,
              horizontalPadding,
              NexusSpacing.xxxl,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: AnimatedSwitcher(
                  duration: switchDuration,
                  switchInCurve: NexusMotion.curve,
                  switchOutCurve: NexusMotion.curve,
                  child: KeyedSubtree(
                    key: ValueKey<String>(contentKey),
                    child: content,
                  ),
                ),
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
          child: HomeHeader(onSettingsTap: widget.onSettingsTap),
        ),
        const SizedBox(height: NexusSpacing.xxl),
        StaggeredEntrance(
          index: 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Flexible(
                    child: Text(
                      'Ваши накопления',
                      style: context.nexusType.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  SizedBox(width: NexusSpacing.sm),
                  Flexible(
                    child: Text(
                      '0 целей',
                      style: context.nexusType.monoMeta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: NexusSpacing.sm),
              Text(
                'Создайте первую цель',
                style: TextStyle(
                  fontFamily: NexusTypography.sansFamily,
                  fontSize: 30,
                  fontWeight: FontWeight.w500,
                  height: 1.15,
                  letterSpacing: -0.6,
                  color: context.nexusColors.textPrimary,
                ),
              ),
              const SizedBox(height: NexusSpacing.sm),
              Text(
                'Укажите желаемую покупку, сумму и валюту — копилка покажет путь к цели',
                style: context.nexusType.bodyMedium,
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
              onPressed: () => widget.controller.setDemoPreview(true),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                foregroundColor: context.nexusColors.textSecondary,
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
    final demo = DemoSavingsRepository(widget.controller.engine)
        .loadDashboard();
    final summary = demo.summary;
    final savedNumber = MoneyFormatter.formatNumberOnly(
      summary.totalSavedMinor.toInt(),
      summary.currency,
    );
    final currencyCode = MoneyFormatter.currencyCode(summary.currency);
    final totalTargetFormatted = MoneyFormatter.formatAmount(
      summary.totalTargetMinor.toInt(),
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
          child: HomeHeader(onSettingsTap: widget.onSettingsTap),
        ),
        const SizedBox(height: NexusSpacing.md),

        // Explicit isolated demo preview banner.
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: NexusSpacing.md,
            vertical: NexusSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: context.nexusColors.surface,
            borderRadius: const BorderRadius.all(Radius.circular(12)),
            border: Border.all(color: context.nexusColors.hairline),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: NexusSpacing.sm,
            runSpacing: NexusSpacing.xs,
            children: <Widget>[
              Text(
                'Демо-предпросмотр · Не сохранено',
                style: context.nexusType.monoMeta,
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
                      foregroundColor: context.nexusColors.primary,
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
                    onPressed: () => widget.controller.setDemoPreview(false),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      foregroundColor: context.nexusColors.textSecondary,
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
          topRightWidget: Text(
            'Демо · $currencyCode',
            style: context.nexusType.monoMeta,
            maxLines: 1,
          ),
          amountChild: Text(
            savedNumber,
            style: context.nexusType.displayAmount,
            maxLines: 1,
          ),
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
              onPressed: () => _handleDemoAddMoney(context),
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

  Widget _buildAllCompletedHome(BuildContext context, double piggyHeight) {
    final completedCount = widget.controller.completedGoals.length;
    final completedCountLabel = MoneyFormatter.formatGoalCountRu(
      completedCount,
    );

    return Column(
      key: const ValueKey('home-all-completed-state'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        StaggeredEntrance(
          index: 0,
          duration: NexusMotion.pageEntrance,
          child: HomeHeader(
            onSettingsTap: widget.onSettingsTap,
            onAddGoalTap: () => _openGoalStudio(context),
          ),
        ),
        const SizedBox(height: NexusSpacing.xxl),
        StaggeredEntrance(
          index: 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: NexusSpacing.md,
                runSpacing: 4,
                children: <Widget>[
                  Text('Ваши накопления', style: context.nexusType.bodySmall),
                  Text(
                    'Выполнено: $completedCount',
                    style: context.nexusType.monoAccent,
                  ),
                ],
              ),
              const SizedBox(height: NexusSpacing.sm),
              Text(
                'Все цели достигнуты',
                style: TextStyle(
                  fontFamily: NexusTypography.sansFamily,
                  fontSize: 30,
                  fontWeight: FontWeight.w500,
                  height: 1.15,
                  letterSpacing: -0.6,
                  color: context.nexusColors.textPrimary,
                ),
              ),
              const SizedBox(height: NexusSpacing.sm),
              Text(
                'Завершено $completedCountLabel. Создайте следующую цель или откройте выполненные.',
                style: context.nexusType.bodyMedium,
              ),
            ],
          ),
        ),
        const SizedBox(height: NexusSpacing.lg),
        StaggeredEntrance(
          index: 2,
          child: PiggyBankVisualizer(
            clampedProgressBps: 10000,
            rawProgressBps: 10000,
            isCompleted: true,
            height: piggyHeight,
          ),
        ),
        const SizedBox(height: NexusSpacing.xl),
        StaggeredEntrance(
          index: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              PressableScale(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 50),
                  child: FilledButton.icon(
                    key: const ValueKey('home-all-completed-create'),
                    style: _primaryCtaStyle,
                    onPressed: () => _openGoalStudio(context),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Создать цель'),
                  ),
                ),
              ),
              const SizedBox(height: NexusSpacing.sm),
              PressableScale(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: OutlinedButton(
                    key: const ValueKey('home-open-completed-goals'),
                    style: _secondaryCtaStyle,
                    onPressed:
                        widget.onOpenCompletedGoals ?? widget.onOpenGoalsTab,
                    child: Text('Выполненные цели ($completedCount)'),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: NexusSpacing.xl),
        StaggeredEntrance(index: 4, child: _buildLocalFirstFooter()),
      ],
    );
  }

  Widget _buildRealGoalsHome(BuildContext context, double piggyHeight) {
    final featured = widget.controller.featuredGoal!;
    final featuredProgress = widget.controller.progressForGoal(featured);
    final goalCount = widget.controller.goals.length;
    final activeCount = widget.controller.activeGoals.length;
    final completedCount = widget.controller.completedGoals.length;
    final recentTransactions = widget.controller.recentTransactionsForGoal(
      featured.id,
    );

    final selectedDisplayCurrency =
        widget.exchangeRateController.displayCurrencyOverride ??
        featured.currency;
    final isDisplayOverridden = selectedDisplayCurrency != featured.currency;
    final ConvertedGoalDisplayDto? convertedDisplay = isDisplayOverridden
        ? widget.exchangeRateController.convertGoalForDisplay(
            progress: featuredProgress,
            displayCurrency: selectedDisplayCurrency,
          )
        : null;
    final rateSnapshot = isDisplayOverridden
        ? widget.exchangeRateController.rateFor(
            featured.currency,
            selectedDisplayCurrency,
          )
        : null;
    final rateFreshness = isDisplayOverridden
        ? widget.exchangeRateController.freshnessFor(
            featured.currency,
            selectedDisplayCurrency,
          )
        : null;

    final effectiveDisplayCurrency = convertedDisplay != null
        ? convertedDisplay.displayCurrency
        : featuredProgress.currency;
    final effectiveSavedMinor = convertedDisplay != null
        ? convertedDisplay.savedMinor.toInt()
        : featuredProgress.savedMinor.toInt();
    final effectiveTargetMinor = convertedDisplay != null
        ? convertedDisplay.targetMinor.toInt()
        : featuredProgress.targetMinor.toInt();
    final effectiveOverfundedMinor = convertedDisplay != null
        ? convertedDisplay.overfundedMinor.toInt()
        : featuredProgress.overfundedMinor.toInt();
    final approxPrefix = convertedDisplay != null ? '≈ ' : '';

    final currencyCode = MoneyFormatter.currencyCode(effectiveDisplayCurrency);
    final targetFormatted = MoneyFormatter.formatAmount(
      effectiveTargetMinor,
      effectiveDisplayCurrency,
    );

    final String heroSubtitle;
    if (featuredProgress.isOverfunded) {
      final extraFormatted = MoneyFormatter.formatAmount(
        effectiveOverfundedMinor,
        effectiveDisplayCurrency,
      );
      heroSubtitle =
          'Цель достигнута · сверх цели $approxPrefix+$extraFormatted';
    } else if (featuredProgress.isCompleted) {
      heroSubtitle = 'Цель достигнута · из $approxPrefix$targetFormatted';
    } else if (activeCount == 1 && completedCount == 0) {
      heroSubtitle =
          '${MoneyFormatter.formatActiveGoalCountRu(1)} · из $approxPrefix$targetFormatted';
    } else if (completedCount > 0) {
      heroSubtitle =
          'Главная цель · ${MoneyFormatter.formatActiveGoalCountRu(activeCount)} · выполнено $completedCount';
    } else if (widget.controller.hasMixedCurrencies) {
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
            onSettingsTap: widget.onSettingsTap,
            onAddGoalTap: () => _openGoalStudio(context),
          ),
        ),
        const SizedBox(height: NexusSpacing.xxl),

        StaggeredEntrance(
          index: 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildSavingsHeroHeader(
                topLeftLabel: goalCount == 1
                    ? 'Всего накоплено'
                    : 'По главной цели',
                topRightWidget: DisplayCurrencySelector(
                  selectedCurrency: selectedDisplayCurrency,
                  goalCurrency: featured.currency,
                  onSelected: (currency) => _setDisplayCurrency(
                    currency == featured.currency ? null : currency,
                  ),
                ),
                amountChild: AnimatedAmountText(
                  minorUnits: effectiveSavedMinor,
                  currency: effectiveDisplayCurrency,
                  prefix: approxPrefix,
                  style: context.nexusType.displayAmount,
                ),
                currencyCode: currencyCode,
                subtitle: heroSubtitle,
                highlightSubtitle: featuredProgress.isCompleted,
              ),
              if (isDisplayOverridden) ...<Widget>[
                const SizedBox(height: NexusSpacing.md),
                ExchangeRateStatusBanner(
                  goalCurrency: featured.currency,
                  displayCurrency: selectedDisplayCurrency,
                  snapshot: rateSnapshot,
                  freshness: rateFreshness!,
                  isRefreshing: widget.exchangeRateController.isRefreshing,
                  lastError: widget.exchangeRateController.lastError,
                  onRefresh: () => widget.exchangeRateController.refreshRates(),
                  onResetToNative: () => _setDisplayCurrency(null),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: NexusSpacing.lg),

        StaggeredEntrance(
          index: 2,
          child: PiggyBankVisualizer(
            clampedProgressBps: featuredProgress.clampedProgressBps,
            rawProgressBps: featuredProgress.rawProgressBps.toInt(),
            isCompleted: featuredProgress.isCompleted,
            isOverfunded: featuredProgress.isOverfunded,
            depositAnimationToken: _depositAnimationToken,
            height: piggyHeight,
          ),
        ),
        SizedBox(
          height: featured.savedMinor > 0 ? NexusSpacing.md : NexusSpacing.xl,
        ),

        StaggeredEntrance(
          index: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              PressableScale(
                child: SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton.icon(
                    style: _primaryCtaStyle,
                    onPressed: () => _openTransactionSheet(
                      context,
                      goal: featured,
                      kind: TransactionKindDto.deposit,
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Добавить деньги'),
                  ),
                ),
              ),
              if (featured.savedMinor > 0) ...<Widget>[
                const SizedBox(height: NexusSpacing.sm),
                PressableScale(
                  child: SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: OutlinedButton(
                      style: _secondaryCtaStyle,
                      onPressed: () => _openTransactionSheet(
                        context,
                        goal: featured,
                        kind: TransactionKindDto.withdrawal,
                      ),
                      child: const Text('Забрать из копилки'),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: NexusSpacing.xxxl),

        StaggeredEntrance(
          index: 4,
          child: FeaturedGoalCard(
            goal: featuredViewModel,
            goalCount: goalCount,
            engineVersion: widget.controller.engine.engineVersion(),
            managedImageRef: featured.imagePath,
            imageStore: widget.controller.imageStore,
            deadline: featured.deadline,
            convertedDisplay: convertedDisplay,
            onEditTap: () => _openGoalStudio(context, existingGoal: featured),
            onSeeAllTap: widget.onOpenGoalsTab,
          ),
        ),
        if (featured.canOpenFutureMe)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('home-future-me'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () =>
                  openFutureMeLetter(context, widget.controller, featured),
              icon: const Icon(Icons.mark_email_read_outlined, size: 18),
              label: const Text('Моё письмо'),
            ),
          ),
        if (widget.onOpenPlanner != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('home-open-planner'),
              style: TextButton.styleFrom(
                foregroundColor: context.nexusColors.textSecondary,
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              onPressed: () => widget.onOpenPlanner!(featured),
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              label: const Text('План накоплений'),
            ),
          ),
        const SizedBox(height: NexusSpacing.xxl),

        StaggeredEntrance(
          index: 5,
          child: RecentTransactionsSection(
            transactions: recentTransactions,
            isTransactionReversed: (txId) =>
                widget.controller.isTransactionReversed(featured.id, txId),
            onReverseTransaction: _handleReverseTransaction,
          ),
        ),
        const SizedBox(height: NexusSpacing.xl),

        StaggeredEntrance(index: 6, child: _buildLocalFirstFooter()),
      ],
    );
  }

  Widget _buildSavingsHeroHeader({
    required String topLeftLabel,
    required Widget topRightWidget,
    required Widget amountChild,
    required String currencyCode,
    required String subtitle,
    bool highlightSubtitle = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: Text(
                topLeftLabel,
                style: context.nexusType.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: NexusSpacing.sm),
            topRightWidget,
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
                amountChild,
                const SizedBox(width: NexusSpacing.sm),
                Text(
                  currencyCode,
                  style: context.nexusType.currencyTag,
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
            style: highlightSubtitle
                ? context.nexusType.numericSmall.copyWith(
                    color: context.nexusColors.primary,
                  )
                : context.nexusType.bodySmall,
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
        Padding(
          padding: EdgeInsets.only(top: 1),
          child: Icon(
            Icons.lock_outline_rounded,
            size: 14,
            color: context.nexusColors.textMuted,
          ),
        ),
        const SizedBox(width: NexusSpacing.sm),
        Expanded(
          child: Text(
            'Локальный виртуальный трекер · Данные хранятся только на устройстве',
            style: context.nexusType.caption.copyWith(
              fontSize: 12,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }

  ButtonStyle get _primaryCtaStyle => FilledButton.styleFrom(
    backgroundColor: context.nexusColors.ctaBackground,
    foregroundColor: context.nexusColors.ctaForeground,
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

  ButtonStyle get _secondaryCtaStyle => OutlinedButton.styleFrom(
    backgroundColor: context.nexusColors.surface,
    foregroundColor: context.nexusColors.textPrimary,
    minimumSize: const Size(double.infinity, 44),
    side: BorderSide(color: context.nexusColors.hairline),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
    ),
    textStyle: const TextStyle(
      fontFamily: NexusTypography.sansFamily,
      fontSize: 14,
      fontWeight: FontWeight.w500,
    ),
  );
}
