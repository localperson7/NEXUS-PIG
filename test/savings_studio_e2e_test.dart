import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';
import 'package:nexus_pig/features/home/presentation/widgets/featured_goal_card.dart';
import 'package:nexus_pig/features/home/presentation/widgets/piggy_bank_visualizer.dart';
import 'package:nexus_pig/features/savings/data/sqlite_transactions_repository.dart';
import 'package:nexus_pig/features/savings/presentation/widgets/recent_transactions_section.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';
import 'package:nexus_pig/src/rust/frb_generated.dart';
import 'package:path/path.dart' as p;

String _resolveRustLibraryPath() {
  final fileName = Platform.isLinux
      ? 'libnexus_pig_core.so'
      : Platform.isMacOS
      ? 'libnexus_pig_core.dylib'
      : 'nexus_pig_core.dll';

  final candidates = <String>[
    '${Directory.current.path}/rust/target/debug/$fileName',
    '${Directory.current.path}/../rust/target/debug/$fileName',
  ];

  for (final candidate in candidates) {
    if (File(candidate).existsSync()) {
      return candidate;
    }
  }

  throw StateError(
    'Could not find compiled Rust shared library ($fileName). '
    'Run `cargo build` inside `rust/` first. Checked: $candidates',
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxAttempts = 120,
}) async {
  for (var i = 0; i < maxAttempts; i++) {
    if (condition()) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
  expect(condition(), isTrue, reason: 'Timed out waiting for async UI state.');
}

/// Dismisses any floating SnackBar so sticky bottom buttons are never obscured.
Future<void> _clearSnackBars(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
}

void main() {
  const rustEngine = RustSavingsEngine();

  setUpAll(() async {
    final libPath = _resolveRustLibraryPath();
    await RustLib.init(externalLibrary: ExternalLibrary.open(libPath));
  });

  group('Stage 03 full E2E savings, animation & persistence suite', () {
    testWidgets(
      'covers deposits, validation, withdrawal, reversal, 100% completion, >100% overfunded, multi-goal isolation, and app restart',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        late Directory tempDir;
        late String dbPath;
        late GoalsDatabase database;
        late SqliteGoalsRepository goalsRepository;
        late SqliteTransactionsRepository txRepository;
        late LocalGoalImageStore imageStore;
        late GoalsController controller;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp(
            'nexus_pig_stage03_e2e_',
          );
          dbPath = p.join(tempDir.path, 'stage03_e2e.db');
          database = await GoalsDatabase.open(customPath: dbPath);
          goalsRepository = SqliteGoalsRepository(database);
          txRepository = SqliteTransactionsRepository(database);
          imageStore = LocalGoalImageStore(baseDirectory: tempDir);
          controller = GoalsController(
            repository: goalsRepository,
            transactionsRepository: txRepository,
            imageStore: imageStore,
            engine: rustEngine,
          );
          await controller.load();

          // Create primary featured UZS goal + isolated secondary USD goal.
          await controller.createGoal(
            rawName: 'Google Pixel 11 Pro',
            rawTargetAmount: '17 000 000',
            currency: CurrencyDto.uzs,
          );
          await controller.createGoal(
            rawName: 'MacBook Pro',
            rawTargetAmount: '2 500.00',
            currency: CurrencyDto.usd,
          );
        });

        var cleanedUp = false;
        addTearDown(() async {
          if (cleanedUp) return;
          cleanedUp = true;
          await tester.runAsync(() async {
            controller.dispose();
            await goalsRepository.close();
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        await tester.pumpWidget(NexusPigApp(controller: controller));
        await tester.pumpAndSettle();

        // ---------------------------------------------------------------------
        // 1. Valid deposit & piggy fill increases (0% -> 25%)
        // ---------------------------------------------------------------------
        var piggy = tester.widget<PiggyBankVisualizer>(
          find.byType(PiggyBankVisualizer),
        );
        expect(piggy.clampedProgressBps, 0);

        final addMoneyBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Добавить деньги'),
        );
        await tester.ensureVisible(addMoneyBtn);
        await tester.tap(addMoneyBtn);
        await tester.pumpAndSettle();

        final sheetAmountField = find.byType(TextFormField).at(0);
        final sheetNoteField = find.byType(TextFormField).at(1);
        final confirmDepositBtn = find.widgetWithText(
          FilledButton,
          'Пополнить',
        );

        await tester.enterText(sheetAmountField, '4 250 000');
        await tester.enterText(sheetNoteField, 'Стартовый взнос');
        await tester.pumpAndSettle();

        await tester.ensureVisible(confirmDepositBtn);
        await tester.tap(confirmDepositBtn);
        await _pumpUntil(
          tester,
          () =>
              controller.featuredGoal?.savedMinor == 4250000 &&
              find.widgetWithText(FilledButton, 'Пополнить').evaluate().isEmpty,
        );

        piggy = tester.widget<PiggyBankVisualizer>(
          find.byType(PiggyBankVisualizer),
        );
        expect(piggy.clampedProgressBps, 2500);
        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('4 250 000'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(FeaturedGoalCard),
            matching: find.text('25%'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(RecentTransactionsSection),
            matching: find.text('+4 250 000 UZS'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(RecentTransactionsSection),
            matching: find.textContaining('Стартовый взнос'),
          ),
          findsOneWidget,
        );

        await _clearSnackBars(tester);

        // ---------------------------------------------------------------------
        // 2. Invalid contributions: '0', '-500', '100.50' (UZS fractional)
        // ---------------------------------------------------------------------
        await tester.ensureVisible(addMoneyBtn);
        await tester.tap(addMoneyBtn);
        await tester.pumpAndSettle();

        for (final invalidInput in const <String>['0', '-500', '100.50']) {
          final amountInput = find.byType(TextFormField).at(0);
          await tester.enterText(amountInput, invalidInput);
          await tester.pumpAndSettle();

          final submitBtn = find.widgetWithText(FilledButton, 'Пополнить');
          await tester.ensureVisible(submitBtn);
          await tester.tap(submitBtn);
          await tester.pumpAndSettle();

          // Sheet stays open, input is preserved, balance untouched.
          expect(
            find.widgetWithText(FilledButton, 'Пополнить'),
            findsOneWidget,
          );
          expect(
            tester.widget<TextFormField>(amountInput).controller!.text,
            invalidInput,
          );
          expect(controller.featuredGoal?.savedMinor, 4250000);
        }

        // Verify an actionable Russian error is shown for UZS fractional input.
        expect(find.textContaining('UZS'), findsAtLeastNWidgets(1));

        // Close deposit sheet.
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        expect(controller.featuredGoal?.savedMinor, 4250000);

        // ---------------------------------------------------------------------
        // 3. Withdrawal flow & piggy fill decreases (25% -> 20%)
        // ---------------------------------------------------------------------
        final homeWithdrawBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Забрать из копилки'),
        );
        await tester.ensureVisible(homeWithdrawBtn);
        await tester.tap(homeWithdrawBtn);
        await tester.pumpAndSettle();

        // Attempt over-withdrawal (5 000 000 > saved 4 250 000).
        await tester.enterText(find.byType(TextFormField).at(0), '5 000 000');
        await tester.pumpAndSettle();
        final sheetWithdrawCta = find.widgetWithText(
          FilledButton,
          'Забрать из копилки',
        );
        await tester.ensureVisible(sheetWithdrawCta);
        await tester.tap(sheetWithdrawCta);
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Нельзя забрать больше накопленного'),
          findsOneWidget,
        );
        expect(controller.featuredGoal?.savedMinor, 4250000);

        // Now enter valid withdrawal 850 000 and confirm.
        await tester.enterText(find.byType(TextFormField).at(0), '850 000');
        await tester.pumpAndSettle();
        await tester.ensureVisible(sheetWithdrawCta);
        await tester.tap(sheetWithdrawCta);
        await _pumpUntil(
          tester,
          () =>
              controller.featuredGoal?.savedMinor == 3400000 &&
              find
                  .widgetWithText(FilledButton, 'Забрать из копилки')
                  .evaluate()
                  .isEmpty,
        );

        piggy = tester.widget<PiggyBankVisualizer>(
          find.byType(PiggyBankVisualizer),
        );
        expect(piggy.clampedProgressBps, 2000);
        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('3 400 000'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(FeaturedGoalCard),
            matching: find.text('20%'),
          ),
          findsOneWidget,
        );

        await _clearSnackBars(tester);

        // ---------------------------------------------------------------------
        // 4. Recent transaction auditable reversal (undo 850 000 withdrawal)
        // ---------------------------------------------------------------------
        final undoIcon = find
            .descendant(
              of: find.byType(RecentTransactionsSection),
              matching: find.byIcon(Icons.undo_rounded),
            )
            .first;
        await tester.ensureVisible(undoIcon);
        await tester.tap(undoIcon);
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text('Отменить операцию?'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Отменить операцию'),
          ),
        );
        await _pumpUntil(
          tester,
          () =>
              controller.featuredGoal?.savedMinor == 4250000 &&
              find.byType(AlertDialog).evaluate().isEmpty,
        );

        piggy = tester.widget<PiggyBankVisualizer>(
          find.byType(PiggyBankVisualizer),
        );
        expect(piggy.clampedProgressBps, 2500);
        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('4 250 000'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(RecentTransactionsSection),
            matching: find.text('Отменено'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(RecentTransactionsSection),
            matching: find.text('Исправление'),
          ),
          findsOneWidget,
        );

        await _clearSnackBars(tester);

        // ---------------------------------------------------------------------
        // 5. Goal completed (100%) and overfunded (>100%, 115%) states
        // ---------------------------------------------------------------------
        await tester.ensureVisible(addMoneyBtn);
        await tester.tap(addMoneyBtn);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).at(0), '12 750 000');
        await tester.pumpAndSettle();
        final depositCta1 = find.widgetWithText(FilledButton, 'Пополнить');
        await tester.ensureVisible(depositCta1);
        await tester.tap(depositCta1);
        await _pumpUntil(
          tester,
          () =>
              controller.featuredGoal?.savedMinor == 17000000 &&
              find.widgetWithText(FilledButton, 'Пополнить').evaluate().isEmpty,
        );

        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('celebration-title')), findsOneWidget);
        // Featured goal stays held during Goal Celebration until dismissal.
        expect(controller.featuredGoal?.name, 'Google Pixel 11 Pro');
        expect(controller.featuredGoal?.savedMinor, 17000000);

        await tester.tap(find.byKey(const ValueKey('celebration-done')));
        await _pumpUntil(
          tester,
          () =>
              controller.celebrationHeldGoalId == null &&
              controller.goals.any(
                (g) => g.name == 'MacBook Pro' && g.isFeatured,
              ),
        );
        await tester.pumpAndSettle();

        // After celebration dismissal, completed Pixel rotates off Home into
        // Goals -> Completed, and active MacBook Pro becomes featured on Home.
        final pixelGoal = controller.completedGoals.singleWhere(
          (g) => g.name == 'Google Pixel 11 Pro',
        );
        final pixelGoalId = pixelGoal.id;
        final completedProgress = controller.progressForGoal(pixelGoal);
        expect(completedProgress.isCompleted, isTrue);
        expect(completedProgress.isOverfunded, isFalse);
        expect(completedProgress.clampedProgressBps, 10000);
        expect(controller.featuredGoal?.name, 'MacBook Pro');

        await _clearSnackBars(tester);

        // Deposit another 2 550 000 into Pixel -> 19 550 000 UZS (115% overfunded).
        await tester.ensureVisible(addMoneyBtn);
        await tester.tap(addMoneyBtn);
        await tester.pumpAndSettle();

        // Select Google Pixel 11 Pro inside the transaction sheet.
        await tester.tap(find.text('Google Pixel 11 Pro').last);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).at(0), '2 550 000');
        await tester.pumpAndSettle();
        final depositCta2 = find.widgetWithText(FilledButton, 'Пополнить');
        await tester.ensureVisible(depositCta2);
        await tester.tap(depositCta2);
        await _pumpUntil(
          tester,
          () =>
              controller.goals
                      .firstWhere((g) => g.id == pixelGoalId)
                      .savedMinor ==
                  19550000 &&
              find.widgetWithText(FilledButton, 'Пополнить').evaluate().isEmpty,
        );

        final overfundedPixel = controller.goals.firstWhere(
          (g) => g.id == pixelGoalId,
        );
        final overfundedProgress = controller.progressForGoal(overfundedPixel);
        expect(overfundedProgress.isCompleted, isTrue);
        expect(overfundedProgress.isOverfunded, isTrue);
        expect(overfundedProgress.clampedProgressBps, 10000);
        expect(overfundedProgress.rawProgressBps, BigInt.from(11500));

        // Verify completed overfunded card under Goals -> Completed.
        await tester.tap(find.text('Цели'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('goals-segment-completed')));
        await tester.pumpAndSettle();
        expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
        expect(find.text('Выполнено · сверх цели'), findsOneWidget);
        expect(find.text('115%'), findsOneWidget);

        // ---------------------------------------------------------------------
        // 6. Multi-goal isolation & full app restart persistence
        // ---------------------------------------------------------------------
        final usdGoalBeforeRestart = controller.goals.firstWhere(
          (g) => g.currency == CurrencyDto.usd,
        );
        expect(usdGoalBeforeRestart.name, 'MacBook Pro');
        expect(usdGoalBeforeRestart.savedMinor, 0);

        final txCountBeforeRestart = controller
            .recentTransactionsForGoal(pixelGoalId)
            .length;
        expect(txCountBeforeRestart, 5);

        // Unmount app, close SQLite DB, reopen fresh instances at same path.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        late GoalsDatabase reopenedDb;
        late SqliteGoalsRepository reopenedGoalsRepo;
        late SqliteTransactionsRepository reopenedTxRepo;
        late GoalsController restartedController;

        await tester.runAsync(() async {
          controller.dispose();
          await goalsRepository.close();
          expect(database.isOpen, isFalse);

          reopenedDb = await GoalsDatabase.open(customPath: dbPath);
          reopenedGoalsRepo = SqliteGoalsRepository(reopenedDb);
          reopenedTxRepo = SqliteTransactionsRepository(reopenedDb);
          restartedController = GoalsController(
            repository: reopenedGoalsRepo,
            transactionsRepository: reopenedTxRepo,
            imageStore: LocalGoalImageStore(baseDirectory: tempDir),
            engine: rustEngine,
          );
          await restartedController.load();
        });

        // Update teardown references to reopened instances.
        controller = restartedController;
        goalsRepository = reopenedGoalsRepo;
        txRepository = reopenedTxRepo;
        database = reopenedDb;

        expect(restartedController.loadError, isNull);
        expect(restartedController.featuredGoal?.name, 'MacBook Pro');
        final pixelAfterRestart = restartedController.completedGoals
            .singleWhere((g) => g.id == pixelGoalId);
        expect(pixelAfterRestart.savedMinor, 19550000);
        expect(
          restartedController.recentTransactionsForGoal(pixelGoalId).length,
          5,
        );
        final usdGoalAfterRestart = restartedController.goals.firstWhere(
          (g) => g.currency == CurrencyDto.usd,
        );
        expect(usdGoalAfterRestart.savedMinor, 0);

        // Mount fresh NexusPigApp and verify persisted UI state.
        await tester.pumpWidget(NexusPigApp(controller: restartedController));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(FeaturedGoalCard),
            matching: find.text('MacBook Pro'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Цели'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('goals-segment-completed')));
        await tester.pumpAndSettle();
        expect(find.text('Выполнено · сверх цели'), findsOneWidget);
        expect(find.text('115%'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'respects reduced motion (disableAnimations: true) during deposit commit',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        late Directory tempDir;
        late GoalsDatabase database;
        late SqliteGoalsRepository goalsRepository;
        late SqliteTransactionsRepository txRepository;
        late GoalsController controller;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp(
            'nexus_pig_stage03_rm_',
          );
          database = await GoalsDatabase.open(
            customPath: p.join(tempDir.path, 'rm.db'),
          );
          goalsRepository = SqliteGoalsRepository(database);
          txRepository = SqliteTransactionsRepository(database);
          controller = GoalsController(
            repository: goalsRepository,
            transactionsRepository: txRepository,
            imageStore: LocalGoalImageStore(baseDirectory: tempDir),
            engine: rustEngine,
          );
          await controller.load();
          await controller.createGoal(
            rawName: 'Google Pixel 11 Pro',
            rawTargetAmount: '10 000 000',
            currency: CurrencyDto.uzs,
          );
        });

        addTearDown(() async {
          await tester.runAsync(() async {
            controller.dispose();
            await goalsRepository.close();
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              disableAnimations: true,
            ),
            child: NexusPigApp(controller: controller),
          ),
        );
        await tester.pump();

        final addBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Добавить деньги'),
        );
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).at(0), '2 500 000');
        await tester.pump();
        final confirmBtn = find.widgetWithText(FilledButton, 'Пополнить');
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await _pumpUntil(
          tester,
          () =>
              controller.featuredGoal?.savedMinor == 2500000 &&
              find.widgetWithText(FilledButton, 'Пополнить').evaluate().isEmpty,
        );

        final piggy = tester.widget<PiggyBankVisualizer>(
          find.byType(PiggyBankVisualizer),
        );
        expect(piggy.clampedProgressBps, 2500);
        expect(
          find.descendant(
            of: find.byType(HomeScreen),
            matching: find.text('2 500 000'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'SavingsTransactionSheet renders with zero RenderFlex overflow at 360x800 with 300px keyboard inset',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        late Directory tempDir;
        late GoalsDatabase database;
        late SqliteGoalsRepository goalsRepository;
        late SqliteTransactionsRepository txRepository;
        late GoalsController controller;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp(
            'nexus_pig_stage03_kb_',
          );
          database = await GoalsDatabase.open(
            customPath: p.join(tempDir.path, 'kb.db'),
          );
          goalsRepository = SqliteGoalsRepository(database);
          txRepository = SqliteTransactionsRepository(database);
          controller = GoalsController(
            repository: goalsRepository,
            transactionsRepository: txRepository,
            imageStore: LocalGoalImageStore(baseDirectory: tempDir),
            engine: rustEngine,
          );
          await controller.load();
          await controller.createGoal(
            rawName: 'Google Pixel 11 Pro',
            rawTargetAmount: '17 000 000',
            currency: CurrencyDto.uzs,
          );
          await controller.createGoal(
            rawName: 'MacBook Pro',
            rawTargetAmount: '2 500.00',
            currency: CurrencyDto.usd,
          );
        });

        addTearDown(() async {
          await tester.runAsync(() async {
            controller.dispose();
            await goalsRepository.close();
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              viewInsets: EdgeInsets.only(bottom: 300),
            ),
            child: NexusPigApp(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        final addBtn = find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Добавить деньги'),
        );
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        expect(find.widgetWithText(FilledButton, 'Пополнить'), findsOneWidget);
        expect(find.byType(TextFormField), findsNWidgets(2));
        expect(tester.takeException(), isNull);

        await tester.enterText(find.byType(TextFormField).at(0), '500 000');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
