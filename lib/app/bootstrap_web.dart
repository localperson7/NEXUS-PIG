import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/features/web/web_exchange_rate_provider.dart';
import 'package:nexus_pig/features/web/web_goal_image_store.dart';
import 'package:nexus_pig/features/web/web_local_persistence.dart';
import 'package:nexus_pig/features/web/web_savings_engine.dart';
import 'package:nexus_pig/features/web/web_savings_planner_engine.dart';

Future<void> bootstrapApp() async {
  WidgetsFlutterBinding.ensureInitialized();

  const engine = WebSavingsEngine();
  const plannerEngine = WebSavingsPlannerEngine();
  final store = await WebLocalStore.open();
  final goalsRepo = WebGoalsRepository(store);
  final txRepo = WebTransactionsRepository(store);
  final imageStore = WebGoalImageStore(store.storageDriver);
  final controller = GoalsController(
    repository: goalsRepo,
    transactionsRepository: txRepo,
    imageStore: imageStore,
    engine: engine,
  );
  await controller.load();
  // Best-effort cleanup of images whose goal commit never happened (e.g. the
  // tab was closed mid-save). Runs before any user interaction is possible.
  unawaited(
    goalsRepo
        .listGoals()
        .then(
          (goals) => imageStore.removeOrphans(goals.map((g) => g.imagePath)),
        )
        .catchError((Object _) => 0),
  );

  final exchangeRateController = ExchangeRateController(
    provider: WebCbuExchangeRateProvider(),
    cache: WebExchangeRateCache(store),
    engine: engine,
  );
  await exchangeRateController.loadCached();

  final settings = SettingsController(repository: WebSettingsRepository(store));
  await settings.load();

  final appInfo = await AppInfo.load(rustCoreVersion: engine.engineVersion());

  runApp(
    NexusPigApp(
      controller: controller,
      exchangeRateController: exchangeRateController,
      plannerRepository: WebSavingsPlanRepository(store, engine: plannerEngine),
      plannerEngine: plannerEngine,
      historyRepository: WebHistoryRepository(store),
      settingsController: settings,
      appInfo: appInfo,
      imagePicker: WebGoalImagePicker(imageStore),
      exportService: WebExportService(store, appInfo: appInfo),
      exportPicker: const WebDownloadLocationPicker(),
    ),
  );
}
