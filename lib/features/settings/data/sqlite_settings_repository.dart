import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:sqflite/sqflite.dart';

/// Stores preferences in the separate `app_settings` table (schema v6).
class SqliteSettingsRepository implements SettingsRepository {
  SqliteSettingsRepository(this._database, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final GoalsDatabase _database;
  final DateTime Function() _clock;

  @override
  Future<Map<String, String>> loadAll() async {
    final rows = await _database.rawDatabase.query(
      GoalsDatabase.appSettingsTable,
      columns: const <String>['key', 'value'],
    );
    return decodeRows(rows);
  }

  static Map<String, String> decodeRows(List<Map<String, Object?>> rows) => {
    for (final row in rows) row['key'] as String: row['value'] as String,
  };

  @override
  Future<void> write(String key, String value) => writeAll({key: value});

  @override
  Future<void> writeAll(Map<String, String> values) async {
    final timestamp = _clock().millisecondsSinceEpoch;
    final batch = _database.rawDatabase.batch();
    for (final MapEntry(:key, :value) in values.entries) {
      batch.insert(GoalsDatabase.appSettingsTable, {
        'key': key,
        'value': value,
        'updated_at_ms': timestamp,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }
}
