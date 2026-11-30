import 'package:flutter/widgets.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();

  final database = await GoalsDatabase.open();
  final repository = SqliteGoalsRepository(database);
  final transactionsRepository = SqliteTransactionsRepository(database);
  final imageStore = await LocalGoalImageStore.createDefault();
  final controller = GoalsController(
    repository: repository,
    transactionsRepository: transactionsRepository,
    imageStore: imageStore,
    engine: const RustSavingsEngine(),
  );
  await controller.load();

  runApp(NexusPigApp(controller: controller));
}
