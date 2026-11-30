import 'package:nexus_pig/features/exchange/domain/exchange_rate_cache.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart'
    show currencyDtoFromDbCode, currencyDtoToDbCode;
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;
import 'package:sqflite/sqflite.dart';

/// SQLite-backed implementation of [ExchangeRateCache] storing exact rational
/// rate snapshots in the `exchange_rates` table.
class SqliteExchangeRateCache implements ExchangeRateCache {
  SqliteExchangeRateCache(this._goalsDatabase);

  final GoalsDatabase _goalsDatabase;

  Database get _db => _goalsDatabase.rawDatabase;

  @override
  Future<List<ExchangeRateSnapshot>> loadAll() async {
    final rows = await _db.query(
      GoalsDatabase.exchangeRatesTable,
      orderBy: 'source_currency ASC, target_currency ASC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  @override
  Future<ExchangeRateSnapshot?> getPair(
    CurrencyDto source,
    CurrencyDto target,
  ) async {
    final rows = await _db.query(
      GoalsDatabase.exchangeRatesTable,
      where: 'source_currency = ? AND target_currency = ?',
      whereArgs: <Object>[
        currencyDtoToDbCode(source),
        currencyDtoToDbCode(target),
      ],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    return _fromRow(rows.first);
  }

  @override
  Future<void> saveAll(List<ExchangeRateSnapshot> snapshots) async {
    if (snapshots.isEmpty) {
      return;
    }

    await _db.transaction((Transaction txn) async {
      final batch = txn.batch();
      for (final snapshot in snapshots) {
        batch.insert(
          GoalsDatabase.exchangeRatesTable,
          _toRow(snapshot),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  static Map<String, Object?> _toRow(ExchangeRateSnapshot snapshot) {
    return <String, Object?>{
      'source_currency': currencyDtoToDbCode(snapshot.sourceCurrency),
      'target_currency': currencyDtoToDbCode(snapshot.targetCurrency),
      'rate_numerator': snapshot.rateNumerator,
      'rate_denominator': snapshot.rateDenominator,
      'rate_display': snapshot.rateDisplay,
      'provider_id': snapshot.providerId,
      'provider_label': snapshot.providerLabel,
      'is_test_fixture': snapshot.isTestFixture ? 1 : 0,
      'effective_at_ms': snapshot.effectiveAt.millisecondsSinceEpoch,
      'retrieved_at_ms': snapshot.retrievedAt.millisecondsSinceEpoch,
    };
  }

  static ExchangeRateSnapshot _fromRow(Map<String, Object?> row) {
    final isTestFixture = ((row['is_test_fixture'] as num).toInt()) == 1;
    return ExchangeRateSnapshot(
      sourceCurrency: currencyDtoFromDbCode(row['source_currency'] as String),
      targetCurrency: currencyDtoFromDbCode(row['target_currency'] as String),
      rateNumerator: (row['rate_numerator'] as num).toInt(),
      rateDenominator: (row['rate_denominator'] as num).toInt(),
      rateDisplay: row['rate_display'] as String,
      providerId: row['provider_id'] as String,
      providerLabel: row['provider_label'] as String,
      isOfficial: !isTestFixture,
      isTestFixture: isTestFixture,
      effectiveAt: DateTime.fromMillisecondsSinceEpoch(
        (row['effective_at_ms'] as num).toInt(),
        isUtc: true,
      ),
      retrievedAt: DateTime.fromMillisecondsSinceEpoch(
        (row['retrieved_at_ms'] as num).toInt(),
        isUtc: true,
      ),
    );
  }
}
