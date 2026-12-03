import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';

import 'dart:io'
    if (dart.library.js_interop) 'package:nexus_pig/core/platform/io_file_stub.dart';

import 'package:nexus_pig/core/preferences/app_preferences.dart';
import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/core/theme/nexus_theme.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_cache.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:nexus_pig/features/goals/domain/goal_lifecycle.dart';
import 'package:nexus_pig/features/goals/domain/goal_repository.dart';
import 'package:nexus_pig/features/goals/presentation/goals_screen.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/history/domain/history_repository.dart';
import 'package:nexus_pig/features/history/presentation/history_screen.dart';
import 'package:nexus_pig/features/history/state/history_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';
import 'package:nexus_pig/features/planner/domain/savings_planner_engine.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan_repository.dart';
import 'package:nexus_pig/features/planner/presentation/savings_planner_screen.dart';
import 'package:nexus_pig/features/planner/state/savings_planner_controller.dart';
import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/features/savings/domain/transactions_repository.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:nexus_pig/features/settings/domain/data_export_port.dart';
import 'package:nexus_pig/features/settings/presentation/settings_screen.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show CurrencyDto, TransactionKindDto;

/// Root Flutter application widget for NEXUS PIG.
class NexusPigApp extends StatefulWidget {
  const NexusPigApp({
    super.key,
    this.controller,
    this.exchangeRateController,
    this.plannerRepository,
    this.plannerEngine,
    this.historyRepository,
    this.settingsController,
    this.appInfo,
    this.exportService,
    this.exportPicker,
    this.plannerClock,
    this.imagePicker,
    this.engine,
    this.initialTabIndex = 0,
  });

  final GoalsController? controller;
  final ExchangeRateController? exchangeRateController;
  final SavingsPlanRepository? plannerRepository;
  final SavingsPlannerEngine? plannerEngine;
  final HistoryRepository? historyRepository;
  final SettingsController? settingsController;
  final AppInfo? appInfo;
  final DataExportPort? exportService;
  final ExportLocationPicker? exportPicker;
  final DateTime Function()? plannerClock;
  final GoalImagePicker? imagePicker;
  final SavingsCalculationEngine? engine;
  final int initialTabIndex;

  @override
  State<NexusPigApp> createState() => _NexusPigAppState();
}

class _NexusPigAppState extends State<NexusPigApp> {
  GoalsController? _ownedController;
  ExchangeRateController? _ownedExchangeRateController;

  late final SettingsController? _ownedSettings =
      widget.settingsController == null
      ? SettingsController(repository: InMemorySettingsRepository())
      : null;
  SettingsController get _settings =>
      widget.settingsController ?? _ownedSettings!;

  GoalsController get _effectiveController =>
      widget.controller ?? _ownedController!;

  ExchangeRateController get _effectiveExchangeRateController =>
      widget.exchangeRateController ?? _ownedExchangeRateController!;

  GoalImagePicker get _effectiveImagePicker =>
      widget.imagePicker ?? const FileSelectorGoalImagePicker();

  @override
  void initState() {
    super.initState();
    final effectiveEngine = widget.engine ?? const RustSavingsEngine();
    if (widget.controller == null) {
      final repo = _InMemoryGoalsRepository();
      final txRepo = _InMemoryTransactionsRepository(repo);
      _ownedController = GoalsController(
        repository: repo,
        transactionsRepository: txRepo,
        imageStore: const _NoopGoalImageStore(),
        engine: effectiveEngine,
      );
    }
    if (widget.exchangeRateController == null) {
      _ownedExchangeRateController = ExchangeRateController(
        provider: const _NoopExchangeRateProvider(),
        cache: _InMemoryExchangeRateCache(),
        engine: widget.controller?.engine ?? effectiveEngine,
      );
    }
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    _ownedExchangeRateController?.dispose();
    _ownedSettings?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.maybeOf(context);
    final systemReducedMotion =
        media?.disableAnimations ??
        WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .disableAnimations;
    return ListenableBuilder(
      listenable: Listenable.merge([_settings, _settings.activeTheme]),
      child: AppShell(
        settings: _settings,
        appInfo: widget.appInfo,
        exportService: widget.exportService,
        exportPicker: widget.exportPicker ?? const _NoopExportLocationPicker(),
        controller: _effectiveController,
        exchangeRateController: _effectiveExchangeRateController,
        imagePicker: _effectiveImagePicker,
        plannerRepository: widget.plannerRepository,
        plannerEngine: widget.plannerEngine,
        historyRepository: widget.historyRepository,
        plannerClock: widget.plannerClock,
        initialTabIndex: widget.initialTabIndex,
      ),
      builder: (context, home) {
        final settings = _settings.settings;
        final reduceMotion = systemReducedMotion || settings.reduceMotion;
        return MaterialApp(
          title: 'NEXUS PIG',
          debugShowCheckedModeBanner: false,
          theme: NexusTheme.forTheme(_settings.activeTheme.value),
          themeAnimationDuration: reduceMotion || !settings.decorativeAnimations
              ? Duration.zero
              : const Duration(milliseconds: 220),
          themeAnimationCurve: NexusMotion.curve,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('en'), Locale('ru')],
          builder: (context, child) {
            final media = MediaQuery.of(context);
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: Brightness.light,
                statusBarBrightness: Brightness.dark,
                systemNavigationBarColor: context.nexusColors.navSurface,
                systemNavigationBarIconBrightness: Brightness.light,
              ),
              child: MediaQuery(
                data: media.copyWith(
                  disableAnimations:
                      media.disableAnimations || settings.reduceMotion,
                ),
                child: AppPreferences(
                  decorativeAnimations: settings.decorativeAnimations,
                  haptics: settings.haptics,
                  systemReduceMotion: media.disableAnimations,
                  visibleCurrencies: settings.visibleCurrencies,
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            );
          },
          home: home,
        );
      },
    );
  }
}

/// Top-level shell coordinating the app tabs.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.controller,
    required this.settings,
    required this.exportPicker,
    this.appInfo,
    this.exportService,
    required this.exchangeRateController,
    required this.imagePicker,
    this.plannerRepository,
    this.plannerEngine,
    this.historyRepository,
    this.plannerClock,
    this.initialTabIndex = 0,
  });

  final GoalsController controller;
  final SettingsController settings;
  final AppInfo? appInfo;
  final DataExportPort? exportService;
  final ExportLocationPicker exportPicker;
  final ExchangeRateController exchangeRateController;
  final GoalImagePicker imagePicker;
  final SavingsPlanRepository? plannerRepository;
  final SavingsPlannerEngine? plannerEngine;
  final HistoryRepository? historyRepository;
  final DateTime Function()? plannerClock;
  final int initialTabIndex;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late int _activeTabIndex;
  final ValueNotifier<int> _goalsSectionNotifier = ValueNotifier<int>(0);
  HistoryController? _history;
  bool _historyVisited = false;
  bool _settingsVisited = false;
  CurrencyDto? _appliedPrimaryCurrency;
  late final Future<AppInfo> _appInfo = widget.appInfo == null
      ? AppInfo.load(rustCoreVersion: widget.controller.engine.engineVersion())
      : Future.value(widget.appInfo!);

  @override
  void initState() {
    super.initState();
    _activeTabIndex = widget.initialTabIndex.clamp(0, 3);
    _settingsVisited = _activeTabIndex == 3;
    final preferred = widget.settings.settings.displayCurrency;
    _appliedPrimaryCurrency = preferred;
    widget.settings.addListener(_syncPrimaryCurrency);
    if (preferred != null) {
      widget.exchangeRateController.setDisplayCurrencyOverride(preferred);
    }
    _historyVisited = _activeTabIndex == 2;
    final historyRepository = widget.historyRepository;
    if (historyRepository != null) {
      _history = HistoryController(
        repository: historyRepository,
        goalsController: widget.controller,
      );
    }
  }

  @override
  void dispose() {
    widget.settings.removeListener(_syncPrimaryCurrency);
    _goalsSectionNotifier.dispose();
    _history?.dispose();
    super.dispose();
  }

  void _selectTab(int index) {
    if (index == _activeTabIndex) return;
    if (index == 2 && _historyVisited) _history?.checkCalendarDate();
    setState(() {
      _activeTabIndex = index;
      _historyVisited |= index == 2;
      _settingsVisited |= index == 3;
    });
  }

  void _openGoalsTab({int section = 0}) {
    _goalsSectionNotifier.value = section;
    _selectTab(1);
  }

  void _openGoalHistory(SavingsGoal goal) {
    final history = _history;
    if (history == null) return;
    history.setGoal(goal.id);
    _selectTab(2);
  }

  void _syncPrimaryCurrency() {
    final settings = widget.settings.settings;
    final override = widget.exchangeRateController.displayCurrencyOverride;
    if (settings.displayCurrency != _appliedPrimaryCurrency ||
        (override != null && !settings.visibleCurrencies.contains(override))) {
      _appliedPrimaryCurrency = settings.displayCurrency;
      widget.exchangeRateController.setDisplayCurrencyOverride(
        settings.displayCurrency,
      );
    }
  }

  Future<void> _changeDisplayCurrency(CurrencyDto? currency) async {
    await widget.settings.setDisplayCurrency(currency);
    if (!mounted) return;
    if (widget.settings.error case final message?) {
      if (_activeTabIndex != 3) _showSnackBar(message);
      return;
    }
    widget.exchangeRateController.setDisplayCurrencyOverride(
      widget.settings.settings.displayCurrency,
    );
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  void _openPlanner(SavingsGoal goal) {
    final repository = widget.plannerRepository;
    if (repository == null) return;
    Navigator.of(context).push<void>(
      NexusMotion.slideUpRoute<void>(
        (_) => _PlannerRoute(
          goalId: goal.id,
          repository: repository,
          goalsController: widget.controller,
          engine: widget.plannerEngine,
          clock: widget.plannerClock,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      HomeScreen(
        controller: widget.controller,
        exchangeRateController: widget.exchangeRateController,
        imagePicker: widget.imagePicker,
        onSettingsTap: () => _selectTab(3),
        onDisplayCurrencyChanged: _changeDisplayCurrency,
        onOpenGoalsTab: () => _openGoalsTab(section: 0),
        onOpenCompletedGoals: () => _openGoalsTab(section: 1),
        onShowMessage: _showSnackBar,
        onOpenPlanner: widget.plannerRepository == null ? null : _openPlanner,
      ),
      GoalsScreen(
        controller: widget.controller,
        exchangeRateController: widget.exchangeRateController,
        imagePicker: widget.imagePicker,
        sectionNotifier: _goalsSectionNotifier,
        onShowMessage: _showSnackBar,
        onOpenPlanner: widget.plannerRepository == null ? null : _openPlanner,
        onOpenGoalHistory: _history == null ? null : _openGoalHistory,
      ),
      if (_historyVisited)
        HistoryScreen(
          controller: _history,
          goalsController: widget.controller,
          onShowMessage: _showSnackBar,
          onOpenGoals: () => _selectTab(1),
        )
      else
        const SizedBox.shrink(),
      if (_settingsVisited)
        SettingsScreen(
          settings: widget.settings,
          exchangeRates: widget.exchangeRateController,
          onDisplayCurrencyChanged: _changeDisplayCurrency,
          appInfo: _appInfo,
          exportService: widget.exportService,
          exportPicker: widget.exportPicker,
        )
      else
        const SizedBox.shrink(),
    ];
    return Scaffold(
      backgroundColor: context.nexusColors.background,
      bottomNavigationBar: NexusBottomNavBar(
        activeIndex: _activeTabIndex,
        onSelectTab: _selectTab,
      ),
      body: IndexedStack(
        index: _activeTabIndex,
        children: [
          for (final (index, page) in pages.indexed)
            ExcludeFocus(excluding: index != _activeTabIndex, child: page),
        ],
      ),
    );
  }
}

class _PlannerRoute extends StatefulWidget {
  const _PlannerRoute({
    required this.goalId,
    required this.repository,
    required this.goalsController,
    required this.engine,
    required this.clock,
  });

  final String goalId;
  final SavingsPlanRepository repository;
  final GoalsController goalsController;
  final SavingsPlannerEngine? engine;
  final DateTime Function()? clock;

  @override
  State<_PlannerRoute> createState() => _PlannerRouteState();
}

class _PlannerRouteState extends State<_PlannerRoute> {
  late final _controller = SavingsPlannerController(
    repository: widget.repository,
    goalsController: widget.goalsController,
    goalId: widget.goalId,
    engine: widget.engine,
    clock: widget.clock,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SavingsPlannerScreen(controller: _controller);
}

class _InMemoryGoalsRepository implements GoalsRepository {
  final List<SavingsGoal> _goals = <SavingsGoal>[];

  @override
  Future<List<SavingsGoal>> listGoals() async {
    final sorted = List<SavingsGoal>.of(_goals)
      ..sort((a, b) {
        if (a.isFeatured != b.isFeatured) {
          return a.isFeatured ? -1 : 1;
        }
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return List<SavingsGoal>.unmodifiable(sorted);
  }

  @override
  Future<SavingsGoal?> getGoalById(String id) async {
    for (final goal in _goals) {
      if (goal.id == id) return goal;
    }
    return null;
  }

  @override
  Future<SavingsGoal> createGoal(SavingsGoal goal) async {
    final hasActiveFeatured = _goals.any((g) => g.isFeatured && g.isActive);
    final shouldBeFeatured =
        goal.isActive && (goal.isFeatured || !hasActiveFeatured);
    if (shouldBeFeatured) {
      for (var i = 0; i < _goals.length; i++) {
        _goals[i] = _goals[i].copyWith(isFeatured: false);
      }
    }
    final stored = goal.copyWith(isFeatured: shouldBeFeatured);
    _goals.add(stored);
    return stored;
  }

  @override
  Future<SavingsGoal> updateGoal(SavingsGoal goal) async {
    final index = _goals.indexWhere((g) => g.id == goal.id);
    if (index == -1) {
      throw StateError('Goal not found: ${goal.id}');
    }
    final desiredFeatured = goal.isActive && goal.isFeatured;
    if (desiredFeatured) {
      for (var i = 0; i < _goals.length; i++) {
        if (i != index && _goals[i].isFeatured) {
          _goals[i] = _goals[i].copyWith(isFeatured: false);
        }
      }
    }
    _goals[index] = goal.copyWith(isFeatured: desiredFeatured);
    if (!desiredFeatured) {
      await reconcileFeaturedGoal(today: goal.updatedAt);
    }
    return _goals[index];
  }

  @override
  Future<void> deleteGoal(String id, {DateTime? today}) async {
    final index = _goals.indexWhere((g) => g.id == id);
    if (index == -1) return;
    final wasFeatured = _goals[index].isFeatured;
    _goals.removeAt(index);
    if (wasFeatured) {
      await reconcileFeaturedGoal(today: today ?? DateTime.now());
    }
  }

  @override
  Future<void> setFeaturedGoal(String id) async {
    final target = await getGoalById(id);
    if (target == null) {
      throw StateError('Goal not found: $id');
    }
    if (target.isCompleted) {
      throw const GoalValidationException(
        'Выполненную цель нельзя закрепить на Главной.',
      );
    }
    for (var i = 0; i < _goals.length; i++) {
      _goals[i] = _goals[i].copyWith(isFeatured: _goals[i].id == id);
    }
  }

  @override
  Future<String?> reconcileFeaturedGoal({
    required DateTime today,
    String? holdFeaturedGoalId,
  }) async {
    final targetId = GoalLifecycle.resolveFeaturedGoalId(
      _goals,
      today: today,
      holdFeaturedGoalId: holdFeaturedGoalId,
    );
    for (var i = 0; i < _goals.length; i++) {
      final shouldFeature = targetId != null && _goals[i].id == targetId;
      if (_goals[i].isFeatured != shouldFeature) {
        _goals[i] = _goals[i].copyWith(isFeatured: shouldFeature);
      }
    }
    return targetId;
  }

  SavingsGoal _updateSavedBalance(
    String id,
    int savedMinor,
    DateTime updatedAt,
  ) {
    final index = _goals.indexWhere((g) => g.id == id);
    if (index == -1) {
      throw StateError('Goal not found: $id');
    }
    final updated = _goals[index].copyWith(
      savedMinor: savedMinor,
      updatedAt: updatedAt,
    );
    _goals[index] = updated;
    return updated;
  }

  @override
  Future<int> countImageReferences(String imageRef) async {
    return _goals.where((g) => g.imagePath == imageRef).length;
  }

  @override
  Future<void> close() async {}
}

class _InMemoryTransactionsRepository implements TransactionsRepository {
  _InMemoryTransactionsRepository(this._goalsRepo);

  final _InMemoryGoalsRepository _goalsRepo;
  final List<SavingsTransaction> _entries = <SavingsTransaction>[];

  @override
  Future<List<SavingsTransaction>> listRecentForGoal(
    String goalId, {
    int limit = 20,
  }) async {
    final matching = _entries
        .where((e) => e.goalId == goalId)
        .toList(growable: false)
        .reversed
        .take(limit)
        .toList(growable: false);
    return List<SavingsTransaction>.unmodifiable(matching);
  }

  @override
  Future<List<SavingsTransaction>> listChronologicalForGoal(
    String goalId,
  ) async {
    return List<SavingsTransaction>.unmodifiable(
      _entries.where((e) => e.goalId == goalId),
    );
  }

  @override
  Future<TransactionCommitResult> recordTransaction({
    required String goalId,
    required TransactionKindDto kind,
    required String rawAmount,
    required CurrencyDto requestedCurrency,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) async {
    final existing = _entries.where(
      (e) => e.goalId == goalId && e.idempotencyKey == idempotencyKey,
    );
    final goal = await _goalsRepo.getGoalById(goalId);
    if (goal == null) {
      throw StateError('Goal not found: $goalId');
    }

    if (existing.isNotEmpty) {
      final progress = engine.computeGoalProgress(
        savedMinor: goal.savedMinor,
        targetMinor: goal.targetMinor,
        currency: goal.currency,
      );
      return TransactionCommitResult(
        transaction: existing.first,
        updatedGoal: goal,
        progress: progress,
        wasDuplicate: true,
      );
    }

    final previousProgress = engine.computeGoalProgress(
      savedMinor: goal.savedMinor,
      targetMinor: goal.targetMinor,
      currency: goal.currency,
    );

    final validated = engine.validateTransaction(
      rawAmount: rawAmount,
      kind: kind,
      goalCurrency: goal.currency,
      requestedCurrency: requestedCurrency,
      currentSavedMinor: goal.savedMinor,
      targetMinor: goal.targetMinor,
      rawNote: rawNote,
    );

    final now = timestamp ?? DateTime.now();
    final tx = SavingsTransaction(
      id: SavingsGoal.generateId(),
      goalId: goalId,
      kind: validated.kind,
      amountMinor: validated.amountMinor.toInt(),
      currency: validated.currency,
      note: validated.normalizedNote,
      createdAt: now,
      idempotencyKey: idempotencyKey,
    );
    _entries.add(tx);

    final updated = _goalsRepo._updateSavedBalance(
      goalId,
      validated.resultingProgress.savedMinor.toInt(),
      now,
    );

    return TransactionCommitResult(
      transaction: tx,
      updatedGoal: updated,
      progress: validated.resultingProgress,
      previousProgress: previousProgress,
      wasDuplicate: false,
    );
  }

  @override
  Future<TransactionCommitResult> recordCrossCurrencyDeposit({
    required String goalId,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required ExchangeRateSnapshot rateSnapshot,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) => recordCrossCurrencyTransaction(
    kind: TransactionKindDto.deposit,
    goalId: goalId,
    rawAmount: rawAmount,
    originalCurrency: originalCurrency,
    rateSnapshot: rateSnapshot,
    rawNote: rawNote,
    idempotencyKey: idempotencyKey,
    engine: engine,
    timestamp: timestamp,
  );

  @override
  Future<TransactionCommitResult> recordCrossCurrencyTransaction({
    required TransactionKindDto kind,
    required String goalId,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required ExchangeRateSnapshot rateSnapshot,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) async {
    final goal = await _goalsRepo.getGoalById(goalId);
    if (goal == null) {
      throw StateError('Goal not found: $goalId');
    }

    final existing = _entries.where(
      (e) => e.goalId == goalId && e.idempotencyKey == idempotencyKey,
    );
    if (existing.isNotEmpty) {
      final progress = engine.computeGoalProgress(
        savedMinor: goal.savedMinor,
        targetMinor: goal.targetMinor,
        currency: goal.currency,
      );
      return TransactionCommitResult(
        transaction: existing.first,
        updatedGoal: goal,
        progress: progress,
        wasDuplicate: true,
      );
    }

    final previousProgress = engine.computeGoalProgress(
      savedMinor: goal.savedMinor,
      targetMinor: goal.targetMinor,
      currency: goal.currency,
    );

    final validated = engine.validateCrossCurrencyTransaction(
      kind: kind,
      rawAmount: rawAmount,
      originalCurrency: originalCurrency,
      goalCurrency: goal.currency,
      currentSavedMinor: goal.savedMinor,
      targetMinor: goal.targetMinor,
      rateNumerator: rateSnapshot.rateNumerator,
      rateDenominator: rateSnapshot.rateDenominator,
      rawNote: rawNote,
    );

    final now = timestamp ?? DateTime.now();
    final tx = SavingsTransaction(
      id: SavingsGoal.generateId(),
      goalId: goalId,
      kind: kind,
      amountMinor: validated.convertedAmountMinor.toInt(),
      currency: validated.goalCurrency,
      note: validated.normalizedNote,
      createdAt: now,
      idempotencyKey: idempotencyKey,
      originalAmountMinor: validated.originalAmountMinor.toInt(),
      originalCurrency: validated.originalCurrency,
      rateNumerator: rateSnapshot.rateNumerator,
      rateDenominator: rateSnapshot.rateDenominator,
      rateDisplay: rateSnapshot.rateDisplay,
      rateProvider: rateSnapshot.providerLabel,
      rateEffectiveAt: rateSnapshot.effectiveAt,
      rateRetrievedAt: rateSnapshot.retrievedAt,
    );
    _entries.add(tx);

    final updated = _goalsRepo._updateSavedBalance(
      goalId,
      validated.resultingProgress.savedMinor.toInt(),
      now,
    );

    return TransactionCommitResult(
      transaction: tx,
      updatedGoal: updated,
      progress: validated.resultingProgress,
      previousProgress: previousProgress,
      wasDuplicate: false,
    );
  }

  @override
  Future<TransactionCommitResult> reverseTransaction({
    required String goalId,
    required String targetTransactionId,
    String? rawNote,
    required String idempotencyKey,
    required SavingsCalculationEngine engine,
    DateTime? timestamp,
  }) async {
    final goal = await _goalsRepo.getGoalById(goalId);
    if (goal == null) {
      throw StateError('Goal not found: $goalId');
    }

    final existing = _entries.where(
      (e) => e.goalId == goalId && e.idempotencyKey == idempotencyKey,
    );
    if (existing.isNotEmpty) {
      final progress = engine.computeGoalProgress(
        savedMinor: goal.savedMinor,
        targetMinor: goal.targetMinor,
        currency: goal.currency,
      );
      return TransactionCommitResult(
        transaction: existing.first,
        updatedGoal: goal,
        progress: progress,
        wasDuplicate: true,
      );
    }

    final ledger = await listChronologicalForGoal(goalId);
    final plan = engine.planTransactionReversal(
      goalId: goalId,
      targetMinor: goal.targetMinor,
      goalCurrency: goal.currency,
      entries: ledger.map((e) => e.toLedgerEntryDto()).toList(growable: false),
      targetTransactionId: targetTransactionId,
    );

    final now = timestamp ?? DateTime.now();
    final tx = SavingsTransaction(
      id: SavingsGoal.generateId(),
      goalId: goalId,
      kind: plan.reversalKind,
      amountMinor: plan.amountMinor.toInt(),
      currency: plan.currency,
      note: rawNote,
      createdAt: now,
      reversedTransactionId: plan.targetTransactionId,
      idempotencyKey: idempotencyKey,
    );
    _entries.add(tx);

    final updated = _goalsRepo._updateSavedBalance(
      goalId,
      plan.resultingProgress.savedMinor.toInt(),
      now,
    );

    return TransactionCommitResult(
      transaction: tx,
      updatedGoal: updated,
      progress: plan.resultingProgress,
      wasDuplicate: false,
    );
  }

  @override
  Future<void> reconcileGoalBalances(SavingsCalculationEngine engine) async {}
}

class _InMemoryExchangeRateCache implements ExchangeRateCache {
  List<ExchangeRateSnapshot> _snapshots = const <ExchangeRateSnapshot>[];

  @override
  Future<List<ExchangeRateSnapshot>> loadAll() async => _snapshots;

  @override
  Future<ExchangeRateSnapshot?> getPair(
    CurrencyDto source,
    CurrencyDto target,
  ) async {
    for (final s in _snapshots) {
      if (s.sourceCurrency == source && s.targetCurrency == target) {
        return s;
      }
    }
    return null;
  }

  @override
  Future<void> saveAll(List<ExchangeRateSnapshot> snapshots) async {
    _snapshots = List<ExchangeRateSnapshot>.unmodifiable(snapshots);
  }
}

class _NoopExchangeRateProvider implements ExchangeRateProvider {
  const _NoopExchangeRateProvider();

  @override
  String get providerId => 'noop';

  @override
  String get providerLabel => 'Нет источника';

  @override
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  ) async {
    throw const ExchangeRateFetchException(
      'Нет подключения к сети. Используйте локальный кэш или повторите позже.',
    );
  }
}

class _NoopExportLocationPicker implements ExportLocationPicker {
  const _NoopExportLocationPicker();

  @override
  Future<String?> pickSavePath(String suggestedName) async => null;
}

class _NoopGoalImageStore implements GoalImageStore {
  const _NoopGoalImageStore();

  @override
  Future<String> importFromSourcePath(String sourcePath) async => sourcePath;

  @override
  Future<File?> resolveReadableFile(String? managedRef) async => null;

  @override
  Future<void> deleteManagedImage(String managedRef) async {}
}
