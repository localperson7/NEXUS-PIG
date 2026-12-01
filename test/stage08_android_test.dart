import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/features/settings/data/data_export_service.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:path/path.dart' as p;

import 'support/history_app_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeHistoryRust);

  const appInfo = AppInfo(
    version: '1.0.0',
    buildNumber: '1',
    rustCoreVersion: '0.1.0',
  );

  Future<(Directory, GoalsDatabase, DataExportService, GoalsController)>
  openExportFixture() async {
    final dir = await Directory.systemTemp.createTemp('nexus_stage08_');
    final db = await GoalsDatabase.open(customPath: p.join(dir.path, 'g.db'));
    final goals = GoalsController(
      repository: SqliteGoalsRepository(db),
      transactionsRepository: SqliteTransactionsRepository(db),
      imageStore: LocalGoalImageStore(baseDirectory: dir),
      engine: const RustSavingsEngine(),
    );
    await goals.load();
    final service = DataExportService(
      db,
      appInfo: appInfo,
      clock: () => DateTime.utc(2026, 12, 1, 18, 0),
    );
    addTearDown(() async {
      goals.dispose();
      await db.close();
      if (dir.existsSync()) await dir.delete(recursive: true);
    });
    return (dir, db, service, goals);
  }

  group('Stage 08 — Android SAF JSON export contract', () {
    const channel = MethodChannel(DataExportService.androidExportChannelName);

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('sends exact JSON snapshot to Android SAF channel and returns summary', () async {
      final (_, _, service, goals) = await openExportFixture();
      final goal = await goals.createGoal(
        rawName: 'Pixel 11 Pro',
        rawTargetAmount: '17 000 000',
        currency: CurrencyDto.uzs,
      );
      await goals.recordDeposit(goalId: goal.id, rawAmount: '5 000 000');

      String? capturedName;
      String? capturedJson;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'saveJsonDocument');
            final args = Map<String, Object?>.from(call.arguments as Map);
            capturedName = args['suggestedName'] as String?;
            capturedJson = args['jsonContent'] as String?;
            return 'nexus-pig-export-2026-12-01.json';
          });

      final summary = await service.exportToAndroidSaf(channel: channel);
      expect(summary, isNotNull);
      expect(summary!.path, 'nexus-pig-export-2026-12-01.json');
      expect(summary.goals, 1);
      expect(summary.transactions, 1);
      expect(capturedName, 'nexus-pig-export-2026-12-01.json');

      final decoded = jsonDecode(capturedJson!) as Map<String, dynamic>;
      expect(decoded['format'], DataExportService.format);
      expect(decoded['schema_version'], DataExportService.schemaVersion);
      final exportedGoals = decoded['goals'] as List<dynamic>;
      expect(exportedGoals.single['saved_minor'], '5000000');
    });

    test('returns null cleanly when user cancels Android document picker', () async {
      final (_, _, service, goals) = await openExportFixture();
      await goals.createGoal(
        rawName: 'Отмена',
        rawTargetAmount: '100 000',
        currency: CurrencyDto.uzs,
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => null);

      final summary = await service.exportToAndroidSaf(channel: channel);
      expect(summary, isNull);
      expect(goals.goals.single.name, 'Отмена');
    });

    test('maps Android SAF write failure to ExportWriteException without touching data', () async {
      final (_, _, service, goals) = await openExportFixture();
      await goals.createGoal(
        rawName: 'Сохранность',
        rawTargetAmount: '500 000',
        currency: CurrencyDto.uzs,
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            throw PlatformException(
              code: 'WRITE_FAILED',
              message: 'No space left',
            );
          });

      await expectLater(
        service.exportToAndroidSaf(channel: channel),
        throwsA(isA<ExportWriteException>()),
      );
      expect(goals.goals.single.targetMinor, 500000);
    });
  });
}
