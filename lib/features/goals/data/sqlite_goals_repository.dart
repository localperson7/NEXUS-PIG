import 'package:nexus_pig/features/future_me/domain/future_me_letter.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_lifecycle.dart';
import 'package:nexus_pig/features/goals/domain/goal_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:sqflite/sqflite.dart';

/// Transactional SQLite implementation of [GoalsRepository].
class SqliteGoalsRepository implements FutureMeGoalsRepository {
  SqliteGoalsRepository(this._goalsDatabase);

  final GoalsDatabase _goalsDatabase;

  Database get _db => _goalsDatabase.database;

  static const _letters = GoalsDatabase.futureMeTable;
  static const _goals = GoalsDatabase.goalsTable;
  static const _goalProjection =
      '''
    SELECT g.*, l.created_at_ms AS letter_created_at_ms,
      l.revealed_at_ms AS letter_revealed_at_ms
    FROM $_goals g LEFT JOIN $_letters l ON l.goal_id = g.id
  ''';

  @override
  Future<List<SavingsGoal>> listGoals() async {
    final rows = await _db.rawQuery(
      '$_goalProjection ORDER BY g.is_featured DESC, g.updated_at_ms DESC, g.created_at_ms DESC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  @override
  Future<SavingsGoal?> getGoalById(String id) => readGoal(_db, id);

  static Future<SavingsGoal?> readGoal(DatabaseExecutor db, String id) async {
    final rows = await db.rawQuery('$_goalProjection WHERE g.id = ?', [id]);
    return rows.isEmpty ? null : _fromRow(rows.single);
  }

  @override
  Future<SavingsGoal> createGoal(SavingsGoal goal) => _createGoal(goal, null);

  @override
  Future<SavingsGoal> createGoalWithLetter(
    SavingsGoal goal,
    FutureMeEdit edit,
  ) => _createGoal(goal, edit);

  Future<SavingsGoal> _createGoal(SavingsGoal goal, FutureMeEdit? edit) {
    return _db.transaction((txn) async {
      final activeFeaturedCount =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COUNT(*) FROM ${GoalsDatabase.goalsTable} '
              'WHERE is_featured = 1 AND saved_minor < target_minor',
            ),
          ) ??
          0;

      final shouldBeFeatured =
          goal.isActive && (goal.isFeatured || activeFeaturedCount == 0);

      if (shouldBeFeatured) {
        await txn.update(GoalsDatabase.goalsTable, const <String, Object?>{
          'is_featured': 0,
        }, where: 'is_featured = 1');
      }

      final persisted = goal.copyWith(isFeatured: shouldBeFeatured);

      await txn.insert(
        GoalsDatabase.goalsTable,
        _toRow(persisted),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );

      if (edit != null) {
        await _writeLetter(txn, persisted, edit, persisted.createdAt);
        return (await readGoal(txn, goal.id))!;
      }
      return persisted;
    });
  }

  @override
  Future<SavingsGoal> updateGoal(SavingsGoal goal) => _updateGoal(goal, null);

  @override
  Future<SavingsGoal> updateGoalWithLetter(
    SavingsGoal goal,
    FutureMeEdit edit,
  ) => _updateGoal(goal, edit);

  Future<SavingsGoal> _updateGoal(SavingsGoal goal, FutureMeEdit? edit) {
    return _db.transaction((txn) async {
      final existing = await readGoal(txn, goal.id);
      if (existing == null) {
        throw StateError('Цель с идентификатором "${goal.id}" не найдена.');
      }
      if (existing.currency != goal.currency) {
        final entries = await txn.query(
          GoalsDatabase.transactionsTable,
          columns: const ['id'],
          where: 'goal_id = ?',
          whereArgs: [goal.id],
          limit: 1,
        );
        if (existing.savedMinor > 0 || entries.isNotEmpty) {
          throw const GoalValidationException(
            'Нельзя изменить валюту цели с операциями.',
          );
        }
      }
      if (edit != null) await _writeLetter(txn, existing, edit, goal.updatedAt);

      final willBeCompleted = existing.savedMinor >= goal.targetMinor;
      final desiredFeatured = !willBeCompleted && goal.isFeatured;

      if (desiredFeatured) {
        await txn.update(
          GoalsDatabase.goalsTable,
          const <String, Object?>{'is_featured': 0},
          where: 'id != ? AND is_featured = 1',
          whereArgs: <Object>[goal.id],
        );
      }

      final rowToUpdate = _toRow(goal.copyWith(isFeatured: desiredFeatured))
        ..remove('saved_minor');
      await txn.update(
        GoalsDatabase.goalsTable,
        rowToUpdate,
        where: 'id = ?',
        whereArgs: <Object>[goal.id],
      );

      if (!desiredFeatured) {
        await _reconcileFeaturedInTxn(txn, today: goal.updatedAt);
      }

      return (await readGoal(txn, goal.id))!;
    });
  }

  @override
  Future<void> deleteGoal(String id, {DateTime? today}) async {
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
        await _reconcileFeaturedInTxn(txn, today: today ?? DateTime.now());
      }
    });
  }

  @override
  Future<void> setFeaturedGoal(String id) async {
    await _db.transaction((Transaction txn) async {
      final existing = await readGoal(txn, id);
      if (existing == null) {
        throw StateError('Цель с идентификатором "$id" не найдена.');
      }
      if (existing.isCompleted) {
        throw const GoalValidationException(
          'Выполненную цель нельзя закрепить на Главной.',
        );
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
  Future<String?> reconcileFeaturedGoal({
    required DateTime today,
    String? holdFeaturedGoalId,
  }) {
    return _db.transaction(
      (txn) => _reconcileFeaturedInTxn(
        txn,
        today: today,
        holdFeaturedGoalId: holdFeaturedGoalId,
      ),
    );
  }

  Future<String?> _reconcileFeaturedInTxn(
    Transaction txn, {
    required DateTime today,
    String? holdFeaturedGoalId,
  }) async {
    final rows = await txn.rawQuery(
      '$_goalProjection ORDER BY g.is_featured DESC, g.updated_at_ms DESC, g.created_at_ms DESC',
    );
    final goals = rows.map(_fromRow).toList(growable: false);
    final targetId = GoalLifecycle.resolveFeaturedGoalId(
      goals,
      today: today,
      holdFeaturedGoalId: holdFeaturedGoalId,
    );

    if (targetId == null) {
      await txn.update(GoalsDatabase.goalsTable, const <String, Object?>{
        'is_featured': 0,
      }, where: 'is_featured = 1');
      return null;
    }

    final alreadyExact =
        goals.where((g) => g.isFeatured).length == 1 &&
        goals.any((g) => g.id == targetId && g.isFeatured);
    if (alreadyExact) {
      return targetId;
    }

    await txn.update(
      GoalsDatabase.goalsTable,
      const <String, Object?>{'is_featured': 0},
      where: 'id != ? AND is_featured = 1',
      whereArgs: <Object>[targetId],
    );
    await txn.update(
      GoalsDatabase.goalsTable,
      const <String, Object?>{'is_featured': 1},
      where: 'id = ? AND is_featured != 1',
      whereArgs: <Object>[targetId],
    );
    return targetId;
  }

  @override
  Future<int> countImageReferences(String managedImageRef) async {
    final result = await _db.rawQuery(
      'SELECT COUNT(*) FROM ${GoalsDatabase.goalsTable} WHERE image_ref = ?',
      <Object>[managedImageRef],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  static Future<void> _writeLetter(
    Transaction txn,
    SavingsGoal existing,
    FutureMeEdit edit,
    DateTime now,
  ) async {
    if (existing.canOpenFutureMe) {
      throw const GoalValidationException(
        'Это письмо уже можно открыть. Оно сохраняется в исходном виде.',
      );
    }
    final body = edit.body;
    if (body == null) {
      await txn.delete(
        _letters,
        where: 'goal_id = ?',
        whereArgs: [existing.id],
      );
      return;
    }
    final time = now.millisecondsSinceEpoch;
    if (existing.futureMe == null) {
      await txn.insert(_letters, {
        'goal_id': existing.id,
        'body': body,
        'created_at_ms': time,
        'updated_at_ms': time,
      });
    } else {
      await txn.update(
        _letters,
        {'body': body, 'updated_at_ms': time},
        where: 'goal_id = ?',
        whereArgs: [existing.id],
      );
    }
  }

  @override
  Future<FutureMeLetter?> readLetterForEditing(String goalId) =>
      _db.transaction((txn) async {
        final goal = await readGoal(txn, goalId);
        if (goal == null || goal.futureMe == null || goal.canOpenFutureMe) {
          return null;
        }
        return _readLetter(txn, goalId);
      }, exclusive: false);

  @override
  Future<FutureMeLetter?> revealLetter(String goalId, DateTime now) =>
      _db.transaction((txn) async {
        final goal = await readGoal(txn, goalId);
        if (goal == null || !goal.canOpenFutureMe) return null;
        if (goal.futureMe!.revealedAt == null) {
          await txn.update(
            _letters,
            {'revealed_at_ms': now.millisecondsSinceEpoch},
            where: 'goal_id = ?',
            whereArgs: [goalId],
          );
        }
        return _readLetter(txn, goalId);
      });

  static Future<FutureMeLetter?> _readLetter(
    Transaction txn,
    String goalId,
  ) async {
    final rows = await txn.query(
      _letters,
      where: 'goal_id = ?',
      whereArgs: [goalId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return FutureMeLetter(
      body: row['body'] as String,
      createdAt: _date(row['created_at_ms'])!,
      updatedAt: _date(row['updated_at_ms'])!,
      revealedAt: _date(row['revealed_at_ms']),
    );
  }

  static DateTime? _date(Object? value) => value is int
      ? DateTime.fromMillisecondsSinceEpoch(value, isUtc: true)
      : null;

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
    final letterCreatedAt = _date(row['letter_created_at_ms']);
    return SavingsGoal(
      id: row['id'] as String,
      name: row['name'] as String,
      targetMinor: (row['target_minor'] as num).toInt(),
      savedMinor: (row['saved_minor'] as num).toInt(),
      currency: currencyDtoFromDbCode(row['currency'] as String),
      deadline: SavingsGoal.parseDeadlineIso(row['deadline_iso'] as String?),
      imagePath: row['image_ref'] as String?,
      futureMe: letterCreatedAt != null
          ? (
              createdAt: letterCreatedAt,
              revealedAt: _date(row['letter_revealed_at_ms']),
            )
          : null,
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
