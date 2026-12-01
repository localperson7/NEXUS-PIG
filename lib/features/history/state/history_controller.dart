import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/history/data/sqlite_history_repository.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/src/rust/api/history.dart';

/// Owns the current filters, pages and summary while the History tab is alive.
class HistoryController extends ChangeNotifier {
  HistoryController({
    required this.repository,
    required this.goalsController,
    this.pageSize = SqliteHistoryRepository.defaultPageSize,
    this.searchDebounce = const Duration(milliseconds: 220),
  }) {
    goalsController.addListener(_onLedgerChanged);
  }

  final SqliteHistoryRepository repository;
  final GoalsController goalsController;
  final int pageSize;
  final Duration searchDebounce;

  HistoryFilter _filter = const HistoryFilter();
  HistoryFilter? _displayedFilter;
  HistoryPeriod _period = HistoryPeriod.all;
  List<HistoryEntry> _entries = const [];
  List<CurrencyTotalsDto> _summary = const [];
  HistoryCursor? _cursor;
  Timer? _searchTimer;
  int _sequence = 0;
  bool _disposed = false;
  bool _started = false;
  bool _hasMore = false;
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _isSummarizing = false;
  bool _hasLoaded = false;
  bool _ledgerIsEmpty = true;
  String? _error;
  String? _nextPageError;

  HistoryFilter get filter => _filter;
  HistoryPeriod get period => _period;
  List<HistoryEntry> get entries => _entries;
  List<CurrencyTotalsDto> get summary => _summary;
  bool get isLoading => _isLoading;
  bool get isLoadingMore => _isLoadingMore;
  bool get isSummarizing => _isSummarizing;
  bool get hasLoaded => _hasLoaded;
  bool get ledgerIsEmpty => _ledgerIsEmpty;
  String? get error => _error;
  String? get nextPageError => _nextPageError;

  void _onLedgerChanged() {
    if (_started && !goalsController.isLoading) unawaited(refresh());
  }

  /// Re-resolves a relative period when returning to the tab on another day.
  void checkCalendarDate() {
    if (_resolvedFilter() != _filter) unawaited(refresh());
  }

  HistoryFilter _resolvedFilter() {
    final today = goalsController.currentCalendarDate;
    final start = _period.startOn(today);
    return start == null
        ? _filter
        : _filter.copyWith(
            from: start,
            to: DateTime(today.year, today.month, today.day),
          );
  }

  Future<void> refresh() async {
    if (_disposed) return;
    _started = true;
    _searchTimer?.cancel();
    final request = ++_sequence;
    bool isCurrent() => !_disposed && request == _sequence;
    final filter = _filter = _resolvedFilter();
    final filterChanged = _displayedFilter != filter;
    if (filterChanged) {
      _entries = const [];
      _hasLoaded = false;
    }
    _summary = const [];
    _isLoading = true;
    _isLoadingMore = false;
    _isSummarizing = true;
    _error = null;
    _nextPageError = null;
    notifyListeners();

    try {
      final page = await repository.loadPage(
        filter,
        pageSize: pageSize,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) return;
      final anyRows =
          page.entries.isNotEmpty ||
          (!filter.isDefault && await repository.hasAnyTransactions());
      if (!isCurrent()) return;
      _entries = page.entries;
      _cursor = page.nextCursor;
      _hasMore = page.hasMore;
      _displayedFilter = filter;
      _ledgerIsEmpty = !anyRows;
      _hasLoaded = true;
      _isLoading = false;
      notifyListeners();

      final summary = await repository.summarize(filter, isCurrent: isCurrent);
      if (isCurrent()) _summary = summary;
    } catch (_) {
      if (isCurrent()) {
        _error = _isLoading
            ? 'Не удалось загрузить историю'
            : 'Не удалось рассчитать итоги';
      }
    } finally {
      if (isCurrent()) {
        _isLoading = false;
        _isSummarizing = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadMore({bool retry = false}) async {
    if (_disposed ||
        !_hasMore ||
        _isLoading ||
        _isLoadingMore ||
        (_nextPageError != null && !retry)) {
      return;
    }
    final request = _sequence;
    bool isCurrent() => !_disposed && request == _sequence;
    _isLoadingMore = true;
    _nextPageError = null;
    notifyListeners();
    try {
      final page = await repository.loadPage(
        _displayedFilter!,
        cursor: _cursor,
        pageSize: pageSize,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) return;
      _entries = List.unmodifiable(<HistoryEntry>[
        ..._entries,
        ...page.entries,
      ]);
      _cursor = page.nextCursor;
      _hasMore = page.hasMore;
    } catch (_) {
      if (isCurrent()) {
        _nextPageError = 'Не удалось загрузить следующие операции';
      }
    } finally {
      if (isCurrent()) {
        _isLoadingMore = false;
        notifyListeners();
      }
    }
  }

  void setKind(HistoryKindFilter kind) => _apply(_filter.copyWith(kind: kind));

  void setGoal(String? goalId) =>
      _apply(_filter.copyWith(goalId: goalId, clearGoal: goalId == null));

  void setPeriod(HistoryPeriod period) {
    if (period == _period || period == HistoryPeriod.custom) return;
    _period = period;
    _filter = _filter.copyWith(clearDates: true);
    unawaited(refresh());
  }

  void setCustomRange(DateTime from, DateTime to) {
    _period = HistoryPeriod.custom;
    _apply(_filter.copyWith(from: from, to: to));
  }

  /// Invalidates old results immediately and starts work after typing pauses.
  void setQuery(String query) {
    if (query == _filter.query) return;
    _filter = _filter.copyWith(query: query);
    _searchTimer?.cancel();
    _sequence++;
    _isLoadingMore = false;
    if (query.trim().isEmpty) {
      unawaited(refresh());
      return;
    }
    _searchTimer = Timer(searchDebounce, () => unawaited(refresh()));
    if (!_isLoading) {
      _isLoading = true;
      notifyListeners();
    }
  }

  void resetFilters() {
    _period = HistoryPeriod.all;
    _apply(const HistoryFilter());
  }

  void _apply(HistoryFilter next) {
    _filter = next;
    unawaited(refresh());
  }

  @override
  void dispose() {
    _disposed = true;
    _searchTimer?.cancel();
    goalsController.removeListener(_onLedgerChanged);
    super.dispose();
  }
}
