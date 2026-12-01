import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:nexus_pig/core/platform/platform_int.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan.dart';
import 'package:nexus_pig/features/planner/domain/savings_planner_engine.dart';
import 'package:nexus_pig/features/planner/domain/savings_plan_repository.dart';
import 'package:nexus_pig/src/rust/api/planner.dart';

/// Keeps a draft separate from the saved revision and recalculates through Rust.
class SavingsPlannerController extends ChangeNotifier
    with WidgetsBindingObserver {
  SavingsPlannerController({
    required this.repository,
    required this.goalsController,
    required this.goalId,
    SavingsPlannerEngine? engine,
    DateTime Function()? clock,
  }) : _engine = engine ?? const RustSavingsPlannerEngine(),
       _clock = clock ?? DateTime.now {
    goalsController.addListener(_onGoalsChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(reload());
  }

  final SavingsPlanRepository repository;
  final GoalsController goalsController;
  final String goalId;
  final SavingsPlannerEngine _engine;
  final DateTime Function() _clock;

  SavingsPlanContext? _context;
  SavingsGoal? _goal;
  DateTime? _draftStart;
  DateTime? _draftDeadline;
  PlannerFrequencyDto _draftFrequency = PlannerFrequencyDto.weekly;
  bool _updateGoalDeadline = false;
  bool _editing = false;
  bool _loading = true;
  bool _saving = false;
  bool _disposed = false;
  String? _error;
  PlannerRecommendationDto? _recommendation;
  PlannerProgressDto? _progress;
  int _actualEventCount = 0;
  int _reloadSequence = 0;
  int _previewVersion = 0;
  DateTime? _calculatedDate;
  Timer? _dayTimer;

  SavingsGoal? get goal => _goal;
  SavedSavingsPlan? get plan => _context?.plan;
  bool get isLoading => _loading;
  bool get isSaving => _saving;
  bool get isEditing => _editing;
  bool get updateGoalDeadline => _updateGoalDeadline;
  String? get error => _error;
  DateTime get today => SavingsGoal.normalizeDateOnly(_clock());
  DateTime get startDate => _editing
      ? _draftStart ?? today
      : (hasCurrencyChange ? null : plan?.startDate) ?? today;
  DateTime? get deadline => _editing ? _draftDeadline : _effectiveDeadline;
  PlannerFrequencyDto get frequency =>
      _editing ? _draftFrequency : plan?.frequency ?? _draftFrequency;
  PlannerRecommendationDto? get recommendation => _recommendation;
  PlannerProgressDto? get progress => _progress;
  bool get hasActualTransactions => _actualEventCount > 0;
  int get previewVersion => _previewVersion;
  bool get hasCurrencyChange =>
      plan != null && plan!.currency != _context?.currency;
  bool get canSave =>
      _editing &&
      !_loading &&
      !_saving &&
      deadline != null &&
      !startDate.isAfter(deadline!) &&
      _recommendation?.isFeasible == true;

  DateTime? get _effectiveDeadline {
    final saved = plan;
    if (saved == null || hasCurrencyChange || saved.followsGoalDeadline) {
      return _context?.goalDeadline;
    }
    return saved.deadline;
  }

  String? get deadlineHint {
    final saved = plan;
    if (_editing || saved == null || hasCurrencyChange) return null;
    if (!saved.followsGoalDeadline) return 'Срок задан только для плана';
    if (_effectiveDeadline == null) {
      return 'Срок цели удалён. Укажите новый срок';
    }
    if (_effectiveDeadline != saved.deadline) {
      return 'Рекомендация рассчитана по новому сроку цели';
    }
    return null;
  }

  /// Returns the current balance remainder even before a deadline is picked.
  int get remainingMinor =>
      _recommendation?.remainingMinor.toInt() ??
      (_goal == null
          ? 0
          : goalsController.progressForGoal(_goal!).remainingMinor.toInt());

  SavingsGoal? _findGoal() {
    for (final candidate in goalsController.goals) {
      if (candidate.id == goalId) return candidate;
    }
    return null;
  }

  void _onGoalsChanged() {
    if (_saving || goalsController.isLoading) return;
    unawaited(reload());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(reload());
  }

  Future<void> reload() async {
    if (_disposed || _saving) return;
    final request = ++_reloadSequence;
    try {
      final loaded = await repository.load(goalId);
      if (_disposed || request != _reloadSequence) return;
      final wasUninitialized = _context == null;
      _context = loaded;
      final controllerGoal = _findGoal();
      _goal = SavingsGoal(
        id: loaded.goalId,
        name: loaded.goalName,
        targetMinor: loaded.targetMinor,
        savedMinor: loaded.savedMinor,
        currency: loaded.currency,
        deadline: loaded.goalDeadline,
        isFeatured: controllerGoal?.isFeatured ?? false,
        createdAt: controllerGoal?.createdAt ?? _clock(),
        updatedAt: controllerGoal?.updatedAt ?? _clock(),
      );
      if (wasUninitialized && loaded.plan == null) _beginDraft();
      _error = null;
      _calculate();
    } on SavingsPlanGoalNotFoundException {
      if (_disposed || request != _reloadSequence) return;
      _context = null;
      _goal = null;
      _recommendation = null;
      _progress = null;
      _error = 'Цель больше недоступна';
    } catch (_) {
      if (_disposed || request != _reloadSequence) return;
      _recommendation = null;
      _progress = null;
      _error = 'Не удалось загрузить план';
    } finally {
      if (!_disposed && request == _reloadSequence) {
        _loading = false;
        _scheduleDateRefresh();
        notifyListeners();
      }
    }
  }

  void edit() {
    if (_saving || _context == null || _editing) return;
    _beginDraft();
    _draftChanged();
  }

  void _beginDraft() {
    _draftStart = startDate;
    _draftDeadline = _effectiveDeadline;
    _draftFrequency = frequency;
    _updateGoalDeadline = false;
    _editing = true;
  }

  void cancelEdit() {
    if (_saving || plan == null) return;
    _editing = false;
    _updateGoalDeadline = false;
    _draftChanged();
  }

  void setFrequency(PlannerFrequencyDto value) {
    if (!_editing || _saving || _draftFrequency == value) return;
    _draftFrequency = value;
    _draftChanged();
  }

  void setStartDate(DateTime value) {
    if (!_editing || _saving) return;
    _draftStart = SavingsGoal.normalizeDateOnly(value);
    _draftChanged();
  }

  void setDeadline(DateTime value) {
    if (!_editing || _saving) return;
    _draftDeadline = SavingsGoal.normalizeDateOnly(value);
    if (_draftDeadline == _context?.goalDeadline) _updateGoalDeadline = false;
    _draftChanged();
  }

  void setUpdateGoalDeadline(bool value) {
    if (!_editing || _saving || _updateGoalDeadline == value) return;
    _updateGoalDeadline = value;
    _previewVersion++;
    notifyListeners();
  }

  void _draftChanged() {
    _error = null;
    try {
      _calculate();
    } catch (_) {
      // A rejected Rust calculation must not leave a stale preview savable.
      _recommendation = null;
      _progress = null;
      _error = 'Не удалось рассчитать план';
    }
    notifyListeners();
  }

  void _calculate() {
    final data = _context;
    if (data == null) return;
    _previewVersion++;
    final localToday = today;
    final until = deadline;
    final start = startDate;
    _calculatedDate = localToday;
    _recommendation = until == null
        ? null
        : _engine.calculatePlan(
            PlannerInputDto(
              targetMinor: toPlatformInt64(data.targetMinor),
              savedMinor: toPlatformInt64(data.savedMinor),
              currency: data.currency,
              today: plannerDateCode(localToday),
              startDate: plannerDateCode(start),
              deadline: plannerDateCode(until),
              frequency: frequency,
            ),
          );
    final saved = plan;
    if (saved == null || hasCurrencyChange) {
      _progress = null;
      _actualEventCount = 0;
      return;
    }
    final events = <PlannerTransactionDto>[];
    _actualEventCount = 0;
    for (final event in data.transactions) {
      final day = SavingsGoal.normalizeDateOnly(event.createdAt.toLocal());
      if (!day.isAfter(localToday)) _actualEventCount++;
      events.add(
        PlannerTransactionDto(
          date: plannerDateCode(day),
          deltaMinor: toPlatformInt64(event.deltaMinor),
        ),
      );
    }
    _progress = _engine.evaluatePlan(
      PlannerProgressInputDto(
        baseline: PlannerInputDto(
          targetMinor: toPlatformInt64(saved.baselineTargetMinor),
          savedMinor: toPlatformInt64(saved.baselineSavedMinor),
          currency: saved.currency,
          today: plannerDateCode(saved.baselineDate),
          startDate: plannerDateCode(saved.startDate),
          deadline: plannerDateCode(saved.deadline),
          frequency: saved.frequency,
        ),
        currentDate: plannerDateCode(localToday),
        currentTargetMinor: toPlatformInt64(data.targetMinor),
        currentSavedMinor: toPlatformInt64(data.savedMinor),
        transactions: events,
      ),
    );
  }

  Future<bool> save({int? confirmedPreviewVersion}) async {
    final data = _context;
    final until = _draftDeadline;
    if (!canSave || data == null || until == null) return false;
    final now = _clock();
    if (SavingsGoal.normalizeDateOnly(now) != _calculatedDate) {
      await reload();
      if (!_disposed) {
        _error = 'Наступил новый день. Проверьте обновлённый расчёт';
        notifyListeners();
      }
      return false;
    }
    final updateDeadline = _updateGoalDeadline && until != data.goalDeadline;
    if (updateDeadline && confirmedPreviewVersion != previewVersion) {
      _error = 'Расчёт изменился. Проверьте срок цели и подтвердите его снова';
      notifyListeners();
      return false;
    }
    _saving = true;
    _error = null;
    ++_reloadSequence;
    notifyListeners();
    var saved = false;
    try {
      await repository.save(
        expected: data,
        now: now,
        startDate: startDate,
        deadline: until,
        frequency: frequency,
        originalRegularMinor: _recommendation!.regularMinor.toInt(),
        updateGoalDeadline: updateDeadline,
      );
      saved = true;
      _editing = false;
      _updateGoalDeadline = false;
      if (updateDeadline && !_disposed) await goalsController.load();
    } on SavingsPlanConflictException {
      if (!_disposed) {
        _saving = false;
        await reload();
        _error =
            'Данные изменились. Проверьте новый расчёт и сохраните ещё раз';
      }
    } catch (_) {
      _error = 'Не удалось сохранить план';
    } finally {
      _saving = false;
      if (!_disposed) {
        if (saved) await reload();
        if (!_disposed) notifyListeners();
      }
    }
    return saved;
  }

  void _scheduleDateRefresh() {
    _dayTimer?.cancel();
    final now = _clock();
    final tomorrow = now.isUtc
        ? DateTime.utc(now.year, now.month, now.day + 1)
        : DateTime(now.year, now.month, now.day + 1);
    _dayTimer = Timer(tomorrow.difference(now), () => unawaited(reload()));
  }

  @override
  void dispose() {
    _disposed = true;
    _dayTimer?.cancel();
    goalsController.removeListener(_onGoalsChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
