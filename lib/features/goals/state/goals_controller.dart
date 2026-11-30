import 'package:flutter/foundation.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:nexus_pig/features/goals/domain/goal_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show CurrencyDto, GoalInputDto, GoalProgressDto, PortfolioSummaryDto;

/// Local-first state controller coordinating goals persistence, managed images,
/// and Rust-backed savings validation & calculations.
class GoalsController extends ChangeNotifier {
  GoalsController({
    required this.repository,
    required this.imageStore,
    required this.engine,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Maximum allowed deadline horizon in years from today.
  static const int maxDeadlineHorizonYears = 25;

  /// Local persistence repository for savings goals.
  final GoalsRepository repository;

  /// App-managed image store for resolving readable goal cover files.
  final GoalImageStore imageStore;

  /// Rust-backed savings calculation & validation engine.
  final SavingsCalculationEngine engine;

  final DateTime Function() _clock;

  bool _isLoading = false;
  String? _loadError;
  List<SavingsGoal> _goals = const <SavingsGoal>[];
  bool _isDemoPreviewActive = false;
  bool _disposed = false;

  /// Whether an asynchronous load from local storage is in flight.
  bool get isLoading => _isLoading;

  /// User-facing error message if the last [load] failed, else `null`.
  String? get loadError => _loadError;

  /// Immutable list of persisted user goals (featured first, then newest).
  List<SavingsGoal> get goals => List<SavingsGoal>.unmodifiable(_goals);

  /// Whether the user has at least one real persisted goal.
  bool get hasGoals => _goals.isNotEmpty;

  /// Whether the user explicitly enabled demo preview mode from Empty State.
  ///
  /// Always `false` when at least one real goal exists.
  bool get isDemoPreviewActive => _goals.isEmpty && _isDemoPreviewActive;

  /// Currently featured goal, falling back to the first goal if any exist.
  SavingsGoal? get featuredGoal {
    if (_goals.isEmpty) {
      return null;
    }
    for (final goal in _goals) {
      if (goal.isFeatured) {
        return goal;
      }
    }
    return _goals.first;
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
            targetMinor: goal.targetMinor,
            savedMinor: goal.savedMinor,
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

  /// Loads all persisted goals from local SQLite storage.
  Future<void> load() async {
    _isLoading = true;
    _loadError = null;
    _notifySafely();

    try {
      final loaded = await repository.listGoals();
      _goals = loaded;
      if (_goals.isNotEmpty) {
        _isDemoPreviewActive = false;
      }
    } catch (error) {
      _loadError = 'Не удалось загрузить сохранённые цели: $error';
    } finally {
      _isLoading = false;
      _notifySafely();
    }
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
  }) async {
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
      importedImageRef = await imageStore.importFromSourcePath(
        sourceImagePath,
      );
    }

    final now = _clock();
    final newGoal = SavingsGoal(
      id: generateGoalId(),
      name: preview.normalizedName,
      targetMinor: preview.targetMinor,
      savedMinor: 0, // Stage 02 invariant: zero invented contributions.
      currency: preview.currency,
      deadline: normalizedDeadline,
      imagePath: importedImageRef,
      isFeatured: makeFeatured || _goals.isEmpty,
      createdAt: now,
      updatedAt: now,
    );

    // 4. Persist to SQLite; roll back managed image on any write failure.
    final SavingsGoal persisted;
    try {
      persisted = await repository.createGoal(newGoal);
    } catch (_) {
      if (importedImageRef != null) {
        await _safeDeleteImage(importedImageRef);
      }
      rethrow;
    }

    // 5. Reload authoritative ordered list and exit demo preview.
    _goals = await repository.listGoals();
    _isDemoPreviewActive = false;
    _loadError = null;
    _notifySafely();

    return persisted;
  }

  /// Validates updates via Rust, safely handles keep/replace/remove image
  /// lifecycle, and updates the goal atomically in SQLite.
  Future<SavingsGoal> updateGoal({
    required SavingsGoal existing,
    required String rawName,
    required String rawTargetAmount,
    required CurrencyDto currency,
    DateTime? deadline,
    String? newSourceImagePath,
    bool removeImage = false,
    bool? isFeatured,
  }) async {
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

    final updatedCandidate = existing.copyWith(
      name: normalizedName,
      targetMinor: targetMinor,
      currency: currency,
      deadline: normalizedDeadline,
      clearDeadline: normalizedDeadline == null,
      imagePath: nextImageRef,
      clearImagePath: nextImageRef == null,
      isFeatured: isFeatured ?? existing.isFeatured,
      updatedAt: _clock(),
    );

    // 4. Persist DB update; roll back newly imported copy if DB update fails.
    final SavingsGoal persisted;
    try {
      persisted = await repository.updateGoal(updatedCandidate);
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

    _goals = await repository.listGoals();
    _isDemoPreviewActive = false;
    _loadError = null;
    _notifySafely();

    return persisted;
  }

  /// Deletes the goal matching [id] from SQLite, promotes the next featured
  /// goal if needed, and removes its managed image if unreferenced.
  Future<void> deleteGoal(String id) async {
    final existing = await repository.getGoalById(id);
    final oldImageRef = existing?.imagePath;

    await repository.deleteGoal(id);

    if (oldImageRef != null) {
      final remainingRefs = await repository.countImageReferences(oldImageRef);
      if (remainingRefs == 0) {
        await _safeDeleteImage(oldImageRef);
      }
    }

    _goals = await repository.listGoals();
    if (_goals.isNotEmpty) {
      _isDemoPreviewActive = false;
    }
    _loadError = null;
    _notifySafely();
  }

  /// Marks the goal with [id] as the sole featured goal.
  Future<void> setFeaturedGoal(String id) async {
    await repository.setFeaturedGoal(id);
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

  DateTime? _validateAndNormalizeDeadline(DateTime? deadline) {
    if (deadline == null) {
      return null;
    }

    final normalized = SavingsGoal.normalizeDateOnly(deadline);
    final now = _clock();
    final today = DateTime.utc(now.year, now.month, now.day);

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
