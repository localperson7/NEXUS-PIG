import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

const String _stage = String.fromEnvironment(
  'SCREENSHOT_STAGE',
  defaultValue: 'stage02_iter1',
);

Future<void> _loadFonts() async {
  Future<void> loadFamily(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      final file = File(path);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      }
    }
    await loader.load();
  }

  await loadFamily('NotoSans', <String>[
    'assets/fonts/NotoSans-Regular.ttf',
    'assets/fonts/NotoSans-Medium.ttf',
    'assets/fonts/NotoSans-Bold.ttf',
  ]);
  await loadFamily('JetBrainsMono', <String>[
    'assets/fonts/JetBrainsMono-Regular.ttf',
    'assets/fonts/JetBrainsMono-Medium.ttf',
    'assets/fonts/JetBrainsMono-SemiBold.ttf',
  ]);

  final home = Platform.environment['HOME'];
  if (home != null) {
    final materialIconsPath =
        '$home/.local/share/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
    if (await File(materialIconsPath).exists()) {
      await loadFamily('MaterialIcons', <String>[materialIconsPath]);
    }
  }
}

Future<({Directory dir, GoalsController controller, GoalsDatabase db})>
_createFreshController({bool seedGoals = false}) async {
  final dir = await Directory.systemTemp.createTemp('nexus_pig_shot_');
  final db = await GoalsDatabase.open(
    customPath: p.join(dir.path, 'goals.db'),
  );
  final repo = SqliteGoalsRepository(db);
  final imageStore = LocalGoalImageStore(baseDirectory: dir);
  final controller = GoalsController(
    repository: repo,
    imageStore: imageStore,
    engine: const RustSavingsEngine(),
  );
  await controller.load();

  if (seedGoals) {
    await controller.createGoal(
      rawName: 'Google Pixel 11 Pro',
      rawTargetAmount: '17 000 000',
      currency: CurrencyDto.uzs,
      deadline: DateTime.utc(2027, 6, 15),
      makeFeatured: true,
    );
    await controller.createGoal(
      rawName: 'Игровой ПК',
      rawTargetAmount: '2 400.00',
      currency: CurrencyDto.usd,
      deadline: DateTime.utc(2027, 11, 1),
    );
  }

  return (dir: dir, controller: controller, db: db);
}

void main() {
  setUpAll(() async {
    final libPath = File('rust/target/debug/libnexus_pig_core.so').absolute.path;
    await RustLib.init(externalLibrary: ExternalLibrary.open(libPath));
    await _loadFonts();
    await Directory('docs/screenshots/$_stage').create(recursive: true);
  });

  testWidgets('capture Stage 02 Empty Home 390x844', (tester) async {
    const dpr = 2.0;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = const Size(390 * dpr, 844 * dpr);
    addTearDown(tester.view.reset);

    final env = await tester.runAsync(() => _createFreshController());
    addTearDown(() async {
      await tester.runAsync(() async {
        env!.controller.dispose();
        await env.db.close();
        await env.dir.delete(recursive: true);
      });
    });

    await tester.pumpWidget(NexusPigApp(controller: env!.controller));
    await tester.pumpAndSettle(const Duration(milliseconds: 1200));

    await expectLater(
      find.byType(NexusPigApp),
      matchesGoldenFile('../docs/screenshots/$_stage/home_empty_390x844.png'),
    );
  });

  for (final (label, size) in <(String, Size)>[
    ('360x800', const Size(360, 800)),
    ('390x844', const Size(390, 844)),
    ('430x932', const Size(430, 932)),
  ]) {
    testWidgets('capture Stage 02 Goal Studio $label', (tester) async {
      const dpr = 2.0;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
      addTearDown(tester.view.reset);

      final env = await tester.runAsync(() => _createFreshController());
      addTearDown(() async {
        await tester.runAsync(() async {
          env!.controller.dispose();
          await env.db.close();
          await env.dir.delete(recursive: true);
        });
      });

      await tester.pumpWidget(NexusPigApp(controller: env!.controller));
      await tester.pumpAndSettle(const Duration(milliseconds: 1200));

      // Tap primary "Создать цель" CTA on Empty Home to open Goal Studio.
      await tester.tap(find.text('Создать цель').first);
      await tester.pumpAndSettle(const Duration(milliseconds: 600));
      expect(find.byType(GoalStudioScreen), findsOneWidget);

      // Type a realistic goal name and target so the live Rust preview is visible.
      final textFields = find.byType(TextFormField);
      await tester.enterText(textFields.at(0), 'Google Pixel 11 Pro');
      await tester.enterText(textFields.at(1), '17 000 000');
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(NexusPigApp),
        matchesGoldenFile('../docs/screenshots/$_stage/goal_studio_$label.png'),
      );
    });
  }

  for (final (label, size) in <(String, Size)>[
    ('360x800', const Size(360, 800)),
    ('390x844', const Size(390, 844)),
    ('430x932', const Size(430, 932)),
  ]) {
    testWidgets('capture Stage 02 Populated Home & Goals $label', (
      tester,
    ) async {
      const dpr = 2.0;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
      addTearDown(tester.view.reset);

      final env = await tester.runAsync(
        () => _createFreshController(seedGoals: true),
      );
      addTearDown(() async {
        await tester.runAsync(() async {
          env!.controller.dispose();
          await env.db.close();
          await env.dir.delete(recursive: true);
        });
      });

      await tester.pumpWidget(NexusPigApp(controller: env!.controller));
      await tester.pumpAndSettle(const Duration(milliseconds: 1200));

      await expectLater(
        find.byType(NexusPigApp),
        matchesGoldenFile(
          '../docs/screenshots/$_stage/home_populated_$label.png',
        ),
      );

      if (label == '390x844') {
        await tester.tap(find.text('Цели').last);
        await tester.pumpAndSettle(const Duration(milliseconds: 800));

        await expectLater(
          find.byType(NexusPigApp),
          matchesGoldenFile('../docs/screenshots/$_stage/goals_list_390x844.png'),
        );
      }
    });
  }
}
