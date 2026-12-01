import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/goals/data/goals_database.dart';
import 'package:nexus_pig/features/goals/data/local_goal_image_store.dart';
import 'package:nexus_pig/features/goals/data/sqlite_goals_repository.dart';
import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:nexus_pig/features/goals/domain/goal_repository.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/home/domain/savings_engine.dart';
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

Uint8List _minimalPngBytes() => Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR chunk
]);

Uint8List _minimalJpegBytes() => Uint8List.fromList(<int>[
  0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0xFF, 0xD9,
]);

Uint8List _minimalWebpBytes() => Uint8List.fromList(<int>[
  0x52, 0x49, 0x46, 0x46, // RIFF
  0x10, 0x00, 0x00, 0x00, // size
  0x57, 0x45, 0x42, 0x50, // WEBP
  0x56, 0x50, 0x38, 0x20, // VP8
]);

Uint8List _minimalGifBytes() => Uint8List.fromList(<int>[
  0x47, 0x49, 0x46, 0x38, 0x39, 0x61, // GIF89a
  0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x3B,
]);

class _FailingWriteRepository implements GoalsRepository {
  @override
  Future<SavingsGoal> createGoal(SavingsGoal goal) {
    throw StateError('Simulated SQLite write failure on create');
  }

  @override
  Future<SavingsGoal> updateGoal(SavingsGoal goal) {
    throw StateError('Simulated SQLite write failure on update');
  }

  @override
  Future<List<SavingsGoal>> listGoals() async => const <SavingsGoal>[];

  @override
  Future<SavingsGoal?> getGoalById(String id) async => null;

  @override
  Future<void> deleteGoal(String id, {DateTime? today}) async {}

  @override
  Future<void> setFeaturedGoal(String id) async {}

  @override
  Future<String?> reconcileFeaturedGoal({
    required DateTime today,
    String? holdFeaturedGoalId,
  }) async => null;

  @override
  Future<int> countImageReferences(String managedImageRef) async => 0;

  @override
  Future<void> close() async {}
}

void main() {
  const engine = RustSavingsEngine();

  setUpAll(() async {
    final libPath = _resolveRustLibraryPath();
    await RustLib.init(externalLibrary: ExternalLibrary.open(libPath));
  });

  group('Stage 02 local-first persistence, image store, and Rust validation', () {
    late Directory tempDir;
    late String dbPath;
    late GoalsDatabase database;
    late SqliteGoalsRepository repository;
    late LocalGoalImageStore imageStore;
    late DateTime fakeNow;
    late GoalsController controller;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('nexus_pig_stage02_');
      dbPath = p.join(tempDir.path, 'goals.db');
      fakeNow = DateTime.utc(2026, 6, 15, 10, 0, 0);

      database = await GoalsDatabase.open(customPath: dbPath);
      repository = SqliteGoalsRepository(database);
      imageStore = LocalGoalImageStore(baseDirectory: tempDir);
      controller = GoalsController(
        repository: repository,
        imageStore: imageStore,
        engine: engine,
        clock: () => fakeNow,
      );
      await controller.load();
    });

    tearDown(() async {
      controller.dispose();
      await repository.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'creates UZS, USD, and EUR goals with savedMinor == 0 and survives app restart',
      () async {
        // Verify Rust currency metadata delegation.
        expect(engine.currencyMetadata(CurrencyDto.uzs).decimalPlaces, 0);
        expect(engine.currencyMetadata(CurrencyDto.usd).decimalPlaces, 2);
        expect(engine.currencyMetadata(CurrencyDto.eur).symbol, '€');

        // Empty state allows toggling demo preview.
        expect(controller.goals, isEmpty);
        controller.setDemoPreview(true);
        expect(controller.isDemoPreviewActive, isTrue);

        // Create source PNG for first goal.
        final sourcePng = File(p.join(tempDir.path, 'pixel_source.png'));
        await sourcePng.writeAsBytes(_minimalPngBytes());

        final uzsGoal = await controller.createGoal(
          rawName: '  Google Pixel 11 Pro  ',
          rawTargetAmount: '17 000 000',
          currency: CurrencyDto.uzs,
          deadline: DateTime.utc(2027, 3, 15),
          sourceImagePath: sourcePng.path,
        );

        // Creating a real goal immediately disables demo preview.
        expect(controller.isDemoPreviewActive, isFalse);
        controller.setDemoPreview(true);
        expect(controller.isDemoPreviewActive, isFalse);

        expect(uzsGoal.name, 'Google Pixel 11 Pro');
        expect(uzsGoal.targetMinor, 17000000);
        expect(uzsGoal.savedMinor, 0);
        expect(uzsGoal.currency, CurrencyDto.uzs);
        expect(uzsGoal.deadline, DateTime.utc(2027, 3, 15));
        expect(uzsGoal.isFeatured, isTrue);
        expect(uzsGoal.imagePath, isNotNull);

        // Deleting original source file must NOT break managed image copy.
        await sourcePng.delete();
        final managedFile = await imageStore.resolveReadableFile(
          uzsGoal.imagePath,
        );
        expect(managedFile, isNotNull);
        expect(await managedFile!.exists(), isTrue);

        // Create USD and EUR goals.
        fakeNow = fakeNow.add(const Duration(minutes: 5));
        final usdGoal = await controller.createGoal(
          rawName: 'MacBook Pro M5',
          rawTargetAmount: '2 499.95',
          currency: CurrencyDto.usd,
          deadline: DateTime.utc(2026, 12, 31),
        );
        expect(usdGoal.targetMinor, 249995);
        expect(usdGoal.savedMinor, 0);
        expect(usdGoal.isFeatured, isFalse);

        fakeNow = fakeNow.add(const Duration(minutes: 5));
        final eurGoal = await controller.createGoal(
          rawName: 'Отпуск в Италии',
          rawTargetAmount: '1 850,50',
          currency: CurrencyDto.eur,
        );
        expect(eurGoal.targetMinor, 185050);
        expect(eurGoal.savedMinor, 0);
        expect(eurGoal.deadline, isNull);
        expect(eurGoal.isFeatured, isFalse);

        // Verify Rust progress for newly created goal is strictly 0%.
        final uzsProgress = controller.progressForGoal(uzsGoal);
        expect(uzsProgress.savedMinor, 0);
        expect(uzsProgress.targetMinor, 17000000);
        expect(uzsProgress.remainingMinor, 17000000);
        expect(uzsProgress.clampedProgressBps, 0);
        expect(uzsProgress.isCompleted, isFalse);

        // Simulate full app restart: close DB, reopen at exact same path.
        controller.dispose();
        await repository.close();
        expect(database.isOpen, isFalse);

        database = await GoalsDatabase.open(customPath: dbPath);
        repository = SqliteGoalsRepository(database);
        controller = GoalsController(
          repository: repository,
          imageStore: imageStore,
          engine: engine,
          clock: () => fakeNow,
        );
        await controller.load();

        expect(controller.loadError, isNull);
        expect(controller.goals.length, 3);
        expect(controller.featuredGoal?.id, uzsGoal.id);

        final reloadedUzs = controller.goals.firstWhere(
          (g) => g.id == uzsGoal.id,
        );
        final reloadedUsd = controller.goals.firstWhere(
          (g) => g.id == usdGoal.id,
        );
        final reloadedEur = controller.goals.firstWhere(
          (g) => g.id == eurGoal.id,
        );

        expect(reloadedUzs, uzsGoal);
        expect(reloadedUsd, usdGoal);
        expect(reloadedEur, eurGoal);

        final survivedImage = await imageStore.resolveReadableFile(
          reloadedUzs.imagePath,
        );
        expect(survivedImage, isNotNull);
        expect(await survivedImage!.readAsBytes(), _minimalPngBytes());
      },
    );

    test(
      'editing goal updates fields, replaces image safely, cleans up old managed image, and survives source deletion',
      () async {
        final firstSrc = File(p.join(tempDir.path, 'first.png'));
        await firstSrc.writeAsBytes(_minimalPngBytes());

        final created = await controller.createGoal(
          rawName: 'Старое название',
          rawTargetAmount: '5 000 000',
          currency: CurrencyDto.uzs,
          deadline: DateTime.utc(2027, 1, 10),
          sourceImagePath: firstSrc.path,
        );
        final oldRef = created.imagePath!;
        expect(await imageStore.resolveReadableFile(oldRef), isNotNull);

        // Prepare replacement JPEG image.
        final replacementSrc = File(p.join(tempDir.path, 'second.jpg'));
        await replacementSrc.writeAsBytes(_minimalJpegBytes());

        fakeNow = fakeNow.add(const Duration(hours: 1));
        final updated = await controller.updateGoal(
          existing: created,
          rawName: '  Новое название цели  ',
          rawTargetAmount: '750.25',
          currency: CurrencyDto.usd,
          deadline: DateTime.utc(2028, 5, 20),
          newSourceImagePath: replacementSrc.path,
        );

        expect(updated.id, created.id);
        expect(updated.name, 'Новое название цели');
        expect(updated.targetMinor, 75025);
        expect(updated.currency, CurrencyDto.usd);
        expect(updated.deadline, DateTime.utc(2028, 5, 20));
        expect(updated.imagePath, isNotNull);
        expect(updated.imagePath, isNot(oldRef));
        expect(updated.imagePath!.endsWith('.jpg'), isTrue);

        // Old managed image must be cleaned up automatically.
        expect(await imageStore.resolveReadableFile(oldRef), isNull);

        // Delete original replacement source file: managed copy must survive.
        await replacementSrc.delete();
        final newManagedFile = await imageStore.resolveReadableFile(
          updated.imagePath,
        );
        expect(newManagedFile, isNotNull);
        expect(await newManagedFile!.readAsBytes(), _minimalJpegBytes());

        // Now explicitly remove image and clear deadline.
        fakeNow = fakeNow.add(const Duration(hours: 1));
        final removedImgRef = updated.imagePath!;
        final withoutImg = await controller.updateGoal(
          existing: updated,
          rawName: 'Без картинки',
          rawTargetAmount: '800',
          currency: CurrencyDto.usd,
          deadline: null,
          removeImage: true,
        );
        expect(withoutImg.imagePath, isNull);
        expect(withoutImg.deadline, isNull);
        expect(await imageStore.resolveReadableFile(removedImgRef), isNull);
      },
    );

    test(
      'deleting featured goal removes its managed image and promotes highest-priority remaining active goal',
      () async {
        final imgA = File(p.join(tempDir.path, 'a.webp'));
        await imgA.writeAsBytes(_minimalWebpBytes());

        final goalA = await controller.createGoal(
          rawName: 'Цель A (главная)',
          rawTargetAmount: '1 000 000',
          currency: CurrencyDto.uzs,
          sourceImagePath: imgA.path,
        );
        final imgRefA = goalA.imagePath!;

        fakeNow = fakeNow.add(const Duration(minutes: 10));
        final goalB = await controller.createGoal(
          rawName: 'Цель B (старше)',
          rawTargetAmount: '2 000 000',
          currency: CurrencyDto.uzs,
        );

        fakeNow = fakeNow.add(const Duration(minutes: 10));
        final goalC = await controller.createGoal(
          rawName: 'Цель C (новее)',
          rawTargetAmount: '3 000 000',
          currency: CurrencyDto.uzs,
        );

        expect(controller.featuredGoal?.id, goalA.id);
        expect(await imageStore.resolveReadableFile(imgRefA), isNotNull);

        // Delete featured goal A -> with equal 0% progress and no deadlines,
        // B (earlier createdAt) must be promoted deterministically.
        await controller.deleteGoal(goalA.id);

        expect(await imageStore.resolveReadableFile(imgRefA), isNull);
        expect(controller.goals.length, 2);
        expect(controller.featuredGoal?.id, goalB.id);
        expect(controller.goals.first.id, goalB.id);
        expect(controller.goals.first.isFeatured, isTrue);
        expect(controller.goals.last.id, goalC.id);
        expect(controller.goals.last.isFeatured, isFalse);

        // Explicitly switch featured goal to C.
        await controller.setFeaturedGoal(goalC.id);
        expect(controller.featuredGoal?.id, goalC.id);
        expect(controller.goals.where((g) => g.isFeatured).length, 1);
      },
    );

    test(
      'LocalGoalImageStore validates magic bytes, size limit, missing files, and path traversal',
      () async {
        // Accept all four supported formats: PNG, JPEG, WEBP, GIF.
        final validSamples = <String, Uint8List>{
          'sample.png': _minimalPngBytes(),
          'sample.jpg': _minimalJpegBytes(),
          'sample.webp': _minimalWebpBytes(),
          'sample.gif': _minimalGifBytes(),
        };
        for (final entry in validSamples.entries) {
          final src = File(p.join(tempDir.path, entry.key));
          await src.writeAsBytes(entry.value);
          final ref = await imageStore.importFromSourcePath(src.path);
          final resolved = await imageStore.resolveReadableFile(ref);
          expect(resolved, isNotNull);
          expect(await resolved!.readAsBytes(), entry.value);
        }

        // Reject corrupted/non-image file disguised with .png extension.
        final fakePng = File(p.join(tempDir.path, 'fake.png'));
        await fakePng.writeAsString('this is definitely not a png file');
        await expectLater(
          () => imageStore.importFromSourcePath(fakePng.path),
          throwsA(isA<GoalImageImportException>()),
        );

        // Reject empty file.
        final emptyFile = File(p.join(tempDir.path, 'empty.jpg'));
        await emptyFile.writeAsBytes(const <int>[]);
        await expectLater(
          () => imageStore.importFromSourcePath(emptyFile.path),
          throwsA(isA<GoalImageImportException>()),
        );

        // Reject missing file.
        await expectLater(
          () => imageStore.importFromSourcePath(
            p.join(tempDir.path, 'does_not_exist.png'),
          ),
          throwsA(isA<GoalImageImportException>()),
        );

        // Reject oversized file (> 15 MB) using sparse write or >15MB buffer.
        final oversized = File(p.join(tempDir.path, 'huge.png'));
        final raf = await oversized.open(mode: FileMode.write);
        try {
          await raf.writeFrom(_minimalPngBytes());
          await raf.setPosition(LocalGoalImageStore.maxFileSizeBytes + 1);
          await raf.writeByte(0x01);
        } finally {
          await raf.close();
        }
        await expectLater(
          () => imageStore.importFromSourcePath(oversized.path),
          throwsA(
            isA<GoalImageImportException>().having(
              (e) => e.message,
              'message',
              contains('15 МБ'),
            ),
          ),
        );

        // Graceful missing-file handling if managed file is deleted externally.
        final externalSrc = File(p.join(tempDir.path, 'ext.gif'));
        await externalSrc.writeAsBytes(_minimalGifBytes());
        final managedRef = await imageStore.importFromSourcePath(
          externalSrc.path,
        );
        final resolvedBefore = await imageStore.resolveReadableFile(managedRef);
        expect(resolvedBefore, isNotNull);
        await resolvedBefore!.delete();
        expect(await imageStore.resolveReadableFile(managedRef), isNull);
        // Deleting already-missing managed image is a safe no-op.
        await imageStore.deleteManagedImage(managedRef);

        // Path-traversal attempts are blocked and never delete sibling files.
        final outsideSecret = File(p.join(tempDir.path, 'outside_secret.txt'));
        await outsideSecret.writeAsString('do not delete');
        expect(
          await imageStore.resolveReadableFile('../outside_secret.txt'),
          isNull,
        );
        await imageStore.deleteManagedImage('../outside_secret.txt');
        await imageStore.deleteManagedImage('/etc/passwd');
        expect(await outsideSecret.exists(), isTrue);
      },
    );

    test(
      'validation errors reject bad inputs cleanly via Rust without persisting or leaking images',
      () async {
        final srcPng = File(p.join(tempDir.path, 'unused.png'));
        await srcPng.writeAsBytes(_minimalPngBytes());

        Future<void> expectCleanValidationError(
          Future<Object?> Function() action,
        ) async {
          try {
            await action();
            fail('Expected GoalValidationException');
          } on GoalValidationException catch (e) {
            expect(e.message.trim(), isNotEmpty);
            expect(e.message, isNot(contains('AnyhowException')));
            expect(e.message, isNot(contains('FrbException')));
            expect(e.message, isNot(contains('Stack backtrace')));
          }
        }

        // Empty name
        await expectCleanValidationError(
          () => controller.createGoal(
            rawName: '   ',
            rawTargetAmount: '1000',
            currency: CurrencyDto.uzs,
            sourceImagePath: srcPng.path,
          ),
        );

        // Negative target
        await expectCleanValidationError(
          () => controller.createGoal(
            rawName: 'Ноутбук',
            rawTargetAmount: '-500',
            currency: CurrencyDto.usd,
            sourceImagePath: srcPng.path,
          ),
        );

        // Zero target
        await expectCleanValidationError(
          () => controller.createGoal(
            rawName: 'Ноутбук',
            rawTargetAmount: '0',
            currency: CurrencyDto.eur,
            sourceImagePath: srcPng.path,
          ),
        );

        // Disallowed decimal in UZS
        await expectCleanValidationError(
          () => controller.createGoal(
            rawName: 'Смартфон',
            rawTargetAmount: '100.50',
            currency: CurrencyDto.uzs,
            sourceImagePath: srcPng.path,
          ),
        );

        // Past deadline
        await expectCleanValidationError(
          () => controller.createGoal(
            rawName: 'Поездка',
            rawTargetAmount: '500',
            currency: CurrencyDto.usd,
            deadline: DateTime.utc(2026, 6, 14), // fakeNow is 2026-06-15
            sourceImagePath: srcPng.path,
          ),
        );

        // Deadline > 25 years ahead
        await expectCleanValidationError(
          () => controller.createGoal(
            rawName: 'Пенсия',
            rawTargetAmount: '50000',
            currency: CurrencyDto.usd,
            deadline: DateTime.utc(2051, 6, 16),
            sourceImagePath: srcPng.path,
          ),
        );

        // Nothing persisted and no managed images leaked.
        expect(controller.goals, isEmpty);
        expect(await repository.listGoals(), isEmpty);
        final managedFiles = await imageStore.imagesDirectory.exists()
            ? await imageStore.imagesDirectory.list().toList()
            : const <FileSystemEntity>[];
        expect(managedFiles, isEmpty);
      },
    );

    test(
      'multiple goals and mixed currencies never mix or convert portfolio totals',
      () async {
        await controller.createGoal(
          rawName: 'UZS цель 1',
          rawTargetAmount: '10 000 000',
          currency: CurrencyDto.uzs,
        );
        expect(controller.hasMixedCurrencies, isFalse);

        await controller.createGoal(
          rawName: 'UZS цель 2',
          rawTargetAmount: '5 000 000',
          currency: CurrencyDto.uzs,
        );
        expect(controller.hasMixedCurrencies, isFalse);

        await controller.createGoal(
          rawName: 'USD цель 1',
          rawTargetAmount: '1 200.50',
          currency: CurrencyDto.usd,
        );
        expect(controller.hasMixedCurrencies, isTrue);

        expect(controller.sameCurrencyGoalCount(CurrencyDto.uzs), 2);
        expect(controller.sameCurrencyGoalCount(CurrencyDto.usd), 1);
        expect(controller.sameCurrencyGoalCount(CurrencyDto.eur), 0);

        final uzsSummary = controller.sameCurrencySummary(CurrencyDto.uzs);
        expect(uzsSummary, isNotNull);
        expect(uzsSummary!.currency, CurrencyDto.uzs);
        expect(uzsSummary.goalCount, 2);
        expect(uzsSummary.totalTargetMinor, 15000000);
        expect(uzsSummary.totalSavedMinor, 0);
        expect(uzsSummary.totalRemainingMinor, 15000000);

        final usdSummary = controller.sameCurrencySummary(CurrencyDto.usd);
        expect(usdSummary, isNotNull);
        expect(usdSummary!.currency, CurrencyDto.usd);
        expect(usdSummary.goalCount, 1);
        expect(usdSummary.totalTargetMinor, 120050);
        expect(usdSummary.totalSavedMinor, 0);

        expect(controller.sameCurrencySummary(CurrencyDto.eur), isNull);
      },
    );

    test(
      'rolls back newly imported managed image when database insert or update fails',
      () async {
        final failingController = GoalsController(
          repository: _FailingWriteRepository(),
          imageStore: imageStore,
          engine: engine,
          clock: () => fakeNow,
        );
        addTearDown(failingController.dispose);

        final srcPng = File(p.join(tempDir.path, 'rollback.png'));
        await srcPng.writeAsBytes(_minimalPngBytes());

        await expectLater(
          () => failingController.createGoal(
            rawName: 'Откат создания',
            rawTargetAmount: '5000',
            currency: CurrencyDto.uzs,
            sourceImagePath: srcPng.path,
          ),
          throwsStateError,
        );

        final afterCreate = await imageStore.imagesDirectory.exists()
            ? await imageStore.imagesDirectory.list().toList()
            : const <FileSystemEntity>[];
        expect(afterCreate, isEmpty);

        final existing = SavingsGoal(
          id: generateGoalId(),
          name: 'Существующая',
          targetMinor: 1000,
          savedMinor: 0,
          currency: CurrencyDto.uzs,
          isFeatured: true,
          createdAt: fakeNow,
          updatedAt: fakeNow,
        );

        await expectLater(
          () => failingController.updateGoal(
            existing: existing,
            rawName: 'Откат обновления',
            rawTargetAmount: '2000',
            currency: CurrencyDto.uzs,
            newSourceImagePath: srcPng.path,
          ),
          throwsStateError,
        );

        final afterUpdate = await imageStore.imagesDirectory.exists()
            ? await imageStore.imagesDirectory.list().toList()
            : const <FileSystemEntity>[];
        expect(afterUpdate, isEmpty);
      },
    );
  });
}
