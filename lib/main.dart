import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/exchange/data/cbu_exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/data/sqlite_exchange_rate_cache.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/history/data/sqlite_history_repository.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/planner/data/sqlite_savings_plan_repository.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/features/settings/data/data_export_service.dart';
import 'package:nexus_pig/features/settings/data/sqlite_settings_repository.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();

  const engine = RustSavingsEngine();
  final database = await GoalsDatabase.open();
  final repository = SqliteGoalsRepository(database);
  final transactionsRepository = SqliteTransactionsRepository(database);
  final imageStore = await LocalGoalImageStore.createDefault();
  final controller = GoalsController(
    repository: repository,
    transactionsRepository: transactionsRepository,
    imageStore: imageStore,
    engine: engine,
  );
  await controller.load();

  final exchangeRateCache = SqliteExchangeRateCache(database);
  final exchangeRateProvider = CbuExchangeRateProvider();
  final exchangeRateController = ExchangeRateController(
    provider: exchangeRateProvider,
    cache: exchangeRateCache,
    engine: engine,
  );
  // Load locally cached official rates immediately (instant offline startup),
  // then refresh asynchronously without blocking first paint.
  await exchangeRateController.loadCached();
  unawaited(exchangeRateController.refreshRates());

  // Preferences load before the first frame, so reduced motion applies at once.
  final settings = SettingsController(
    repository: SqliteSettingsRepository(database),
  );
  await settings.load();
  final appInfo = await AppInfo.load(rustCoreVersion: engine.engineVersion());

  runApp(
    NexusPigApp(
      settingsController: settings,
      appInfo: appInfo,
      exportService: DataExportService(database, appInfo: appInfo),
      controller: controller,
      exchangeRateController: exchangeRateController,
      plannerRepository: SqliteSavingsPlanRepository(database),
      historyRepository: SqliteHistoryRepository(database),
    ),
  );
}
