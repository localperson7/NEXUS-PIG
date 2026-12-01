import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/history/domain/history_models.dart';
import 'package:nexus_pig/features/history/domain/history_repository.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/features/savings/domain/savings_transaction.dart';
import 'package:nexus_pig/src/rust/api/history.dart';
import 'package:sqflite/sqflite.dart';

/// Read-only queries over the ledger for the History Studio.
///
/// Rows are read newest first with a `(created_at_ms, rowid)` keyset cursor,
/// so equal timestamps keep a stable order and memory stays bounded. Kind,
/// goal and date filters run in SQL. SQLite's `LIKE` only folds ASCII case, so
/// the Cyrillic-aware text search runs in Dart over bounded batches.
class SqliteHistoryRepository implements HistoryRepository {
  SqliteHistoryRepository(this._database);

  final GoalsDatabase _database;

  static const int defaultPageSize = 30;
  static const int _scanBatchSize = 200;

  static const String _t = GoalsDatabase.transactionsTable;
  static const String _g = GoalsDatabase.goalsTable;

  Database get _db => _database.rawDatabase;

  /// Loads the next page of entries matching [filter] after [cursor].
  @override
  Future<HistoryPage> loadPage(
    HistoryFilter filter, {
    HistoryCursor? cursor,
    int pageSize = defaultPageSize,
    bool Function()? isCurrent,
  }) async {
    RangeError.checkValueInInterval(pageSize, 1, _scanBatchSize);
    final query = _normalizeQuery(filter.query);
    final batchSize = query.isEmpty ? pageSize + 1 : _scanBatchSize;
    final entries = <HistoryEntry>[];
    var position = cursor;
    HistoryCursor? lastMatch;
    while (isCurrent?.call() ?? true) {
      final rows = await _scan(filter, position, batchSize, _entryColumns);
      for (final row in rows) {
        position = _cursorOf(row);
        if (!_matches(row, query)) continue;
        if (entries.length == pageSize) {
          return HistoryPage(
            entries: List.unmodifiable(entries),
            nextCursor: lastMatch,
            hasMore: true,
          );
        }
        entries.add(_entryFromRow(row));
        lastMatch = position;
      }
      if (rows.length < batchSize) break;
    }
    return HistoryPage(
      entries: List.unmodifiable(entries),
      nextCursor: lastMatch,
      hasMore: false,
    );
  }

  /// Counts every matching record and totals the original, unreversed amounts.
  /// A reversal is resolved against the full ledger, even outside the filter.
  @override
  Future<List<CurrencyTotalsDto>> summarize(
    HistoryFilter filter, {
    bool Function()? isCurrent,
  }) async {
    final query = _normalizeQuery(filter.query);
    final searchColumns = query.isEmpty ? '' : ', t.note, g.name AS goal_name';
    var totals = <CurrencyTotalsDto>[];
    HistoryCursor? position;
    while (isCurrent?.call() ?? true) {
      final rows = await _scan(filter, position, _scanBatchSize, '''
        t.rowid AS row_id, t.created_at_ms, t.kind, t.amount_minor, t.currency,
        (t.reversed_transaction_id IS NULL AND NOT $_hasReversal)
          AS affects_totals
        $searchColumns
      ''', includeGoal: query.isNotEmpty);
      if (!(isCurrent?.call() ?? true)) break;
      final batch = <HistoryMovementDto>[];
      for (final row in rows) {
        position = _cursorOf(row);
        if (!_matches(row, query)) continue;
        final local = DateTime.fromMillisecondsSinceEpoch(
          row['created_at_ms'] as int,
        );
        batch.add(
          HistoryMovementDto(
            kind: transactionKindFromDbCode(row['kind'] as String),
            currency: currencyDtoFromDbCode(row['currency'] as String),
            amountMinor: row['amount_minor'] as int,
            month: local.year * 100 + local.month,
            affectsTotals: row['affects_totals'] == 1,
          ),
        );
      }
      if (batch.isNotEmpty) {
        totals = await summarizeHistoryApi(previous: totals, movements: batch);
      }
      if (rows.length < _scanBatchSize) break;
    }
    return totals;
  }

  /// Whether the ledger has any row at all, ignoring filters.
  @override
  Future<bool> hasAnyTransactions() async {
    final rows = await _db.rawQuery('SELECT 1 FROM $_t LIMIT 1');
    return rows.isNotEmpty;
  }

  static const _entryColumns =
      '''
    t.rowid AS row_id, t.*, g.name AS goal_name,
    (SELECT r.id FROM $_t r WHERE r.reversed_transaction_id = t.id)
      AS reversed_by_id
  ''';

  static const _hasReversal =
      'EXISTS (SELECT 1 FROM $_t r WHERE r.reversed_transaction_id = t.id)';

  /// Reloads one entry, for example after it was reversed.
  @override
  Future<HistoryEntry?> findEntry(String transactionId) async {
    final rows = await _db.rawQuery(
      'SELECT $_entryColumns FROM $_t t JOIN $_g g ON g.id = t.goal_id '
      'WHERE t.id = ?',
      <Object>[transactionId],
    );
    return rows.isEmpty ? null : _entryFromRow(rows.single);
  }

  Future<List<Map<String, Object?>>> _scan(
    HistoryFilter filter,
    HistoryCursor? cursor,
    int limit,
    String columns, {
    bool includeGoal = true,
  }) {
    final where = <String>[];
    final args = <Object>[];
    switch (filter.kind) {
      case HistoryKindFilter.all:
        break;
      case HistoryKindFilter.deposits:
        where.add("t.kind = 'deposit' AND t.reversed_transaction_id IS NULL");
      case HistoryKindFilter.withdrawals:
        where.add(
          "t.kind = 'withdrawal' AND t.reversed_transaction_id IS NULL",
        );
      case HistoryKindFilter.corrections:
        where.add('(t.reversed_transaction_id IS NOT NULL OR $_hasReversal)');
    }
    if (filter.goalId != null) {
      where.add('t.goal_id = ?');
      args.add(filter.goalId!);
    }
    if (filter.from != null) {
      where.add('t.created_at_ms >= ?');
      args.add(_startOfLocalDay(filter.from!));
    }
    if (filter.to != null) {
      where.add('t.created_at_ms < ?');
      args.add(_startOfLocalDay(filter.to!, addDays: 1));
    }
    if (cursor != null) {
      where.add('(t.created_at_ms, t.rowid) < (?, ?)');
      args.addAll(<Object>[cursor.createdAtMs, cursor.rowId]);
    }
    args.add(limit);
    return _db.rawQuery('''
      SELECT $columns
      FROM $_t t ${includeGoal ? 'JOIN $_g g ON g.id = t.goal_id' : ''}
      ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
      ORDER BY t.created_at_ms DESC, t.rowid DESC
      LIMIT ?
      ''', args);
  }

  static int _startOfLocalDay(DateTime day, {int addDays = 0}) =>
      DateTime(day.year, day.month, day.day + addDays).millisecondsSinceEpoch;

  static String _normalizeQuery(String query) => query.trim().toLowerCase();

  static bool _matches(Map<String, Object?> row, String query) {
    if (query.isEmpty) return true;
    final note = (row['note'] as String?)?.toLowerCase() ?? '';
    final goal = (row['goal_name'] as String).toLowerCase();
    return note.contains(query) || goal.contains(query);
  }

  static HistoryCursor _cursorOf(Map<String, Object?> row) =>
      HistoryCursor(row['created_at_ms'] as int, row['row_id'] as int);

  static HistoryEntry _entryFromRow(Map<String, Object?> row) => HistoryEntry(
    transaction: SqliteTransactionsRepository.transactionFromRow(row),
    goalName: row['goal_name'] as String,
    reversedById: row['reversed_by_id'] as String?,
  );
}
