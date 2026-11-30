import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Local-first SQLite database manager for NEXUS PIG goals.
///
/// ## Schema Version 1 (Stage 02)
/// Stores user savings goals strictly on the local device (`goals` table):
/// - All monetary fields (`target_minor`, `saved_minor`) are exact 64-bit
///   integers in minor currency units (`so'm` for UZS, cents for USD/EUR).
/// - `currency` is constrained to ISO-4217 codes `'UZS'`, `'USD'`, `'EUR'`.
/// - `deadline_iso` stores an optional date-only ISO-8601 string (`YYYY-MM-DD`).
/// - `image_ref` stores an app-managed image filename resolved by
///   `LocalGoalImageStore`.
///
/// ## Future Migration Strategy
/// - Every schema bump increments [schemaVersion] and adds a dedicated step in
///   [_onUpgrade] executed incrementally (`oldVersion + 1 .. newVersion`).
/// - Migrations MUST preserve all existing user rows (additive `ALTER TABLE`,
///   new tables such as Stage 03 `contributions` ledger, or table-copy
///   migrations). Tables are NEVER dropped on upgrade.
/// - Schema downgrades are explicitly rejected by [_onDowngrade] so older app
///   binaries can never silently wipe newer user databases.
class GoalsDatabase {
  GoalsDatabase._({required this.database, required this.path});

  /// Current SQLite user_version schema number.
  static const int schemaVersion = 1;

  /// Default SQLite database filename stored inside application support storage.
  static const String defaultFileName = 'nexus_pig_goals.db';

  /// Table name for savings goals.
  static const String goalsTable = 'goals';

  /// Composite index for featured-first + recency-ordered queries.
  static const String featuredUpdatedIndex = 'idx_goals_featured_updated';

  static bool _ffiInitialized = false;

  /// Underlying sqflite database handle.
  final Database database;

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
    await db.execute('PRAGMA foreign_keys = ON;');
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
    await db.execute('''
      CREATE TABLE $goalsTable (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL,
        target_minor INTEGER NOT NULL CHECK(target_minor > 0),
        saved_minor INTEGER NOT NULL DEFAULT 0 CHECK(saved_minor >= 0),
        currency TEXT NOT NULL CHECK(currency IN ('UZS', 'USD', 'EUR')),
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

  /// Registry of incremental schema migration steps keyed by target version.
  ///
  /// Future stages register additive migrations here (for example,
  /// `2: _migrateV1ToV2` for the Stage 03 contributions ledger).
  static final Map<int, Future<void> Function(Database db)> _migrations =
      <int, Future<void> Function(Database db)>{};

  /// Incremental, non-destructive schema migration dispatcher.
  ///
  /// Each version bump runs inside SQLite's upgrade transaction and preserves
  /// all existing user data. Never execute `DROP TABLE goals`.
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
