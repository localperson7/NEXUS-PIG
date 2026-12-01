import 'package:flutter/foundation.dart';
import 'package:nexus_pig/core/platform/platform_int.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:nexus_pig/features/goals/domain/goal_lifecycle.dart';
import 'package:nexus_pig/features/goals/domain/goal_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/features/savings/domain/transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show
        CurrencyDto,
        GoalInputDto,
        GoalProgressDto,
        PortfolioSummaryDto,
        TransactionKindDto;

/// Local-first state controller coordinating goals persistence, auditable
/// transaction ledger, managed images, and Rust-backed savings calculations.
class GoalsController extends ChangeNotifier {
  GoalsController({
    required this.repository,
    required this.imageStore,
    required this.engine,
    this.transactionsRepository,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Maximum allowed deadline horizon in years from today.
  static const int maxDeadlineHorizonYears = 25;

  /// Number of recent transactions cached per goal for quick UI inspection.
  static const int recentTransactionsCacheLimit = 20;

  /// Local persistence repository for savings goals.
  final GoalsRepository repository;

  /// Optional Stage 03 append-only transaction ledger repository.
  final TransactionsRepository? transactionsRepository;

  /// App-managed image store for resolving readable goal cover files.
  final GoalImageStore imageStore;

  /// Rust-backed savings calculation & validation engine.
  final SavingsCalculationEngine engine;

  final DateTime Function() _clock;

  /// Device calendar day shared by the deadline form and its validation.
  DateTime get currentCalendarDate => SavingsGoal.normalizeDateOnly(_clock());

  bool _isLoading = false;
  String? _loadError;
  List<SavingsGoal> _goals = const <SavingsGoal>[];
  final Map<String, List<SavingsTransaction>> _recentByGoal =
      <String, List<SavingsTransaction>>{};
  final Map<String, Set<String>> _reversedIdsByGoal = <String, Set<String>>{};
  final Set<String> _goalsWithTransactions = <String>{};
  bool _isDemoPreviewActive = false;
  String? _celebrationHeldGoalId;
  bool _disposed = false;

  /// Whether an asynchronous load from local storage is in flight.
  bool get isLoading => _isLoading;

  /// User-facing error message if the last [load] failed, else `null`.
  String? get loadError => _loadError;

  /// Immutable list of persisted user goals (featured first, then newest).
  List<SavingsGoal> get goals => List<SavingsGoal>.unmodifiable(_goals);

  /// Unfinished persisted goals (`savedMinor < targetMinor`).
  List<SavingsGoal> get activeGoals => GoalLifecycle.activeGoals(_goals);

  /// Completed persisted goals (`savedMinor >= targetMinor`).
  List<SavingsGoal> get completedGoals => GoalLifecycle.completedGoals(_goals);

  /// Whether the user has at least one real persisted goal.
  bool get hasGoals => _goals.isNotEmpty;

  /// Whether at least one persisted goal is still unfinished.
  bool get hasActiveGoals => _goals.any(GoalLifecycle.isActive);

  /// Whether at least one goal exists and every persisted goal is completed.
  bool get allGoalsCompleted => _goals.isNotEmpty && !hasActiveGoals;

  /// Goal ID temporarily held on Home until Goal Celebration is dismissed.
  String? get celebrationHeldGoalId => _celebrationHeldGoalId;

  /// Whether the user explicitly enabled demo preview mode from Empty State.
  ///
  /// Always `false` when at least one real goal exists.
  bool get isDemoPreviewActive => _goals.isEmpty && _isDemoPreviewActive;

  /// Currently featured unfinished goal (or the goal temporarily held during
  /// Goal Celebration). Returns `null` when no unfinished goals exist and no
  /// celebration hold is active.
  SavingsGoal? get featuredGoal {
    if (_goals.isEmpty) {
      return null;
    }
    final heldId = _celebrationHeldGoalId;
    if (heldId != null) {
      for (final goal in _goals) {
        if (goal.id == heldId) {
          return goal;
        }
      }
    }
    for (final goal in _goals) {
      if (goal.isFeatured && goal.isActive) {
        return goal;
      }
    }
    return GoalLifecycle.selectBestActiveGoal(
      _goals,
      today: currentCalendarDate,
    );
  }

  /// Whether persisted goals span more than one currency.
  bool get hasMixedCurrencies {
    if (_goals.length < 2) {
      return false;
    }
    final firstCurrency = _goals.first.currency;
    for (var i = 1; i < _goals.length; i++) {
      if (_goals[i].currency != firstCurrency) {
        return true;
      }
    }
    return false;
  }

  /// Computes exact progress for [goal] using the Rust calculation engine.
  GoalProgressDto progressForGoal(SavingsGoal goal) {
    return engine.computeGoalProgress(
      savedMinor: goal.savedMinor,
      targetMinor: goal.targetMinor,
      currency: goal.currency,
    );
  }

  /// Returns how many persisted goals match [currency].
  int sameCurrencyGoalCount(CurrencyDto currency) {
    var count = 0;
    for (final goal in _goals) {
      if (goal.currency == currency) {
        count++;
      }
    }
    return count;
  }

  /// Computes a Rust-backed portfolio summary strictly over goals whose
  /// currency matches [currency].
  ///
  /// Never converts or mixes currencies. Returns `null` if no goals match.
  PortfolioSummaryDto? sameCurrencySummary(CurrencyDto currency) {
    final matchingInputs = <GoalInputDto>[
      for (final goal in _goals)
        if (goal.currency == currency)
          GoalInputDto(
            targetMinor: toPlatformInt64(goal.targetMinor),
            savedMinor: toPlatformInt64(goal.savedMinor),
            currency: goal.currency,
          ),
    ];

    if (matchingInputs.isEmpty) {
      return null;
    }

    return engine.computePortfolioSummary(
      goals: matchingInputs,
      currency: currency,
    );
  }

  /// Returns cached recent transactions for [goalId], ordered newest first.
  List<SavingsTransaction> recentTransactionsForGoal(String goalId) {
    final cached = _recentByGoal[goalId];
    if (cached == null || cached.isEmpty) {
      return const <SavingsTransaction>[];
    }
    return List<SavingsTransaction>.unmodifiable(cached);
  }

  /// Returns `true` if [transactionId] for [goalId] has already been reversed.
  bool isTransactionReversed(String goalId, String transactionId) {
    return _reversedIdsByGoal[goalId]?.contains(transactionId) ?? false;
  }

  /// Returns `true` if [goalId] has at least one ledger entry.
  bool hasTransactionsForGoal(String goalId) {
    return _goalsWithTransactions.contains(goalId);
  }

  /// Reconciles goal balances from the ledger (when configured) and loads all
  /// persisted goals and recent transactions from local SQLite storage.
  Future<void> load() async {
    _isLoading = true;
    _loadError = null;
    _notifySafely();

    try {
      final txRepo = transactionsRepository;
      if (txRepo != null) {
        await txRepo.reconcileGoalBalances(engine);
      }

      await repository.reconcileFeaturedGoal(
        today: currentCalendarDate,
        holdFeaturedGoalId: _celebrationHeldGoalId,
      );

      final loaded = await repository.listGoals();
      _goals = loaded;
      if (_goals.isNotEmpty) {
        _isDemoPreviewActive = false;
      }

      await _refreshAllTransactionsCaches();
    } on GoalValidationException catch (error) {
      _loadError = error.message;
    } catch (_) {
      _loadError = 'Не удалось загрузить сохранённые цели. Попробуйте ещё раз.';
    } finally {
      _isLoading = false;
      _notifySafely();
    }
  }

  /// Releases the temporary celebration hold on Home and persists automatic
  /// featured-goal rotation to the highest-priority remaining active goal (or
  /// clears featured status when every goal is completed).
  Future<void> completeCelebrationRotation({String? completedGoalId}) async {
    if (_disposed) return;
    if (completedGoalId == null || _celebrationHeldGoalId == completedGoalId) {
      _celebrationHeldGoalId = null;
    }
    _notifySafely();
    await repository.reconcileFeaturedGoal(
      today: currentCalendarDate,
      holdFeaturedGoalId: _celebrationHeldGoalId,
    );
    if (_disposed) return;
    _goals = await repository.listGoals();
    _loadError = null;
    _notifySafely();
  }

  bool get supportsFutureMe => repository is FutureMeGoalsRepository;

  Future<FutureMeLetter?> readFutureMeForEditing(String goalId) =>
      _futureMeRepository.readLetterForEditing(goalId);

  Future<FutureMeLetter?> revealFutureMe(String goalId) async {
    final letter = await _futureMeRepository.revealLetter(goalId, _clock());
    if (letter != null) {
      _goals = await repository.listGoals();
      _notifySafely();
    }
    return letter;
  }

  FutureMeGoalsRepository get _futureMeRepository =>
      repository as FutureMeGoalsRepository;

  FutureMeEdit? _validateLetterEdit(FutureMeEdit? edit) {
    if (edit == null) return null;
    if (!supportsFutureMe) {
      throw const GoalValidationException(
        'Письмо доступно при локальном хранении.',
      );
    }
    final body = edit.body?.trim();
    if (body == null || body.isEmpty) return const FutureMeEdit(null);
    if (body.characters.length > FutureMeLetter.maxLength ||
        body.contains(String.fromCharCode(0))) {
      throw const GoalValidationException(
        'Проверьте текст письма. Максимум 1000 символов.',
      );
    }
    return FutureMeEdit(body);
  }

  /// Validates via Rust, imports optional image, and persists a new goal with
  /// `savedMinor == 0`.
  ///
  /// Rolls back any newly imported managed image if database persistence fails.
  Future<SavingsGoal> createGoal({
    required String rawName,
    required String rawTargetAmount,
    required CurrencyDto currency,
    DateTime? deadline,
    String? sourceImagePath,
    bool makeFeatured = false,
    FutureMeEdit? futureMe,
  }) async {
    final letterEdit = _validateLetterEdit(futureMe);
    // 1. Validate name and target amount strictly through Rust first.
    final preview = engine.validateAndPreviewNewGoal(
      rawName: rawName,
      rawTargetAmount: rawTargetAmount,
      currency: currency,
    );

    // 2. Validate optional deadline.
    final normalizedDeadline = _validateAndNormalizeDeadline(deadline);

    // 3. Import image into app-managed storage if provided.
    String? importedImageRef;
    if (sourceImagePath != null && sourceImagePath.trim().isNotEmpty) {
      importedImageRef = await imageStore.importFromSourcePath(sourceImagePath);
    }

    final now = _clock();
    final newGoal = SavingsGoal(
      id: SavingsGoal.generateId(),
      name: preview.normalizedName,
      targetMinor: preview.targetMinor.toInt(),
      savedMinor: 0, // New goals always start with zero invented savings.
      currency: preview.currency,
      deadline: normalizedDeadline,
      imagePath: importedImageRef,
      isFeatured: makeFeatured || !hasActiveGoals,
      createdAt: now,
      updatedAt: now,
    );

    // 4. Persist to SQLite; roll back managed image on any write failure.
    final SavingsGoal persisted;
    try {
      persisted = letterEdit == null
          ? await repository.createGoal(newGoal)
          : await _futureMeRepository.createGoalWithLetter(newGoal, letterEdit);
    } catch (_) {
      if (importedImageRef != null) {
        await _safeDeleteImage(importedImageRef);
      }
      rethrow;
    }

    // 5. Reload authoritative ordered list and exit demo preview.
    _goals = await repository.listGoals();
    _recentByGoal[persisted.id] = const <SavingsTransaction>[];
    _reversedIdsByGoal[persisted.id] = <String>{};
    _goalsWithTransactions.remove(persisted.id);
    _isDemoPreviewActive = false;
    _loadError = null;
    _notifySafely();

    return persisted;
  }

  /// Validates updates via Rust, protects ledger currency consistency, safely
  /// handles keep/replace/remove image lifecycle, and updates the goal in SQLite.
  Future<SavingsGoal> updateGoal({
    required SavingsGoal existing,
    required String rawName,
    required String rawTargetAmount,
    required CurrencyDto currency,
    DateTime? deadline,
    String? newSourceImagePath,
    bool removeImage = false,
    bool? isFeatured,
    FutureMeEdit? futureMe,
  }) async {
    final letterEdit = _validateLetterEdit(futureMe);
    // 0. Block currency changes on goals that already have ledger entries.
    if (currency != existing.currency) {
      var hasEntries =
          existing.savedMinor > 0 || hasTransactionsForGoal(existing.id);
      if (!hasEntries && transactionsRepository != null) {
        final recent = await transactionsRepository!.listRecentForGoal(
          existing.id,
          limit: 1,
        );
        hasEntries = recent.isNotEmpty;
      }
      if (hasEntries) {
        throw const GoalValidationException(
          'Нельзя изменить валюту цели с операциями. '
          'Конвертация валют появится на Этапе 04',
        );
      }
    }

    // 1. Validate name and target amount strictly through Rust.
    final normalizedName = engine.validateGoalName(rawName);
    final targetMinor = engine.parseTargetAmount(rawTargetAmount, currency);

    // 2. Validate optional deadline (allow keeping an unchanged past deadline).
    final normalizedInputDeadline = deadline == null
        ? null
        : SavingsGoal.normalizeDateOnly(deadline);
    final unchangedExistingDeadline =
        normalizedInputDeadline != null &&
        existing.deadline != null &&
        normalizedInputDeadline == existing.deadline;
    final normalizedDeadline = unchangedExistingDeadline
        ? existing.deadline
        : _validateAndNormalizeDeadline(deadline);

    // 3. Prepare managed image replacement BEFORE database update.
    final oldImageRef = existing.imagePath;
    String? nextImageRef = oldImageRef;
    String? newlyImportedRef;

    if (newSourceImagePath != null && newSourceImagePath.trim().isNotEmpty) {
      newlyImportedRef = await imageStore.importFromSourcePath(
        newSourceImagePath,
      );
      nextImageRef = newlyImportedRef;
    } else if (removeImage) {
      nextImageRef = null;
    }

    final willBeCompleted = existing.savedMinor >= targetMinor;
    final desiredFeatured = willBeCompleted
        ? false
        : (isFeatured ?? existing.isFeatured);

    final updatedCandidate = existing.copyWith(
      name: normalizedName,
      targetMinor: targetMinor,
      currency: currency,
      deadline: normalizedDeadline,
      clearDeadline: normalizedDeadline == null,
      imagePath: nextImageRef,
      clearImagePath: nextImageRef == null,
      isFeatured: desiredFeatured,
      updatedAt: _clock(),
    );

    // 4. Persist DB update; roll back newly imported copy if DB update fails.
    final SavingsGoal persisted;
    try {
      persisted = letterEdit == null
          ? await repository.updateGoal(updatedCandidate)
          : await _futureMeRepository.updateGoalWithLetter(
              updatedCandidate,
              letterEdit,
            );
    } catch (_) {
      if (newlyImportedRef != null) {
        await _safeDeleteImage(newlyImportedRef);
      }
      rethrow;
    }

    // 5. ONLY AFTER DB update succeeds, clean up the replaced/removed old image
    //    if no remaining goals reference it.
    if (oldImageRef != null && oldImageRef != nextImageRef) {
      final remainingRefs = await repository.countImageReferences(oldImageRef);
      if (remainingRefs == 0) {
        await _safeDeleteImage(oldImageRef);
      }
    }

    await repository.reconcileFeaturedGoal(
      today: currentCalendarDate,
      holdFeaturedGoalId: _celebrationHeldGoalId,
    );
    _goals = await repository.listGoals();
    _isDemoPreviewActive = false;
    _loadError = null;
    _notifySafely();

    return persisted;
  }

  /// Records a deposit into [goalId] through the Rust-validated append-only
  /// transaction ledger.
  ///
  /// When [deferFeaturedRotation] is `true` and this deposit completes the
  /// currently featured goal, the completed goal stays held on Home until
  /// [completeCelebrationRotation] is called after Goal Celebration dismissal.
  Future<TransactionCommitResult> recordDeposit({
    required String goalId,
    required String rawAmount,
    CurrencyDto? requestedCurrency,
    String? rawNote,
    String? idempotencyKey,
    bool deferFeaturedRotation = false,
  }) {
    return _recordLedgerTransaction(
      goalId: goalId,
      kind: TransactionKindDto.deposit,
      rawAmount: rawAmount,
      requestedCurrency: requestedCurrency,
      rawNote: rawNote,
      idempotencyKey: idempotencyKey,
      deferFeaturedRotation: deferFeaturedRotation,
    );
  }

  /// Records a withdrawal from [goalId] through the Rust-validated append-only
  /// transaction ledger.
  Future<TransactionCommitResult> recordWithdrawal({
    required String goalId,
    required String rawAmount,
    CurrencyDto? requestedCurrency,
    String? rawNote,
    String? idempotencyKey,
  }) {
    return _recordLedgerTransaction(
      goalId: goalId,
      kind: TransactionKindDto.withdrawal,
      rawAmount: rawAmount,
      requestedCurrency: requestedCurrency,
      rawNote: rawNote,
      idempotencyKey: idempotencyKey,
    );
  }

  /// Records a cross-currency deposit into [goalId] using the confirmed
  /// [rateSnapshot], converting and locking the exact historical accounting
  /// amount via Rust.
  Future<TransactionCommitResult> recordCrossCurrencyDeposit({
    required String goalId,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required ExchangeRateSnapshot rateSnapshot,
    String? rawNote,
    String? idempotencyKey,
    bool deferFeaturedRotation = false,
  }) => recordCrossCurrencyTransaction(
    kind: TransactionKindDto.deposit,
    goalId: goalId,
    rawAmount: rawAmount,
    originalCurrency: originalCurrency,
    rateSnapshot: rateSnapshot,
    rawNote: rawNote,
    idempotencyKey: idempotencyKey,
    deferFeaturedRotation: deferFeaturedRotation,
  );

  /// Records a deposit or withdrawal entered in [originalCurrency] using the
  /// confirmed [rateSnapshot]. Rust converts it once, and the ledger keeps the
  /// original amount, the accounting amount and the exact rate snapshot.
  Future<TransactionCommitResult> recordCrossCurrencyTransaction({
    required TransactionKindDto kind,
    required String goalId,
    required String rawAmount,
    required CurrencyDto originalCurrency,
    required ExchangeRateSnapshot rateSnapshot,
    String? rawNote,
    String? idempotencyKey,
    bool deferFeaturedRotation = false,
  }) async {
    final txRepo = _requireTransactionsRepository();
    final effectiveKey = _resolveIdempotencyKey(idempotencyKey);
    final previousFeaturedId = featuredGoal?.id;

    final result = await txRepo.recordCrossCurrencyTransaction(
      kind: kind,
      goalId: goalId,
      rawAmount: rawAmount,
      originalCurrency: originalCurrency,
      rateSnapshot: rateSnapshot,
      rawNote: rawNote,
      idempotencyKey: effectiveKey,
      engine: engine,
      timestamp: _clock(),
    );

    await _finalizeTransactionLifecycle(
      result: result,
      goalId: goalId,
      previousFeaturedId: previousFeaturedId,
      deferFeaturedRotation: deferFeaturedRotation,
    );

    return result;
  }

  /// Appends an auditable compensating reversal for [targetTransactionId] in
  /// [goalId].
  Future<TransactionCommitResult> reverseTransaction({
    required String goalId,
    required String targetTransactionId,
    String? rawNote,
    String? idempotencyKey,
  }) async {
    final txRepo = _requireTransactionsRepository();
    final effectiveKey = _resolveIdempotencyKey(idempotencyKey);
    final previousFeaturedId = featuredGoal?.id;

    final result = await txRepo.reverseTransaction(
      goalId: goalId,
      targetTransactionId: targetTransactionId,
      rawNote: rawNote,
      idempotencyKey: effectiveKey,
      engine: engine,
      timestamp: _clock(),
    );

    await _finalizeTransactionLifecycle(
      result: result,
      goalId: goalId,
      previousFeaturedId: previousFeaturedId,
      deferFeaturedRotation: false,
    );

    return result;
  }

  /// Deletes the goal matching [id] from SQLite (cascading its ledger rows),
  /// promotes the next highest-priority unfinished goal if needed, and removes
  /// its managed image if unreferenced.
  Future<void> deleteGoal(String id) async {
    final existing = await repository.getGoalById(id);
    final oldImageRef = existing?.imagePath;
    if (_celebrationHeldGoalId == id) {
      _celebrationHeldGoalId = null;
    }

    await repository.deleteGoal(id, today: currentCalendarDate);

    if (oldImageRef != null) {
      final remainingRefs = await repository.countImageReferences(oldImageRef);
      if (remainingRefs == 0) {
        await _safeDeleteImage(oldImageRef);
      }
    }

    _recentByGoal.remove(id);
    _reversedIdsByGoal.remove(id);
    _goalsWithTransactions.remove(id);

    _goals = await repository.listGoals();
    if (_goals.isNotEmpty) {
      _isDemoPreviewActive = false;
    }
    _loadError = null;
    _notifySafely();
  }

  /// Marks the unfinished goal with [id] as the sole featured goal.
  Future<void> setFeaturedGoal(String id) async {
    await repository.setFeaturedGoal(id);
    _celebrationHeldGoalId = null;
    _goals = await repository.listGoals();
    _loadError = null;
    _notifySafely();
  }

  /// Toggles Empty State demo preview mode.
  ///
  /// Ignored (kept `false`) whenever real user goals exist so demo and real
  /// goals are never mixed.
  void setDemoPreview(bool active) {
    final nextValue = _goals.isEmpty ? active : false;
    if (_isDemoPreviewActive == nextValue) {
      return;
    }
    _isDemoPreviewActive = nextValue;
    _notifySafely();
  }

  Future<TransactionCommitResult> _recordLedgerTransaction({
    required String goalId,
    required TransactionKindDto kind,
    required String rawAmount,
    required CurrencyDto? requestedCurrency,
    required String? rawNote,
    required String? idempotencyKey,
    bool deferFeaturedRotation = false,
  }) async {
    final txRepo = _requireTransactionsRepository();
    final effectiveCurrency =
        requestedCurrency ?? await _resolveGoalCurrency(goalId);
    final effectiveKey = _resolveIdempotencyKey(idempotencyKey);
    final previousFeaturedId = featuredGoal?.id;

    final result = await txRepo.recordTransaction(
      goalId: goalId,
      kind: kind,
      rawAmount: rawAmount,
      requestedCurrency: effectiveCurrency,
      rawNote: rawNote,
      idempotencyKey: effectiveKey,
      engine: engine,
      timestamp: _clock(),
    );

    await _finalizeTransactionLifecycle(
      result: result,
      goalId: goalId,
      previousFeaturedId: previousFeaturedId,
      deferFeaturedRotation: deferFeaturedRotation,
    );

    return result;
  }

  Future<void> _finalizeTransactionLifecycle({
    required TransactionCommitResult result,
    required String goalId,
    required String? previousFeaturedId,
    required bool deferFeaturedRotation,
  }) async {
    if (deferFeaturedRotation &&
        result.reachedGoal &&
        result.updatedGoal.id == previousFeaturedId) {
      _celebrationHeldGoalId = result.updatedGoal.id;
    }

    await repository.reconcileFeaturedGoal(
      today: currentCalendarDate,
      holdFeaturedGoalId: _celebrationHeldGoalId,
    );

    _goals = await repository.listGoals();
    await _refreshTransactionsCacheForGoal(goalId);
    _isDemoPreviewActive = false;
    _loadError = null;
    _notifySafely();
  }

  TransactionsRepository _requireTransactionsRepository() {
    final txRepo = transactionsRepository;
    if (txRepo == null) {
      throw StateError('Репозиторий операций не подключён к GoalsController.');
    }
    return txRepo;
  }

  Future<CurrencyDto> _resolveGoalCurrency(String goalId) async {
    for (final goal in _goals) {
      if (goal.id == goalId) {
        return goal.currency;
      }
    }
    final persisted = await repository.getGoalById(goalId);
    if (persisted == null) {
      throw StateError('Цель с идентификатором "$goalId" не найдена.');
    }
    return persisted.currency;
  }

  static String _resolveIdempotencyKey(String? idempotencyKey) {
    if (idempotencyKey == null || idempotencyKey.trim().isEmpty) {
      return SavingsGoal.generateId();
    }
    return idempotencyKey.trim();
  }

  Future<void> _refreshAllTransactionsCaches() async {
    _recentByGoal.clear();
    _reversedIdsByGoal.clear();
    _goalsWithTransactions.clear();

    if (transactionsRepository == null) {
      return;
    }

    for (final goal in _goals) {
      await _refreshTransactionsCacheForGoal(goal.id);
    }
  }

  Future<void> _refreshTransactionsCacheForGoal(String goalId) async {
    final txRepo = transactionsRepository;
    if (txRepo == null) {
      return;
    }

    final recent = await txRepo.listRecentForGoal(
      goalId,
      limit: recentTransactionsCacheLimit,
    );
    _recentByGoal[goalId] = recent;

    if (recent.isEmpty) {
      _reversedIdsByGoal[goalId] = <String>{};
      _goalsWithTransactions.remove(goalId);
      return;
    }

    _goalsWithTransactions.add(goalId);

    final reversedIds = <String>{};
    if (recent.length < recentTransactionsCacheLimit) {
      for (final tx in recent) {
        if (tx.reversedTransactionId != null) {
          reversedIds.add(tx.reversedTransactionId!);
        }
      }
    } else {
      final fullLedger = await txRepo.listChronologicalForGoal(goalId);
      for (final tx in fullLedger) {
        if (tx.reversedTransactionId != null) {
          reversedIds.add(tx.reversedTransactionId!);
        }
      }
    }
    _reversedIdsByGoal[goalId] = reversedIds;
  }

  DateTime? _validateAndNormalizeDeadline(DateTime? deadline) {
    if (deadline == null) {
      return null;
    }

    final normalized = SavingsGoal.normalizeDateOnly(deadline);
    final today = currentCalendarDate;

    if (normalized.isBefore(today)) {
      throw const GoalValidationException('Дедлайн не может быть в прошлом.');
    }

    final maxAllowedDate = DateTime.utc(
      today.year + maxDeadlineHorizonYears,
      today.month,
      today.day,
    );
    if (normalized.isAfter(maxAllowedDate)) {
      throw const GoalValidationException(
        'Дедлайн не может быть более чем на 25 лет вперёд.',
      );
    }

    return normalized;
  }

  Future<void> _safeDeleteImage(String managedRef) async {
    try {
      await imageStore.deleteManagedImage(managedRef);
    } catch (_) {
      // Never mask a committed database operation or original error.
    }
  }

  void _notifySafely() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
