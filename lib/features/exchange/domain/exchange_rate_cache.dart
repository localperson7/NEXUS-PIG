import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Local-first persistence contract for cached exchange-rate snapshots.
abstract class ExchangeRateCache {
  /// Loads all locally cached exchange-rate pairs.
  Future<List<ExchangeRateSnapshot>> loadAll();

  /// Loads a single cached pair for [source] -> [target], or `null` if absent.
  Future<ExchangeRateSnapshot?> getPair(CurrencyDto source, CurrencyDto target);

  /// Atomically upserts all [snapshots] into local cache storage.
  Future<void> saveAll(List<ExchangeRateSnapshot> snapshots);
}
