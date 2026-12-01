import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/app/startup_failure.dart';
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

Future<void> bootstrapApp() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _launch();
}

/// Builds the app and shows a recoverable error screen if startup fails.
Future<void> _launch() async {
  try {
    runApp(await _buildApp());
  } catch (error) {
    runApp(
      StartupFailureApp(
        message: describeStartupFailure(error),
        onRetry: _launch,
      ),
    );
  }
}

bool _rustInitialized = false;

Future<Widget> _buildApp() async {
  if (!_rustInitialized) {
    await RustLib.init();
    _rustInitialized = true;
  }

  const engine = RustSavingsEngine();
  final database = await GoalsDatabase.open();
  try {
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

    final settings = SettingsController(
      repository: SqliteSettingsRepository(database),
    );
    await settings.load();
    final appInfo = await AppInfo.load(rustCoreVersion: engine.engineVersion());
    unawaited(exchangeRateController.refreshRates());

    return NexusPigApp(
      controller: controller,
      exchangeRateController: exchangeRateController,
      plannerRepository: SqliteSavingsPlanRepository(database),
      historyRepository: SqliteHistoryRepository(database),
      settingsController: settings,
      appInfo: appInfo,
      exportService: FileSelectorExportLocationPicker.isPlatformSupported
          ? DataExportService(database, appInfo: appInfo)
          : null,
      exportPicker: const FileSelectorExportLocationPicker(),
    );
  } catch (_) {
    // Release the file so a retry can reopen it. Stored data is not touched.
    await database.close();
    rethrow;
  }
}
