import 'package:nexus_pig/features/goals/domain/goal_entity.dart'
    show currencyDtoToDbCode;
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Freshness state for a locally cached exchange rate.
///
/// ## Freshness Policy (Stage 04)
/// - [fresh]: retrieved `< 24 hours` ago.
/// - [cached]: retrieved `>= 24 hours` and `< 72 hours` ago (usable for display
///   and cross-currency deposits with a clear cached indicator).
/// - [stale]: retrieved `>= 72 hours` ago (usable for display with warning;
///   requires explicit user confirmation before committing a cross-currency
///   deposit).
/// - [unavailable]: no exchange rate is available in cache or memory.
enum RateFreshness { fresh, cached, stale, unavailable }

/// Immutable rational exchange-rate snapshot for a directed currency pair.
///
/// All conversion math uses exact integer rational ratios
/// (`rateNumerator / rateDenominator`) delegated to the Rust engine — never
/// floating-point numbers.
class ExchangeRateSnapshot {
  ExchangeRateSnapshot({
    required this.sourceCurrency,
    required this.targetCurrency,
    required this.rateNumerator,
    required this.rateDenominator,
    required this.rateDisplay,
    required this.providerId,
    required this.providerLabel,
    bool? isOfficial,
    this.isTestFixture = false,
    required DateTime effectiveAt,
    required DateTime retrievedAt,
  }) : assert(rateNumerator > 0, 'rateNumerator must be > 0'),
       assert(rateDenominator > 0, 'rateDenominator must be > 0'),
       isOfficial = isOfficial ?? !isTestFixture,
       effectiveAt = DateTime.fromMillisecondsSinceEpoch(
         effectiveAt.millisecondsSinceEpoch,
         isUtc: true,
       ),
       retrievedAt = DateTime.fromMillisecondsSinceEpoch(
         retrievedAt.millisecondsSinceEpoch,
         isUtc: true,
       );

  /// Creates an exact 1:1 identity rate snapshot for `currency -> currency`.
  factory ExchangeRateSnapshot.identity(
    CurrencyDto currency, {
    DateTime? now,
  }) {
    final ts = (now ?? DateTime.now()).toUtc();
    final code = currencyDtoToDbCode(currency);
    return ExchangeRateSnapshot(
      sourceCurrency: currency,
      targetCurrency: currency,
      rateNumerator: 1,
      rateDenominator: 1,
      rateDisplay: '1 $code = 1 $code',
      providerId: 'identity',
      providerLabel: 'Базовая валюта',
      isOfficial: true,
      isTestFixture: false,
      effectiveAt: ts,
      retrievedAt: ts,
    );
  }

  /// Fresh threshold (`< 24h` -> [RateFreshness.fresh]).
  static const Duration freshThreshold = Duration(hours: 24);

  /// Stale threshold (`>= 72h` -> [RateFreshness.stale]).
  static const Duration staleThreshold = Duration(hours: 72);

  /// Source currency being converted from.
  final CurrencyDto sourceCurrency;

  /// Target currency being converted to.
  final CurrencyDto targetCurrency;

  /// Exact reduced positive rational numerator (`> 0`).
  final int rateNumerator;

  /// Exact reduced positive rational denominator (`> 0`).
  final int rateDenominator;

  /// Human-readable rate label (e.g. `"1 USD = 12 017.70 UZS"`).
  final String rateDisplay;

  /// Machine-readable provider identifier (e.g. `"cbu_uz"` or `"test_fixture"`).
  final String providerId;

  /// User-facing provider label (e.g. `"ЦБ РУз (cbu.uz)"`).
  final String providerLabel;

  /// Whether this rate originates from an official reference source.
  final bool isOfficial;

  /// Whether this rate is a clearly marked test fixture (never disguised as live).
  final bool isTestFixture;

  /// Official publication effective date/time (UTC).
  final DateTime effectiveAt;

  /// Local device retrieval timestamp (UTC).
  final DateTime retrievedAt;

  /// Whether [sourceCurrency] and [targetCurrency] differ.
  bool get isCrossCurrency => sourceCurrency != targetCurrency;

  /// Evaluates freshness relative to [now] under the 24h / 72h policy.
  RateFreshness freshnessAt(DateTime now) {
    final age = now.toUtc().difference(retrievedAt);
    if (age < freshThreshold) {
      return RateFreshness.fresh;
    }
    if (age < staleThreshold) {
      return RateFreshness.cached;
    }
    return RateFreshness.stale;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ExchangeRateSnapshot &&
            runtimeType == other.runtimeType &&
            sourceCurrency == other.sourceCurrency &&
            targetCurrency == other.targetCurrency &&
            rateNumerator == other.rateNumerator &&
            rateDenominator == other.rateDenominator &&
            rateDisplay == other.rateDisplay &&
            providerId == other.providerId &&
            providerLabel == other.providerLabel &&
            isOfficial == other.isOfficial &&
            isTestFixture == other.isTestFixture &&
            effectiveAt == other.effectiveAt &&
            retrievedAt == other.retrievedAt;
  }

  @override
  int get hashCode => Object.hash(
    sourceCurrency,
    targetCurrency,
    rateNumerator,
    rateDenominator,
    rateDisplay,
    providerId,
    providerLabel,
    isOfficial,
    isTestFixture,
    effectiveAt,
    retrievedAt,
  );

  @override
  String toString() {
    return 'ExchangeRateSnapshot('
        '${currencyDtoToDbCode(sourceCurrency)}->${currencyDtoToDbCode(targetCurrency)}: '
        '$rateNumerator/$rateDenominator ($rateDisplay), '
        'provider: $providerId, '
        'effectiveAt: ${effectiveAt.toIso8601String()}, '
        'retrievedAt: ${retrievedAt.toIso8601String()}'
        ')';
  }
}
