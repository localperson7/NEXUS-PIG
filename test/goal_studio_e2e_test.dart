import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/app/nexus_pig_app.dart';
import 'package:nexus_pig/core/formatting/money_formatter.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/presentation/goal_studio_screen.dart';
import 'package:nexus_pig/features/goals/presentation/goals_screen.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
import 'package:nexus_pig/features/home/presentation/home_screen.dart';
import 'package:nexus_pig/features/home/presentation/widgets/bottom_nav_bar.dart';
import 'package:nexus_pig/features/home/presentation/widgets/featured_goal_card.dart';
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

/// Valid 1x1 PNG bytes so both magic-byte validation and Flutter's Image.file
/// decoder succeed cleanly.
Uint8List _valid1x1PngBytes() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _MockGoalImagePicker implements GoalImagePicker {
  _MockGoalImagePicker({this.nextPath});

  String? nextPath;
  int callCount = 0;

  @override
  Future<String?> pickImagePath() async {
    callCount++;
    return nextPath;
  }
}

/// Waits for real async I/O (SQLite FFI isolate + filesystem) to complete and
/// pumps the widget tree until [condition] holds.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxAttempts = 100,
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

void main() {
  const rustEngine = RustSavingsEngine();

  setUpAll(() async {
    final libPath = _resolveRustLibraryPath();
    await RustLib.init(externalLibrary: ExternalLibrary.open(libPath));
  });

  testWidgets(
    'Stage 02 full E2E user journey with real Rust FFI, SQLite DB, and LocalGoalImageStore',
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
      late SqliteGoalsRepository repository;
      late LocalGoalImageStore imageStore;
      late GoalsController controller;
      late File sourcePngFile;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp(
          'nexus_pig_stage02_e2e_',
        );
        dbPath = p.join(tempDir.path, 'e2e_goals.db');
        database = await GoalsDatabase.open(customPath: dbPath);
        repository = SqliteGoalsRepository(database);
        imageStore = LocalGoalImageStore(baseDirectory: tempDir);
        controller = GoalsController(
          repository: repository,
          imageStore: imageStore,
          engine: rustEngine,
        );
        await controller.load();

        sourcePngFile = File(p.join(tempDir.path, 'pixel_11_pro_source.png'));
        await sourcePngFile.writeAsBytes(_valid1x1PngBytes());
      });

      var isCleanedUp = false;
      addTearDown(() async {
        if (isCleanedUp) return;
        isCleanedUp = true;
        await tester.runAsync(() async {
          controller.dispose();
          await repository.close();
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
      });

      final imagePicker = _MockGoalImagePicker(nextPath: sourcePngFile.path);

      // -----------------------------------------------------------------------
      // Step 1: Start with empty DB -> Empty State -> toggle Demo Preview & exit
      // -----------------------------------------------------------------------
      await tester.pumpWidget(
        NexusPigApp(controller: controller, imagePicker: imagePicker),
      );
      await tester.pumpAndSettle();

      expect(find.text('Создайте первую цель'), findsOneWidget);
      expect(find.text('0 целей'), findsOneWidget);
      expect(find.text('Посмотреть демо-пример'), findsOneWidget);

      await tester.ensureVisible(find.text('Посмотреть демо-пример'));
      await tester.tap(find.text('Посмотреть демо-пример'));
      await tester.pumpAndSettle();

      expect(find.text('Демо-предпросмотр · Не сохранено'), findsOneWidget);
      expect(find.text('Google Pixel 11 Pro'), findsOneWidget);
      expect(controller.isDemoPreviewActive, isTrue);

      await tester.ensureVisible(find.text('Закрыть'));
      await tester.tap(find.text('Закрыть'));
      await tester.pumpAndSettle();

      expect(find.text('Создайте первую цель'), findsOneWidget);
      expect(controller.isDemoPreviewActive, isFalse);
      expect(controller.goals, isEmpty);
      final persistedAfterDemo = await tester.runAsync(
        () => repository.listGoals(),
      );
      expect(persistedAfterDemo, isEmpty);

      // -----------------------------------------------------------------------
      // Step 2: Open Goal Studio -> test validation errors & input preservation
      // -----------------------------------------------------------------------
      final homeCreateCta = find.descendant(
        of: find.byType(HomeScreen),
        matching: find.text('Создать цель'),
      );
      await tester.ensureVisible(homeCreateCta);
      await tester.tap(homeCreateCta);
      await tester.pumpAndSettle();

      expect(find.byType(GoalStudioScreen), findsOneWidget);
      expect(find.text('Новая цель'), findsOneWidget);

      final nameField = find.byType(TextFormField).at(0);
      final amountField = find.byType(TextFormField).at(1);
      final studioSubmitCta = find.descendant(
        of: find.byType(GoalStudioScreen),
        matching: find.widgetWithText(FilledButton, 'Создать цель'),
      );

      // 2a. Empty name + empty amount -> stays on Goal Studio, persists 0 goals.
      await tester.tap(studioSubmitCta);
      await tester.pumpAndSettle();
      expect(find.byType(GoalStudioScreen), findsOneWidget);
      expect(controller.goals, isEmpty);

      // 2b. Invalid UZS decimal (100.50) -> preserves inputs, persists nothing.
      await tester.enterText(nameField, 'Google Pixel 11 Pro');
      await tester.enterText(amountField, '100.50');
      await tester.pumpAndSettle();
      await tester.tap(studioSubmitCta);
      await tester.pumpAndSettle();

      expect(find.byType(GoalStudioScreen), findsOneWidget);
      expect(
        tester.widget<TextFormField>(nameField).controller!.text,
        'Google Pixel 11 Pro',
      );
      expect(
        tester.widget<TextFormField>(amountField).controller!.text,
        '100.50',
      );
      expect(controller.goals, isEmpty);

      // 2c. Negative target (-50) -> preserves inputs, persists nothing.
      await tester.enterText(amountField, '-50');
      await tester.pumpAndSettle();
      await tester.tap(studioSubmitCta);
      await tester.pumpAndSettle();

      expect(find.byType(GoalStudioScreen), findsOneWidget);
      expect(
        tester.widget<TextFormField>(nameField).controller!.text,
        'Google Pixel 11 Pro',
      );
      expect(
        tester.widget<TextFormField>(amountField).controller!.text,
        '-50',
      );
      expect(controller.goals, isEmpty);
      final persistedAfterErrors = await tester.runAsync(
        () => repository.listGoals(),
      );
      expect(persistedAfterErrors, isEmpty);

      // -----------------------------------------------------------------------
      // Step 3: Pick PNG, create Google Pixel 11 Pro (17 000 000 UZS, +6 мес),
      //         delete source PNG, verify managed copy & Home display
      // -----------------------------------------------------------------------
      await tester.ensureVisible(find.text('Выбрать фото'));
      await tester.tap(find.text('Выбрать фото'));
      await _pumpUntil(tester, () => find.text('Фото выбрано').evaluate().isNotEmpty);
      expect(imagePicker.callCount, 1);

      await tester.enterText(nameField, 'Google Pixel 11 Pro');
      await tester.enterText(amountField, '17 000 000');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('+6 мес'));
      await tester.tap(find.text('+6 мес'));
      await tester.pumpAndSettle();

      await tester.tap(studioSubmitCta);
      await _pumpUntil(
        tester,
        () =>
            controller.goals.length == 1 &&
            find.byType(GoalStudioScreen).evaluate().isEmpty,
      );

      final pixelGoal = controller.goals.single;
      expect(pixelGoal.name, 'Google Pixel 11 Pro');
      expect(pixelGoal.targetMinor, 17000000);
      expect(pixelGoal.savedMinor, 0);
      expect(pixelGoal.currency, CurrencyDto.uzs);
      expect(pixelGoal.deadline, isNotNull);
      expect(pixelGoal.imagePath, isNotNull);
      expect(pixelGoal.isFeatured, isTrue);

      final expectedDeadline = pixelGoal.deadline!;
      final expectedDeadlineLabel = MoneyFormatter.formatDeadlineRu(
        expectedDeadline,
      );

      // Delete original source PNG on disk; managed copy must remain intact.
      File? managedCopy;
      await tester.runAsync(() async {
        await sourcePngFile.delete();
        expect(await sourcePngFile.exists(), isFalse);
        managedCopy = await imageStore.resolveReadableFile(pixelGoal.imagePath);
      });
      expect(managedCopy, isNotNull);
      expect(
        await tester.runAsync(() => managedCopy!.exists()),
        isTrue,
      );

      // Verify Home screen displays the created goal with exact Rust values.
      expect(
        find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Google Pixel 11 Pro'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('0'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('UZS'),
        ),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.descendant(
          of: find.byType(FeaturedGoalCard),
          matching: find.text('17 000 000 UZS'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(FeaturedGoalCard),
          matching: find.text('0%'),
        ),
        findsOneWidget,
      );

      // -----------------------------------------------------------------------
      // Step 4: Switch to Цели tab -> create USD goal Игровой ПК (2 400.50 USD)
      // -----------------------------------------------------------------------
      final navBar = find.byType(NexusBottomNavBar);
      await tester.tap(find.descendant(of: navBar, matching: find.text('Цели')));
      await tester.pumpAndSettle();

      final newGoalButton = find.descendant(
        of: find.byType(GoalsScreen),
        matching: find.text('Новая'),
      );
      await tester.ensureVisible(newGoalButton);
      await tester.tap(newGoalButton);
      await tester.pumpAndSettle();

      expect(find.byType(GoalStudioScreen), findsOneWidget);

      await tester.ensureVisible(find.text('USD · \$'));
      await tester.tap(find.text('USD · \$'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).at(0), 'Игровой ПК');
      await tester.enterText(find.byType(TextFormField).at(1), '2 400.50');
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(GoalStudioScreen),
          matching: find.widgetWithText(FilledButton, 'Создать цель'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            controller.goals.length == 2 &&
            find.byType(GoalStudioScreen).evaluate().isEmpty,
      );

      expect(controller.hasMixedCurrencies, isTrue);
      expect(
        find.descendant(
          of: find.byType(GoalsScreen),
          matching: find.text('Google Pixel 11 Pro'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(GoalsScreen),
          matching: find.text('Игровой ПК'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(GoalsScreen),
          matching: find.textContaining('17 000 000 UZS'),
        ),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.descendant(
          of: find.byType(GoalsScreen),
          matching: find.textContaining('2 400.50 USD'),
        ),
        findsAtLeastNWidgets(1),
      );

      // -----------------------------------------------------------------------
      // Step 5: Promote Игровой ПК to Главная -> verify Home reflects USD & 2 цели
      // -----------------------------------------------------------------------
      final makeFeaturedBtn = find.descendant(
        of: find.byType(GoalsScreen),
        matching: find.text('На главную'),
      );
      await tester.ensureVisible(makeFeaturedBtn);
      await tester.tap(makeFeaturedBtn);
      await _pumpUntil(
        tester,
        () => controller.featuredGoal?.name == 'Игровой ПК',
      );

      await tester.tap(
        find.descendant(of: navBar, matching: find.text('Главная')),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Игровой ПК'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('USD'),
        ),
        findsAtLeastNWidgets(1),
      );
      expect(
        find.descendant(
          of: find.byType(HomeScreen),
          matching: find.textContaining('2 цели'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(FeaturedGoalCard),
          matching: find.text('2 400.50 USD'),
        ),
        findsOneWidget,
      );

      // -----------------------------------------------------------------------
      // Step 6: Edit Игровой ПК -> Рабочая станция, target 2 900.00 USD
      // -----------------------------------------------------------------------
      await tester.ensureVisible(find.byType(FeaturedGoalCard));
      await tester.tap(
        find.descendant(
          of: find.byType(FeaturedGoalCard),
          matching: find.text('Игровой ПК'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(GoalStudioScreen), findsOneWidget);
      expect(find.text('Редактировать цель'), findsOneWidget);

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'Рабочая станция',
      );
      await tester.enterText(find.byType(TextFormField).at(1), '2 900.00');
      await tester.pumpAndSettle();

      // Let the 2-second SnackBar from Step 5 auto-dismiss before tapping
      // the sticky bottom "Сохранить изменения" button.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(GoalStudioScreen),
          matching: find.widgetWithText(FilledButton, 'Сохранить изменения'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            controller.featuredGoal?.name == 'Рабочая станция' &&
            controller.featuredGoal?.targetMinor == 290000 &&
            find.byType(GoalStudioScreen).evaluate().isEmpty,
      );

      expect(
        find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Рабочая станция'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(FeaturedGoalCard),
          matching: find.text('2 900.00 USD'),
        ),
        findsOneWidget,
      );

      // -----------------------------------------------------------------------
      // Step 7: Delete Рабочая станция via confirmation dialog -> Pixel promoted
      // -----------------------------------------------------------------------
      await tester.tap(find.descendant(of: navBar, matching: find.text('Цели')));
      await tester.pumpAndSettle();

      // Рабочая станция is featured, so it is the first card in GoalsScreen.
      final firstDeleteButton = find
          .descendant(
            of: find.byType(GoalsScreen),
            matching: find.text('Удалить'),
          )
          .first;
      await tester.ensureVisible(firstDeleteButton);
      await tester.tap(firstDeleteButton);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Удалить цель?'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Удалить'),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            controller.goals.length == 1 &&
            controller.featuredGoal?.name == 'Google Pixel 11 Pro' &&
            find.byType(AlertDialog).evaluate().isEmpty,
      );

      expect(controller.featuredGoal?.id, pixelGoal.id);
      expect(controller.featuredGoal?.isFeatured, isTrue);

      await tester.tap(
        find.descendant(of: navBar, matching: find.text('Главная')),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Google Pixel 11 Pro'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(FeaturedGoalCard),
          matching: find.text('17 000 000 UZS'),
        ),
        findsOneWidget,
      );

      // -----------------------------------------------------------------------
      // Step 8: Simulate full app restart: close DB, reopen at same path with
      //         a fresh GoalsController & verify goal, deadline, and photo
      // -----------------------------------------------------------------------
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      late GoalsDatabase reopenedDb;
      late SqliteGoalsRepository reopenedRepo;
      late GoalsController restartedController;

      await tester.runAsync(() async {
        controller.dispose();
        await repository.close();
        expect(database.isOpen, isFalse);

        reopenedDb = await GoalsDatabase.open(customPath: dbPath);
        reopenedRepo = SqliteGoalsRepository(reopenedDb);
        restartedController = GoalsController(
          repository: reopenedRepo,
          imageStore: LocalGoalImageStore(baseDirectory: tempDir),
          engine: rustEngine,
        );
        await restartedController.load();
      });

      // Point teardown at the reopened instances.
      controller = restartedController;
      repository = reopenedRepo;
      database = reopenedDb;

      expect(restartedController.loadError, isNull);
      expect(restartedController.goals.length, 1);

      final restoredGoal = restartedController.goals.single;
      expect(restoredGoal.id, pixelGoal.id);
      expect(restoredGoal.name, 'Google Pixel 11 Pro');
      expect(restoredGoal.targetMinor, 17000000);
      expect(restoredGoal.savedMinor, 0);
      expect(restoredGoal.currency, CurrencyDto.uzs);
      expect(restoredGoal.deadline, expectedDeadline);
      expect(restoredGoal.imagePath, pixelGoal.imagePath);
      expect(restoredGoal.isFeatured, isTrue);

      final restoredImageFile = await tester.runAsync(
        () => restartedController.imageStore.resolveReadableFile(
          restoredGoal.imagePath,
        ),
      );
      expect(restoredImageFile, isNotNull);
      expect(
        await tester.runAsync(() => restoredImageFile!.readAsBytes()),
        _valid1x1PngBytes(),
      );

      // Mount a fresh NexusPigApp backed by the restarted controller.
      await tester.pumpWidget(
        NexusPigApp(controller: restartedController, imagePicker: imagePicker),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(HomeScreen),
          matching: find.text('Google Pixel 11 Pro'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(FeaturedGoalCard),
          matching: find.textContaining(expectedDeadlineLabel),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(FeaturedGoalCard),
          matching: find.text('17 000 000 UZS'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
