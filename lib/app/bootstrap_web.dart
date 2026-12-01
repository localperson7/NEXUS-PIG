import 'dart:io'
    if (dart.library.js_interop) 'package:nexus_pig/core/platform/io_file_stub.dart';

import 'package:flutter/widgets.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_provider.dart';
import 'package:nexus_pig/features/exchange/domain/exchange_rate_snapshot.dart';
import 'package:nexus_pig/features/exchange/state/exchange_rate_controller.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/settings/state/settings_controller.dart';
import 'package:nexus_pig/features/web/web_local_persistence.dart';
import 'package:nexus_pig/features/web/web_savings_engine.dart';

Future<void> bootstrapApp() async {
  WidgetsFlutterBinding.ensureInitialized();

  const engine = WebSavingsEngine();
  final store = WebLocalStore();
  final goalsRepo = WebGoalsRepository(store);
  final txRepo = WebTransactionsRepository(store);
  final controller = GoalsController(
    repository: goalsRepo,
    transactionsRepository: txRepo,
    imageStore: const _WebUnsupportedImageStore(),
    engine: engine,
  );
  await controller.load();

  final exchangeRateController = ExchangeRateController(
    provider: const _WebOfflineExchangeRateProvider(),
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
      historyRepository: WebHistoryRepository(store),
      settingsController: settings,
      appInfo: appInfo,
      imagePicker: const _WebNoopImagePicker(),
      exportService: WebExportService(store, appInfo: appInfo),
      exportPicker: const WebDownloadLocationPicker(),
    ),
  );
}

class _WebUnsupportedImageStore implements GoalImageStore {
  const _WebUnsupportedImageStore();

  @override
  Future<String> importFromSourcePath(String sourcePath) async {
    throw const GoalImageImportException(
      'Локальные фото целей доступны в нативных приложениях (Android / Linux / Windows).',
    );
  }

  @override
  Future<File?> resolveReadableFile(String? managedRef) async => null;

  @override
  Future<void> deleteManagedImage(String managedRef) async {}
}

class _WebNoopImagePicker implements GoalImagePicker {
  const _WebNoopImagePicker();

  @override
  Future<String?> pickImagePath() async => null;
}

class _WebOfflineExchangeRateProvider implements ExchangeRateProvider {
  const _WebOfflineExchangeRateProvider();

  @override
  String get providerId => 'cbu_web_offline';

  @override
  String get providerLabel => 'ЦБ РУз (веб-режим)';

  @override
  Future<List<ExchangeRateSnapshot>> fetchAllPairs(
    SavingsCalculationEngine engine,
  ) async {
    throw const ExchangeRateFetchException(
      'Прямое обновление курсов ЦБ РУз в браузере ограничено CORS-политикой. '
      'Используйте учёт в валюте цели или нативное приложение.',
    );
  }
}
