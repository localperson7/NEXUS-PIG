import 'package:flutter/foundation.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_cache.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/src/rust/api/savings.dart'
    show ConvertedGoalDisplayDto, CurrencyDto, GoalProgressDto;

/// State controller managing locally cached official exchange rates,
/// non-blocking refresh, freshness tracking, and display-only currency
/// conversion via Rust.
///
/// Display overrides ([displayCurrencyOverride]) NEVER mutate underlying goal
/// accounting currency or persisted balances.
class ExchangeRateController extends ChangeNotifier {
  ExchangeRateController({
    required this.provider,
    required this.cache,
    required this.engine,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Exchange-rate source (official CBU public provider in production).
  final ExchangeRateProvider provider;

  /// Local SQLite cache storing retrieved rational rate pairs.
  final ExchangeRateCache cache;

  /// Rust-backed exact rational calculation engine.
  final SavingsCalculationEngine engine;

  final DateTime Function() _clock;

  final Map<(CurrencyDto, CurrencyDto), ExchangeRateSnapshot> _rates =
      <(CurrencyDto, CurrencyDto), ExchangeRateSnapshot>{};

  Future<bool>? _inFlightRefresh;
  String? _lastError;
  CurrencyDto? _displayCurrencyOverride;
  bool _disposed = false;

  /// Whether a network refresh request is currently in flight.
  bool get isRefreshing => _inFlightRefresh != null;

  /// Clean user-facing Russian error from the last failed refresh, if any.
  String? get lastError => _lastError;

  /// Session-only display currency override (`null` = each goal's native currency).
  CurrencyDto? get displayCurrencyOverride => _displayCurrencyOverride;

  /// Immutable list of all currently cached cross-currency rate snapshots.
  List<ExchangeRateSnapshot> get cachedRates =>
      List<ExchangeRateSnapshot>.unmodifiable(_rates.values);

  /// Whether at least one cached exchange-rate pair is available locally.
  bool get hasAnyCachedRates => _rates.isNotEmpty;

  /// Most recent local retrieval timestamp across cached rates, or `null`.
  DateTime? get latestRetrievedAt {
    DateTime? latest;
    for (final snapshot in _rates.values) {
      if (latest == null || snapshot.retrievedAt.isAfter(latest)) {
        latest = snapshot.retrievedAt;
      }
    }
    return latest;
  }

  /// Most recent official effective date across cached rates, or `null`.
  DateTime? get latestEffectiveAt {
    DateTime? latest;
    for (final snapshot in _rates.values) {
      if (latest == null || snapshot.effectiveAt.isAfter(latest)) {
        latest = snapshot.effectiveAt;
      }
    }
    return latest;
  }

  /// Provider label for the currently cached rates, falling back to [provider].
  String get activeProviderLabel {
    if (_rates.isNotEmpty) {
      return _rates.values.first.providerLabel;
    }
    return provider.providerLabel;
  }

  /// Updates the session-only display currency override without modifying any
  /// persisted goal or transaction data.
  void setDisplayCurrencyOverride(CurrencyDto? currency) {
    if (_displayCurrencyOverride == currency) {
      return;
    }
    _displayCurrencyOverride = currency;
    _notifySafely();
  }

  /// Instant offline load of previously cached rate pairs from SQLite.
  Future<void> loadCached() async {
    final loaded = await cache.loadAll();
    _rates
      ..clear()
      ..addEntries(
        loaded.map(
          (s) => MapEntry<(CurrencyDto, CurrencyDto), ExchangeRateSnapshot>((
            s.sourceCurrency,
            s.targetCurrency,
          ), s),
        ),
      );
    _notifySafely();
  }

  /// Fetches fresh exchange rates from [provider] and persists them atomically
  /// to [cache].
  ///
  /// Concurrent callers share the fetch and cache write. On failure they all
  /// receive `false`; cached rates remain intact and [lastError] describes it.
  Future<bool> refreshRates() {
    final inFlight = _inFlightRefresh;
    if (inFlight != null) return inFlight;

    // Register the future before notifying listeners or calling the provider.
    final refresh = Future<bool>.microtask(_fetchAndCacheRates)
        .whenComplete(() {
          _inFlightRefresh = null;
          _notifySafely();
        });
    _inFlightRefresh = refresh;
    _lastError = null;
    _notifySafely();
    return refresh;
  }

  Future<bool> _fetchAndCacheRates() async {
    try {
      final fetched = await provider.fetchAllPairs(engine);
      await cache.saveAll(fetched);
      for (final snapshot in fetched) {
        _rates[(snapshot.sourceCurrency, snapshot.targetCurrency)] = snapshot;
      }
      _lastError = null;
      return true;
    } on ExchangeRateFetchException catch (error) {
      _lastError = error.message;
      return false;
    } catch (_) {
      _lastError =
          'Не удалось обновить курсы валют. Используются кэшированные данные.';
      return false;
    }
  }

  /// Returns the cached snapshot for [source] -> [target], an exact 1:1
  /// identity snapshot when `source == target`, or `null` if unavailable.
  ExchangeRateSnapshot? rateFor(CurrencyDto source, CurrencyDto target) {
    if (source == target) {
      return ExchangeRateSnapshot.identity(source, now: _clock());
    }
    return _rates[(source, target)];
  }

  /// Evaluates freshness for [source] -> [target] under the 24h / 72h policy.
  RateFreshness freshnessFor(CurrencyDto source, CurrencyDto target) {
    if (source == target) {
      return RateFreshness.fresh;
    }
    final snapshot = _rates[(source, target)];
    if (snapshot == null) {
      return RateFreshness.unavailable;
    }
    return snapshot.freshnessAt(_clock());
  }

  /// Converts a goal's display summary amounts into [displayCurrency] strictly
  /// through Rust [SavingsCalculationEngine.convertGoalDisplay].
  ///
  /// Returns `null` when no rate is available for `progress.currency ->
  /// displayCurrency` — never invents or approximates a rate.
  ConvertedGoalDisplayDto? convertGoalForDisplay({
    required GoalProgressDto progress,
    required CurrencyDto displayCurrency,
  }) {
    final snapshot = rateFor(progress.currency, displayCurrency);
    if (snapshot == null) {
      return null;
    }
    return engine.convertGoalDisplay(
      savedMinor: progress.savedMinor.toInt(),
      targetMinor: progress.targetMinor.toInt(),
      remainingMinor: progress.remainingMinor.toInt(),
      overfundedMinor: progress.overfundedMinor.toInt(),
      goalCurrency: progress.currency,
      displayCurrency: displayCurrency,
      rateNumerator: snapshot.rateNumerator,
      rateDenominator: snapshot.rateDenominator,
    );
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
