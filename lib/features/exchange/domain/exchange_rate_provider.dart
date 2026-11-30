import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';

/// User-facing error thrown when fetching or parsing exchange rates fails.
class ExchangeRateFetchException implements Exception {
  const ExchangeRateFetchException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Contract for fetching official multi-currency exchange-rate snapshots.
abstract class ExchangeRateProvider {
  /// Stable provider identifier (e.g. `"cbu_uz"`).
  String get providerId;

  /// Human-readable Russian provider label (e.g. `"ЦБ РУз (cbu.uz)"`).
  String get providerLabel;

  /// Fetches the latest rates and constructs all canonical rational pairs
  /// using the Rust [engine] (zero floating-point math).
  ///
  /// Throws [ExchangeRateFetchException] on network, timeout, or format errors.
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  );
}
