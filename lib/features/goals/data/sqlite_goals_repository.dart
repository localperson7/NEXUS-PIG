import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_repository.dart';
import 'package:sqflite/sqflite.dart';

/// Transactional SQLite implementation of [GoalsRepository].
class SqliteGoalsRepository implements GoalsRepository {
  SqliteGoalsRepository(this._goalsDatabase);

  final GoalsDatabase _goalsDatabase;

  Database get _db => _goalsDatabase.database;

  @override
  Future<List<SavingsGoal>> listGoals() async {
    final rows = await _db.query(
      GoalsDatabase.goalsTable,
      orderBy: 'is_featured DESC, updated_at_ms DESC, created_at_ms DESC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  @override
  Future<SavingsGoal?> getGoalById(String id) async {
    final rows = await _db.query(
      GoalsDatabase.goalsTable,
      where: 'id = ?',
      whereArgs: <Object>[id],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    return _fromRow(rows.first);
  }

  @override
  Future<SavingsGoal> createGoal(SavingsGoal goal) async {
    return _db.transaction((Transaction txn) async {
      final totalCount =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COUNT(*) FROM ${GoalsDatabase.goalsTable}',
            ),
          ) ??
          0;

      final featuredCount =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COUNT(*) FROM ${GoalsDatabase.goalsTable} WHERE is_featured = 1',
            ),
          ) ??
          0;

      final shouldBeFeatured =
          goal.isFeatured || totalCount == 0 || featuredCount == 0;

      if (shouldBeFeatured && totalCount > 0) {
        await txn.update(
          GoalsDatabase.goalsTable,
          const <String, Object?>{'is_featured': 0},
          where: 'is_featured = 1',
        );
      }

      final persisted = goal.copyWith(isFeatured: shouldBeFeatured);

      await txn.insert(
        GoalsDatabase.goalsTable,
        _toRow(persisted),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );

      return persisted;
    });
  }

  @override
  Future<SavingsGoal> updateGoal(SavingsGoal goal) async {
    return _db.transaction((Transaction txn) async {
      final existingRows = await txn.query(
        GoalsDatabase.goalsTable,
        columns: const <String>['id', 'is_featured'],
        where: 'id = ?',
        whereArgs: <Object>[goal.id],
        limit: 1,
      );

      if (existingRows.isEmpty) {
        throw StateError('Цель с идентификатором "${goal.id}" не найдена.');
      }

      if (goal.isFeatured) {
        await txn.update(
          GoalsDatabase.goalsTable,
          const <String, Object?>{'is_featured': 0},
          where: 'id != ? AND is_featured = 1',
          whereArgs: <Object>[goal.id],
        );
      }

      await txn.update(
        GoalsDatabase.goalsTable,
        _toRow(goal),
        where: 'id = ?',
        whereArgs: <Object>[goal.id],
      );

      // Ensure the single-featured-goal invariant still holds if this goal was
      // updated with isFeatured == false.
      var finalGoal = goal;
      if (!goal.isFeatured) {
        final featuredCount =
            Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT COUNT(*) FROM ${GoalsDatabase.goalsTable} WHERE is_featured = 1',
              ),
            ) ??
            0;

        if (featuredCount == 0) {
          final fallbackRows = await txn.query(
            GoalsDatabase.goalsTable,
            columns: const <String>['id'],
            where: 'id != ?',
            whereArgs: <Object>[goal.id],
            orderBy: 'updated_at_ms DESC, created_at_ms DESC',
            limit: 1,
          );

          if (fallbackRows.isNotEmpty) {
            final promotedId = fallbackRows.first['id'] as String;
            await txn.update(
              GoalsDatabase.goalsTable,
              const <String, Object?>{'is_featured': 1},
              where: 'id = ?',
              whereArgs: <Object>[promotedId],
            );
          } else {
            // Sole remaining goal must stay featured.
            await txn.update(
              GoalsDatabase.goalsTable,
              const <String, Object?>{'is_featured': 1},
              where: 'id = ?',
              whereArgs: <Object>[goal.id],
            );
            finalGoal = goal.copyWith(isFeatured: true);
          }
        }
      }

      return finalGoal;
    });
  }

  @override
  Future<void> deleteGoal(String id) async {
    await _db.transaction((Transaction txn) async {
      final rows = await txn.query(
        GoalsDatabase.goalsTable,
        columns: const <String>['is_featured'],
        where: 'id = ?',
        whereArgs: <Object>[id],
        limit: 1,
      );

      if (rows.isEmpty) {
        return;
      }

      final wasFeatured = (rows.first['is_featured'] as int) == 1;

      await txn.delete(
        GoalsDatabase.goalsTable,
        where: 'id = ?',
        whereArgs: <Object>[id],
      );

      if (wasFeatured) {
        final nextRows = await txn.query(
          GoalsDatabase.goalsTable,
          columns: const <String>['id'],
          orderBy: 'updated_at_ms DESC, created_at_ms DESC',
          limit: 1,
        );
        if (nextRows.isNotEmpty) {
          final promotedId = nextRows.first['id'] as String;
          await txn.update(
            GoalsDatabase.goalsTable,
            const <String, Object?>{'is_featured': 1},
            where: 'id = ?',
            whereArgs: <Object>[promotedId],
          );
        }
      }
    });
  }

  @override
  Future<void> setFeaturedGoal(String id) async {
    await _db.transaction((Transaction txn) async {
      final existing = await txn.query(
        GoalsDatabase.goalsTable,
        columns: const <String>['id'],
        where: 'id = ?',
        whereArgs: <Object>[id],
        limit: 1,
      );

      if (existing.isEmpty) {
        throw StateError('Цель с идентификатором "$id" не найдена.');
      }

      await txn.update(
        GoalsDatabase.goalsTable,
        const <String, Object?>{'is_featured': 0},
        where: 'id != ? AND is_featured = 1',
        whereArgs: <Object>[id],
      );

      await txn.update(
        GoalsDatabase.goalsTable,
        <String, Object?>{
          'is_featured': 1,
          'updated_at_ms': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: <Object>[id],
      );
    });
  }

  @override
  Future<int> countImageReferences(String managedImageRef) async {
    final result = await _db.rawQuery(
      'SELECT COUNT(*) FROM ${GoalsDatabase.goalsTable} WHERE image_ref = ?',
      <Object>[managedImageRef],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  @override
  Future<void> close() => _goalsDatabase.close();

  static Map<String, Object?> _toRow(SavingsGoal goal) {
    return <String, Object?>{
      'id': goal.id,
      'name': goal.name,
      'target_minor': goal.targetMinor,
      'saved_minor': goal.savedMinor,
      'currency': currencyDtoToDbCode(goal.currency),
      'deadline_iso': SavingsGoal.formatDeadlineIso(goal.deadline),
      'image_ref': goal.imagePath,
      'is_featured': goal.isFeatured ? 1 : 0,
      'created_at_ms': goal.createdAt.millisecondsSinceEpoch,
      'updated_at_ms': goal.updatedAt.millisecondsSinceEpoch,
    };
  }

  static SavingsGoal goalFromRow(Map<String, Object?> row) => _fromRow(row);

  static SavingsGoal _fromRow(Map<String, Object?> row) {
    return SavingsGoal(
      id: row['id'] as String,
      name: row['name'] as String,
      targetMinor: (row['target_minor'] as num).toInt(),
      savedMinor: (row['saved_minor'] as num).toInt(),
      currency: currencyDtoFromDbCode(row['currency'] as String),
      deadline: SavingsGoal.parseDeadlineIso(row['deadline_iso'] as String?),
      imagePath: row['image_ref'] as String?,
      isFeatured: ((row['is_featured'] as num).toInt()) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (row['created_at_ms'] as num).toInt(),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (row['updated_at_ms'] as num).toInt(),
        isUtc: true,
      ),
    );
  }
}
