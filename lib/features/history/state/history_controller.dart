import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/history/data/sqlite_history_repository.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/src/rust/api/history.dart';

/// Filter state, paging and per-currency summary for the History Studio.
///
/// Every request carries a sequence number, so a slow response for an older
/// filter never replaces the result of a newer one.
class HistoryController extends ChangeNotifier {
  HistoryController({
    required this.repository,
    required this.goalsController,
    this.pageSize = SqliteHistoryRepository.defaultPageSize,
    this.searchDebounce = const Duration(milliseconds: 250),
  }) {
    goalsController.addListener(_onLedgerChanged);
  }

  final SqliteHistoryRepository repository;
  final GoalsController goalsController;
  final int pageSize;
  final Duration searchDebounce;

  HistoryFilter _filter = const HistoryFilter();
  List<HistoryEntry> _entries = const <HistoryEntry>[];
  List<CurrencyTotalsDto> _summary = const <CurrencyTotalsDto>[];
  HistoryCursor? _cursor;
  bool _hasMore = false;
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _hasLoaded = false;
  bool _ledgerIsEmpty = true;
  String? _error;
  int _sequence = 0;
  Timer? _searchTimer;
  bool _disposed = false;

  HistoryFilter get filter => _filter;
  List<HistoryEntry> get entries => _entries;
  List<CurrencyTotalsDto> get summary => _summary;
  bool get hasMore => _hasMore;
  bool get isLoading => _isLoading;
  bool get isLoadingMore => _isLoadingMore;
  bool get hasLoaded => _hasLoaded;

  /// True when the ledger has no rows at all, regardless of filters.
  bool get ledgerIsEmpty => _ledgerIsEmpty;
  String? get error => _error;

  void _onLedgerChanged() {
    if (goalsController.isLoading || !_hasLoaded) return;
    final goalId = _filter.goalId;
    if (goalId != null && goalsController.goals.every((g) => g.id != goalId)) {
      _filter = _filter.copyWith(clearGoal: true);
    }
    unawaited(refresh());
  }

  /// Loads the first page and the summary for the current filter.
  Future<void> refresh() async {
    if (_disposed) return;
    final request = ++_sequence;
    _isLoading = true;
    _error = null;
    _notify();
    try {
      final filter = _filter;
      final page = await repository.loadPage(filter, pageSize: pageSize);
      final summary = await repository.summarize(filter);
      final anyRows =
          page.entries.isNotEmpty ||
          (!filter.isDefault && await repository.hasAnyTransactions());
      if (_disposed || request != _sequence) return;
      _entries = page.entries;
      _cursor = page.nextCursor;
      _hasMore = page.hasMore;
      _summary = summary;
      _ledgerIsEmpty = !anyRows;
    } catch (_) {
      if (_disposed || request != _sequence) return;
      _error = 'Не удалось загрузить историю';
    } finally {
      if (!_disposed && request == _sequence) {
        _isLoading = false;
        _hasLoaded = true;
        _notify();
      }
    }
  }

  /// Appends the next page. Ignored while a load is in progress.
  Future<void> loadMore() async {
    if (_disposed || !_hasMore || _isLoading || _isLoadingMore) return;
    final request = _sequence;
    _isLoadingMore = true;
    _notify();
    try {
      final page = await repository.loadPage(
        _filter,
        cursor: _cursor,
        pageSize: pageSize,
      );
      if (_disposed || request != _sequence) return;
      _entries = List.unmodifiable(<HistoryEntry>[
        ..._entries,
        ...page.entries,
      ]);
      _cursor = page.nextCursor;
      _hasMore = page.hasMore;
    } catch (_) {
      if (_disposed || request != _sequence) return;
      _error = 'Не удалось загрузить историю';
    } finally {
      if (!_disposed && request == _sequence) {
        _isLoadingMore = false;
        _notify();
      }
    }
  }

  void setKind(HistoryKindFilter kind) => _apply(_filter.copyWith(kind: kind));

  void setGoal(String? goalId) => _apply(
    goalId == null
        ? _filter.copyWith(clearGoal: true)
        : _filter.copyWith(goalId: goalId),
  );

  void setDateRange(DateTime? from, DateTime? to) => _apply(
    from == null && to == null
        ? _filter.copyWith(clearDates: true)
        : _filter.copyWith(from: from, to: to),
  );

  /// Applies the search text after a short pause in typing.
  void setQuery(String query) {
    if (query == _filter.query) return;
    _filter = _filter.copyWith(query: query);
    _searchTimer?.cancel();
    _searchTimer = Timer(searchDebounce, () => unawaited(refresh()));
    _notify();
  }

  void resetFilters() {
    _searchTimer?.cancel();
    _apply(const HistoryFilter());
  }

  void _apply(HistoryFilter next) {
    if (next == _filter) return;
    _searchTimer?.cancel();
    _filter = next;
    unawaited(refresh());
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _searchTimer?.cancel();
    goalsController.removeListener(_onLedgerChanged);
    super.dispose();
  }
}
