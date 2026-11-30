import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

const String _stage = String.fromEnvironment(
  'SCREENSHOT_STAGE',
  defaultValue: 'stage03_iter1',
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
_createSeededEnv({required List<(bool isDeposit, String amount, String? note)> txs}) async {
  final dir = await Directory.systemTemp.createTemp('nexus_pig_s3_shot_');
  final db = await GoalsDatabase.open(
    customPath: p.join(dir.path, 'goals.db'),
  );
  final goalsRepo = SqliteGoalsRepository(db);
  final txRepo = SqliteTransactionsRepository(db);
  final imageStore = LocalGoalImageStore(baseDirectory: dir);
  final controller = GoalsController(
    repository: goalsRepo,
    transactionsRepository: txRepo,
    imageStore: imageStore,
    engine: const RustSavingsEngine(),
  );
  await controller.load();

  final pixel = await controller.createGoal(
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

  for (var i = 0; i < txs.length; i++) {
    final (isDeposit, amount, note) = txs[i];
    if (isDeposit) {
      await controller.recordDeposit(
        goalId: pixel.id,
        rawAmount: amount,
        rawNote: note,
        idempotencyKey: 'seed-tx-$i',
      );
    } else {
      await controller.recordWithdrawal(
        goalId: pixel.id,
        rawAmount: amount,
        rawNote: note,
        idempotencyKey: 'seed-tx-$i',
      );
    }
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

  // 1. Piggy bank progression levels at 390x844 (0%, 35%, 100%, 115% overfunded)
  final levels = <(String, List<(bool, String, String?)>)>[
    ('level_00_390x844', const <(bool, String, String?)>[]),
    (
      'level_35_390x844',
      const <(bool, String, String?)>[
        (true, '4 500 000', 'Отложил с зарплаты'),
        (true, '2 000 000', 'Фриланс-проект'),
        (false, '550 000', 'Срочная покупка'),
      ],
    ),
    (
      'level_100_390x844',
      const <(bool, String, String?)>[
        (true, '10 000 000', 'Основной взнос'),
        (true, '7 000 000', 'Финальное пополнение'),
      ],
    ),
    (
      'level_115_overfunded_390x844',
      const <(bool, String, String?)>[
        (true, '17 000 000', 'На смартфон'),
        (true, '2 550 000', 'На чехол и зарядку'),
      ],
    ),
  ];

  for (final (name, txs) in levels) {
    testWidgets('capture $name', (tester) async {
      const dpr = 2.0;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = const Size(390 * dpr, 844 * dpr);
      addTearDown(tester.view.reset);

      final env = await tester.runAsync(() => _createSeededEnv(txs: txs));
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
        matchesGoldenFile('../docs/screenshots/$_stage/$name.png'),
      );

      // For 35% state, also scroll down to capture the Recent Transactions preview!
      if (name == 'level_35_390x844') {
        await tester.drag(
          find.byType(SingleChildScrollView).first,
          const Offset(0, -340),
        );
        await tester.pumpAndSettle(const Duration(milliseconds: 600));
        await expectLater(
          find.byType(NexusPigApp),
          matchesGoldenFile(
            '../docs/screenshots/$_stage/recent_transactions_390x844.png',
          ),
        );
      }
    });
  }

  // 2. Deposit & Withdrawal Bottom Sheets at 360x800, 390x844, 430x932
  for (final (label, size) in <(String, Size)>[
    ('360x800', const Size(360, 800)),
    ('390x844', const Size(390, 844)),
    ('430x932', const Size(430, 932)),
  ]) {
    testWidgets('capture Deposit Sheet $label', (tester) async {
      const dpr = 2.0;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
      addTearDown(tester.view.reset);

      final env = await tester.runAsync(
        () => _createSeededEnv(
          txs: const <(bool, String, String?)>[
            (true, '4 250 000', 'Стартовый взнос'),
          ],
        ),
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

      await tester.tap(find.text('Добавить деньги'));
      await tester.pumpAndSettle(const Duration(milliseconds: 600));

      await tester.enterText(find.byType(TextFormField).first, '500 000');
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(NexusPigApp),
        matchesGoldenFile(
          '../docs/screenshots/$_stage/deposit_sheet_$label.png',
        ),
      );

      if (label == '390x844') {
        await tester.tap(find.text('Забрать').first);
        await tester.pumpAndSettle(const Duration(milliseconds: 400));
        await tester.enterText(find.byType(TextFormField).first, '250 000');
        await tester.pumpAndSettle();

        await expectLater(
          find.byType(NexusPigApp),
          matchesGoldenFile(
            '../docs/screenshots/$_stage/withdraw_sheet_390x844.png',
          ),
        );
      }
    });
  }
}
