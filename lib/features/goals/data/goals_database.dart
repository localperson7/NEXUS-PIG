import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Local-first SQLite database manager for goals, transactions, cached exchange
/// rates, and savings plans.
///
/// ## Schema Version 1 (Stage 02)
/// Stores user savings goals strictly on the local device (`goals` table):
/// - All monetary fields (`target_minor`, `saved_minor`) are exact 64-bit
///   integers in minor units (whole so'm for UZS, hundredths otherwise).
/// - `currency` is constrained to supported ISO-4217 codes.
/// - `deadline_iso` stores an optional date-only ISO-8601 string (`YYYY-MM-DD`).
/// - `image_ref` stores an app-managed image filename resolved by
///   `LocalGoalImageStore`.
///
/// ## Schema Version 2 (Stage 03)
/// Adds the append-only auditable `transactions` ledger linked via
/// `goal_id REFERENCES goals(id) ON DELETE CASCADE`, with:
/// - `idx_transactions_goal_created` for fast newest-first / chronological reads
/// - `idx_transactions_unique_reversal` partial unique index preventing
///   duplicate reversals at the database layer
/// - `idempotency_key UNIQUE` preventing double-submit duplicate entries.
///
/// ## Schema Version 3 (Stage 04)
/// Non-destructively extends `transactions` with nullable cross-currency audit
/// columns (leaving all legacy Stage 03 same-currency rows with `NULL` — never
/// inventing historical rates) and creates the `exchange_rates` cache table
/// storing exact rational pairs (`rate_numerator / rate_denominator`).
///
/// ## Schema Version 4 (Stage 05)
/// Stores immutable savings plan revisions separately from the ledger.
/// Each goal owns its plan revisions through a cascading foreign key.
///
/// ## Schema Version 5 (Stage 06)
/// Adds ordered ledger indices for History Studio. Financial rows are not modified.
///
/// ## Schema Version 6 (Stage 06B)
/// Adds local interface preferences and reconciles the History indices.
///
/// ## Schema Version 7 (Stage 06C)
/// Adds private Future Me letters linked to existing goals.
///
/// ## Schema Version 8 (v1.1)
/// Extends currency constraints to RUB and BYN, retaining all rows and rowids.
///
/// ## Migration Strategy
/// - Every schema bump increments [schemaVersion] and registers a dedicated
///   incremental step in [_migrations] (`oldVersion + 1 .. newVersion`).
/// - Migrations MUST preserve all existing user rows (`goals` and `transactions`
///   are never dropped or altered destructively on upgrade).
/// - Schema downgrades are explicitly rejected by [_onDowngrade] so older app
///   binaries can never silently wipe newer user databases.
class GoalsDatabase {
  GoalsDatabase._({required this.database, required this.path});

  /// Current SQLite user_version schema number.
  static const int schemaVersion = 8;
  static const _legacyCurrencyCodes = "'UZS', 'USD', 'EUR'";
  static const _currencyCodes = "$_legacyCurrencyCodes, 'RUB', 'BYN'";

  /// Default SQLite database filename stored inside application support storage.
  static const String defaultFileName = 'nexus_pig_goals.db';

  /// Table name for savings goals (introduced in v1).
  static const String goalsTable = 'goals';

  /// Composite index for featured-first + recency-ordered goal queries.
  static const String featuredUpdatedIndex = 'idx_goals_featured_updated';

  /// Table name for the append-only savings transaction ledger (introduced in v2).
  static const String transactionsTable = 'transactions';

  /// Index for fast per-goal transaction queries in newest/chronological order.
  static const String transactionsGoalCreatedIndex =
      'idx_transactions_goal_created';

  /// Partial unique index ensuring each original transaction can be reversed
  /// at most once.
  static const String transactionsUniqueReversalIndex =
      'idx_transactions_unique_reversal';

  /// Table name for cached rational exchange-rate pairs (introduced in v3).
  static const String exchangeRatesTable = 'exchange_rates';

  /// Table name for per-goal savings plan revisions (introduced in v4).
  static const String savingsPlansTable = 'savings_plans';

  /// Indices for descending History keyset scans across goals and per goal.
  static const String transactionsCreatedIndex = 'idx_history_created';
  static const String transactionsGoalIndex = 'idx_history_goal_created';

  /// Key-value settings kept apart from financial records.
  static const String appSettingsTable = 'app_settings';

  /// Private letters, keyed by goal and deleted with their owning goal.
  static const String futureMeTable = 'future_me_letters';

  static bool _ffiInitialized = false;

  /// Underlying sqflite database handle.
  final Database database;

  /// Explicit alias to [database] for repositories sharing this connection.
  Database get rawDatabase => database;

  /// Filesystem path (or `:memory:`) where this database was opened.
  final String path;

  /// Whether the database connection is currently open.
  bool get isOpen => database.isOpen;

  /// Initializes the desktop/test FFI SQLite factory on non-mobile platforms.
  ///
  /// On Android and iOS, native `sqflite` is used without overriding the
  /// platform factory.
  static void ensurePlatformFactoryInitialized() {
    if (!Platform.isAndroid && !Platform.isIOS) {
      if (!_ffiInitialized) {
        sqfliteFfiInit();
        sqflite.databaseFactory = databaseFactoryFfi;
        _ffiInitialized = true;
      }
    }
  }

  /// Opens (and creates/migrates if needed) the local NEXUS PIG SQLite database.
  ///
  /// When [customPath] is omitted, stores the database inside the platform
  /// application support directory (`getApplicationSupportDirectory`).
  static Future<GoalsDatabase> open({String? customPath}) async {
    ensurePlatformFactoryInitialized();

    final resolvedPath = await _resolveDatabasePath(customPath);
    final isInMemory = _isInMemoryPath(resolvedPath);

    if (!isInMemory) {
      final parentDir = Directory(p.dirname(resolvedPath));
      if (!await parentDir.exists()) {
        await parentDir.create(recursive: true);
      }
    }

    final db = await sqflite.openDatabase(
      resolvedPath,
      version: schemaVersion,
      onConfigure: (Database db) => _onConfigure(db, isInMemory: isInMemory),
      onCreate: _onCreate,
      onOpen: (db) => db.execute('PRAGMA foreign_keys = ON;'),
      onUpgrade: _onUpgrade,
      onDowngrade: _onDowngrade,
    );

    return GoalsDatabase._(database: db, path: resolvedPath);
  }

  static Future<String> _resolveDatabasePath(String? customPath) async {
    if (customPath != null && customPath.trim().isNotEmpty) {
      return customPath.trim();
    }
    final appSupportDir = await getApplicationSupportDirectory();
    return p.join(appSupportDir.path, defaultFileName);
  }

  static bool _isInMemoryPath(String dbPath) {
    return dbPath == inMemoryDatabasePath || dbPath == ':memory:';
  }

  static Future<void> _onConfigure(
    Database db, {
    required bool isInMemory,
  }) async {
    // SQLite only allows changing this pragma outside the upgrade transaction.
    // V8 replaces parent tables atomically and validates references before commit.
    final version = await db.getVersion();
    final isUpgradingCurrencies = version > 0 && version < 8;
    await db.execute(
      'PRAGMA foreign_keys = ${isUpgradingCurrencies ? 'OFF' : 'ON'};',
    );
    if (!isInMemory) {
      try {
        // Use rawQuery because PRAGMA journal_mode = WAL returns a result row.
        await db.rawQuery('PRAGMA journal_mode = WAL;');
      } catch (_) {
        // Gracefully fall back if the underlying SQLite build/filesystem does
        // not support WAL mode.
      }
    }
  }

  static Future<void> _onCreate(Database db, int version) async {
    await _createGoalsSchemaV1(db, currencies: _currencyCodes);
    await _createTransactionsSchemaV2(db, currencies: _currencyCodes);
    await _migrateToSchemaV3(db, currencies: _currencyCodes);
    await _createSavingsPlansSchemaV4(db, currencies: _currencyCodes);
    await _createSettingsSchemaV6(db);
    await _createFutureMeSchemaV7(db);
  }

  /// An ascending index stores the implicit rowid in the same order as the
  /// timestamp. Scanning it backwards satisfies both descending sort keys.
  static Future<void> _createHistoryIndicesV5(DatabaseExecutor db) async {
    await db.execute('''
      CREATE INDEX IF NOT EXISTS $transactionsCreatedIndex
      ON $transactionsTable (created_at_ms);
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS $transactionsGoalIndex
      ON $transactionsTable (goal_id, created_at_ms);
    ''');
  }

  static Future<void> _createSettingsSchemaV6(DatabaseExecutor db) async {
    // Both historical v5 layouts can be upgraded without losing preferences
    // or needing a second set of History queries.
    await _createHistoryIndicesV5(db);
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $appSettingsTable (
        key TEXT PRIMARY KEY NOT NULL,
        value TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL
      );
    ''');
  }

  static Future<void> _createFutureMeSchemaV7(DatabaseExecutor db) {
    return db.execute('''
      CREATE TABLE $futureMeTable (
        goal_id TEXT PRIMARY KEY NOT NULL REFERENCES $goalsTable(id) ON DELETE CASCADE,
        body TEXT NOT NULL CHECK(length(body) > 0),
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL,
        revealed_at_ms INTEGER
      );
    ''');
  }

  static Future<void> _createSavingsPlansSchemaV4(
    DatabaseExecutor db, {
    String currencies = _legacyCurrencyCodes,
  }) async {
    await db.execute('''
      CREATE TABLE $savingsPlansTable (
        id TEXT PRIMARY KEY NOT NULL,
        goal_id TEXT NOT NULL REFERENCES $goalsTable(id) ON DELETE CASCADE,
        revision INTEGER NOT NULL CHECK(revision > 0),
        created_at_ms INTEGER NOT NULL,
        baseline_date_iso TEXT NOT NULL,
        baseline_target_minor INTEGER NOT NULL CHECK(baseline_target_minor > 0),
        baseline_saved_minor INTEGER NOT NULL CHECK(baseline_saved_minor >= 0),
        currency TEXT NOT NULL CHECK(currency IN ($currencies)),
        start_date_iso TEXT NOT NULL,
        deadline_iso TEXT NOT NULL,
        frequency TEXT NOT NULL CHECK(frequency IN ('daily', 'weekly', 'monthly')),
        schedule_version INTEGER NOT NULL CHECK(schedule_version > 0),
        original_regular_minor INTEGER NOT NULL CHECK(original_regular_minor >= 0),
        follows_goal_deadline INTEGER NOT NULL CHECK(follows_goal_deadline IN (0, 1)),
        baseline_transaction_id TEXT,
        UNIQUE (goal_id, revision)
      );
    ''');
  }

  static Future<void> _createGoalsSchemaV1(
    DatabaseExecutor db, {
    String currencies = _legacyCurrencyCodes,
  }) async {
    await db.execute('''
      CREATE TABLE $goalsTable (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL,
        target_minor INTEGER NOT NULL CHECK(target_minor > 0),
        saved_minor INTEGER NOT NULL DEFAULT 0 CHECK(saved_minor >= 0),
        currency TEXT NOT NULL CHECK(currency IN ($currencies)),
        deadline_iso TEXT,
        image_ref TEXT,
        is_featured INTEGER NOT NULL DEFAULT 0 CHECK(is_featured IN (0, 1)),
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL
      );
    ''');

    await db.execute('''
      CREATE INDEX $featuredUpdatedIndex
      ON $goalsTable (is_featured DESC, updated_at_ms DESC);
    ''');
  }

  /// Creates the Stage 03 append-only `transactions` ledger and indexes.
  ///
  /// Safe for both fresh installs (`onCreate`) and live upgrades from v1
  /// (`onUpgrade`) without touching existing rows in `goals`.
  static Future<void> _createTransactionsSchemaV2(
    DatabaseExecutor db, {
    String currencies = _legacyCurrencyCodes,
  }) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $transactionsTable (
        id TEXT PRIMARY KEY NOT NULL,
        goal_id TEXT NOT NULL REFERENCES $goalsTable(id) ON DELETE CASCADE,
        kind TEXT NOT NULL CHECK(kind IN ('deposit', 'withdrawal')),
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        currency TEXT NOT NULL CHECK(currency IN ($currencies)),
        note TEXT,
        created_at_ms INTEGER NOT NULL,
        reversed_transaction_id TEXT REFERENCES $transactionsTable(id),
        idempotency_key TEXT UNIQUE
      );
    ''');

    // Note: SQLite implicitly appends `rowid` to every B-tree index; naming
    // `rowid` explicitly in CREATE INDEX is disallowed by SQLite syntax, while
    // queries can still `ORDER BY created_at_ms DESC, rowid DESC`.
    await db.execute('''
      CREATE INDEX IF NOT EXISTS $transactionsGoalCreatedIndex
      ON $transactionsTable (goal_id, created_at_ms DESC);
    ''');

    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS $transactionsUniqueReversalIndex
      ON $transactionsTable (reversed_transaction_id)
      WHERE reversed_transaction_id IS NOT NULL;
    ''');
  }

  /// Stage 04 non-destructive `v2 -> v3` migration:
  /// - Adds nullable cross-currency audit columns to `transactions` (preserving
  ///   all existing rows with `NULL` — never inventing historical rates).
  /// - Creates the `exchange_rates` local cache table.
  static Future<void> _migrateToSchemaV3(
    DatabaseExecutor db, {
    String currencies = _legacyCurrencyCodes,
  }) async {
    final tableInfo = await db.rawQuery(
      'PRAGMA table_info($transactionsTable);',
    );
    final existingColumns = <String>{
      for (final row in tableInfo)
        if (row['name'] is String) row['name'] as String,
    };

    final crossCurrencyColumns = <MapEntry<String, String>>[
      MapEntry<String, String>(
        'original_amount_minor',
        'original_amount_minor INTEGER',
      ),
      MapEntry<String, String>(
        'original_currency',
        "original_currency TEXT CHECK(original_currency IS NULL OR original_currency IN ($currencies))",
      ),
      MapEntry<String, String>('rate_numerator', 'rate_numerator INTEGER'),
      MapEntry<String, String>('rate_denominator', 'rate_denominator INTEGER'),
      MapEntry<String, String>('rate_display', 'rate_display TEXT'),
      MapEntry<String, String>('rate_provider', 'rate_provider TEXT'),
      MapEntry<String, String>(
        'rate_effective_at_ms',
        'rate_effective_at_ms INTEGER',
      ),
      MapEntry<String, String>(
        'rate_retrieved_at_ms',
        'rate_retrieved_at_ms INTEGER',
      ),
    ];

    for (final column in crossCurrencyColumns) {
      if (!existingColumns.contains(column.key)) {
        await db.execute(
          'ALTER TABLE $transactionsTable ADD COLUMN ${column.value};',
        );
      }
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $exchangeRatesTable (
        source_currency TEXT NOT NULL CHECK(source_currency IN ($currencies)),
        target_currency TEXT NOT NULL CHECK(target_currency IN ($currencies)),
        rate_numerator INTEGER NOT NULL CHECK(rate_numerator > 0),
        rate_denominator INTEGER NOT NULL CHECK(rate_denominator > 0),
        rate_display TEXT NOT NULL,
        provider_id TEXT NOT NULL,
        provider_label TEXT NOT NULL,
        is_test_fixture INTEGER NOT NULL DEFAULT 0 CHECK(is_test_fixture IN (0, 1)),
        effective_at_ms INTEGER NOT NULL,
        retrieved_at_ms INTEGER NOT NULL,
        PRIMARY KEY (source_currency, target_currency)
      );
    ''');
  }

  /// SQLite requires a table replacement to broaden a CHECK constraint.
  /// Copy values and rowids verbatim, then restore the original indexes.
  static Future<void> _migrateToSchemaV8(Database db) async {
    final legacy = RegExp(r"'UZS',\s*'USD',\s*'EUR'");
    for (final table in [
      goalsTable,
      transactionsTable,
      exchangeRatesTable,
      savingsPlansTable,
    ]) {
      final schema = await db.query(
        'sqlite_master',
        columns: ['type', 'sql'],
        where: 'tbl_name = ? AND sql IS NOT NULL',
        whereArgs: [table],
        orderBy: 'type',
      );
      final createSql =
          schema.singleWhere((row) => row['type'] == 'table')['sql'] as String;
      if (!legacy.hasMatch(createSql)) continue;

      final replacement = '${table}_v8';
      final definition = createSql.substring(createSql.indexOf('('));
      await db.execute(
        'CREATE TABLE $replacement ${definition.replaceAll(legacy, _currencyCodes)}',
      );
      // Preserve rowids because History uses them to break timestamp ties.
      final columns = (await db.rawQuery('PRAGMA table_info($table)'))
          .map((row) => '"${row['name']}"')
          .join(', ');
      await db.execute(
        'INSERT INTO $replacement (rowid, $columns) SELECT rowid, $columns FROM $table',
      );
      await db.execute('DROP TABLE $table');
      await db.execute('ALTER TABLE $replacement RENAME TO $table');

      for (final row in schema.where(
        (row) => row['type'] == 'index' || row['type'] == 'trigger',
      )) {
        await db.execute(row['sql'] as String);
      }
    }
    if ((await db.rawQuery('PRAGMA foreign_key_check')).isNotEmpty) {
      throw StateError(
        'Не удалось проверить связи после расширения списка валют.',
      );
    }
  }

  /// Registry of incremental schema migration steps keyed by target version.
  static final Map<int, Future<void> Function(Database db)> _migrations =
      <int, Future<void> Function(Database db)>{
        2: _createTransactionsSchemaV2,
        3: _migrateToSchemaV3,
        4: _createSavingsPlansSchemaV4,
        5: _createHistoryIndicesV5,
        6: _createSettingsSchemaV6,
        7: _createFutureMeSchemaV7,
        8: _migrateToSchemaV8,
      };

  /// Incremental, non-destructive schema migration dispatcher.
  ///
  /// Each version bump runs inside SQLite's upgrade transaction and preserves
  /// all existing user data, including when v8 replaces table definitions.
  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    for (
      var targetVersion = oldVersion + 1;
      targetVersion <= newVersion;
      targetVersion++
    ) {
      final step = _migrations[targetVersion];
      if (step == null) {
        throw UnsupportedError(
          'Неизвестный шаг миграции базы данных: v$oldVersion -> v$targetVersion.',
        );
      }
      await step(db);
    }
  }

  /// Protects user data against accidental schema downgrades.
  static Future<void> _onDowngrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    throw UnsupportedError(
      'Понижение версии локальной базы данных (v$oldVersion -> v$newVersion) '
      'заблокировано для защиты сохранённых целей пользователя.',
    );
  }

  /// Closes the SQLite connection if it is currently open.
  Future<void> close() async {
    if (database.isOpen) {
      await database.close();
    }
  }
}
