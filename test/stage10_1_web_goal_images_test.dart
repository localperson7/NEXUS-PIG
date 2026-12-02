import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:nexus_pig/features/goals/state/goals_controller.dart';
import 'package:nexus_pig/features/settings/domain/app_info.dart';
import 'package:nexus_pig/features/web/goal_image_validation.dart';
import 'package:nexus_pig/features/web/web_goal_image_store.dart';
import 'package:nexus_pig/features/web/web_image_bridge_stub.dart';
import 'package:nexus_pig/features/web/web_local_persistence.dart';
import 'package:nexus_pig/features/web/web_savings_engine.dart';
import 'package:nexus_pig/features/web/web_storage_bridge_stub.dart';
import 'package:nexus_pig/src/rust/api/savings.dart';

Uint8List _fixture(String name) =>
    File('test/fixtures/goal_images/$name').readAsBytesSync();

/// A browser session over persistent [storage]; reopening simulates a PWA
/// restart (in-memory caches and object URLs are discarded).
class _Session {
  _Session._(this.store, this.images, this.controller, this.picker);

  final WebLocalStore store;
  final WebGoalImageStore images;
  final GoalsController controller;
  final WebGoalImagePicker picker;
  WebPickedFile? Function() nextPick = () => null;

  static Future<_Session> open(PlatformWebStorage storage) async {
    final store = await WebLocalStore.open(storage: storage);
    final images = WebGoalImageStore(storage);
    final controller = GoalsController(
      repository: WebGoalsRepository(store),
      transactionsRepository: WebTransactionsRepository(store),
      imageStore: images,
      engine: const WebSavingsEngine(),
      clock: () => DateTime.utc(2026, 12, 2, 12),
    );
    await controller.load();
    late final _Session session;
    final picker = WebGoalImagePicker(
      images,
      pickFile: () async => session.nextPick(),
    );
    session = _Session._(store, images, controller, picker);
    return session;
  }

  Future<String?> pick(String fixture) {
    nextPick = () => WebPickedFile.fromBytes(_fixture(fixture));
    return picker.pickImagePath();
  }
}

void main() {
  late PlatformWebStorage storage;

  setUp(() => storage = PlatformWebStorage());

  group('Stage 10.1 — format sniffing and limits', () {
    test('detects JPEG, PNG, WebP, HEIC and rejects others', () {
      expect(sniffGoalImageFormat(_fixture('small.jpg')), GoalImageFormat.jpeg);
      expect(sniffGoalImageFormat(_fixture('alpha.png')), GoalImageFormat.png);
      expect(
        sniffGoalImageFormat(_fixture('photo.webp')),
        GoalImageFormat.webp,
      );
      expect(
        sniffGoalImageFormat(_fixture('sample.heic')),
        GoalImageFormat.heic,
      );
      expect(
        sniffGoalImageFormat(_fixture('not_image.txt')),
        GoalImageFormat.unsupported,
      );
      expect(sniffGoalImageFormat(Uint8List(0)), GoalImageFormat.unsupported);
    });

    test('parses header dimensions without decoding', () {
      final jpeg = parseGoalImageDimensions(
        _fixture('small.jpg'),
        GoalImageFormat.jpeg,
      )!;
      expect((jpeg.width, jpeg.height), (64, 48));
      final png = parseGoalImageDimensions(
        _fixture('alpha.png'),
        GoalImageFormat.png,
      )!;
      expect((png.width, png.height), (40, 40));
      final webp = parseGoalImageDimensions(
        _fixture('photo.webp'),
        GoalImageFormat.webp,
      )!;
      expect((webp.width, webp.height), (50, 30));
      final huge = parseGoalImageDimensions(
        _fixture('huge_dims.png'),
        GoalImageFormat.png,
      )!;
      expect(huge.pixels, greaterThan(GoalImageLimits.maxSourcePixels));
    });

    test('fits large photos within the output side without upscaling', () {
      final fitted = fitGoalImageWithin(4032, 3024, 1280);
      expect((fitted.width, fitted.height), (1280, 960));
      final portrait = fitGoalImageWithin(3024, 4032, 1280);
      expect((portrait.width, portrait.height), (960, 1280));
      final small = fitGoalImageWithin(64, 48, 1280);
      expect((small.width, small.height), (64, 48));
    });
  });

  group('Stage 10.1 — Web goal image lifecycle', () {
    test('cancelled selection returns null and changes nothing', () async {
      final s = await _Session.open(storage);
      s.nextPick = () => null;
      expect(await s.picker.pickImagePath(), isNull);
      expect(s.images.stagedCount, 0);
      expect(s.picker.isProcessing.value, isFalse);
      expect(await storage.listGoalImageIds(), isEmpty);
    });

    test('select → save → persists across restart', () async {
      final s = await _Session.open(storage);
      final preview = await s.pick('small.jpg');
      expect(preview, startsWith('blob:'));
      expect(s.picker.isProcessing.value, isFalse);

      final goal = await s.controller.createGoal(
        rawName: 'Камера',
        rawTargetAmount: '1000',
        currency: CurrencyDto.usd,
        sourceImagePath: preview,
      );
      expect(WebGoalImageStore.isManagedRef(goal.imagePath!), isTrue);
      expect(await storage.listGoalImageIds(), <String>[goal.imagePath!]);

      // Restart: fresh store, fresh caches, same IndexedDB.
      final restarted = await _Session.open(storage);
      final reloaded = restarted.controller.goals.single;
      expect(reloaded.imagePath, goal.imagePath);
      final file = await restarted.images.resolveReadableFile(
        reloaded.imagePath,
      );
      expect(file, isNotNull);
      expect(file!.path, startsWith('blob:'));
      final stored = await storage.getGoalImage(goal.imagePath!);
      expect(stored!.bytes, _fixture('small.jpg'));
      expect(stored.mimeType, 'image/jpeg');
    });

    test('replacing keeps the old image until the new save commits', () async {
      final s = await _Session.open(storage);
      final first = await s.controller.createGoal(
        rawName: 'Велосипед',
        rawTargetAmount: '500',
        currency: CurrencyDto.usd,
        sourceImagePath: await s.pick('small.jpg'),
      );
      final oldRef = first.imagePath!;

      // A failed replacement write must not touch the existing image.
      final replacement = await s.pick('alpha.png');
      storage.failNextImageWriteWithQuota = true;
      await expectLater(
        s.controller.updateGoal(
          existing: first,
          rawName: first.name,
          rawTargetAmount: '500',
          currency: CurrencyDto.usd,
          newSourceImagePath: replacement,
        ),
        throwsA(
          isA<GoalImageImportException>().having(
            (e) => e.message,
            'message',
            GoalImageLimits.quotaExceeded,
          ),
        ),
      );
      expect(s.controller.goals.single.imagePath, oldRef);
      expect(await storage.listGoalImageIds(), <String>[oldRef]);

      // Retry with the same staged preview succeeds and removes the old one.
      final updated = await s.controller.updateGoal(
        existing: s.controller.goals.single,
        rawName: first.name,
        rawTargetAmount: '500',
        currency: CurrencyDto.usd,
        newSourceImagePath: replacement,
      );
      expect(updated.imagePath, isNot(oldRef));
      expect(updated.imagePath, endsWith('.png'));
      expect(await storage.listGoalImageIds(), <String>[updated.imagePath!]);
    });

    test('a failed goal commit rolls back the newly written image', () async {
      final s = await _Session.open(storage);
      final preview = await s.pick('small.jpg');
      storage.failNextWrite = true; // goal snapshot write fails
      await expectLater(
        s.controller.createGoal(
          rawName: 'Ноутбук',
          rawTargetAmount: '900',
          currency: CurrencyDto.usd,
          sourceImagePath: preview,
        ),
        throwsA(anything),
      );
      expect(await storage.listGoalImageIds(), isEmpty);
      expect(s.controller.goals, isEmpty);
    });

    test(
      'removing an image clears the goal and deletes stored bytes',
      () async {
        final s = await _Session.open(storage);
        final goal = await s.controller.createGoal(
          rawName: 'Часы',
          rawTargetAmount: '300',
          currency: CurrencyDto.usd,
          sourceImagePath: await s.pick('photo.webp'),
        );
        await s.images.resolveReadableFile(goal.imagePath);
        expect(s.images.resolvedUrlCount, 1);

        final updated = await s.controller.updateGoal(
          existing: goal,
          rawName: goal.name,
          rawTargetAmount: '300',
          currency: CurrencyDto.usd,
          removeImage: true,
        );
        expect(updated.imagePath, isNull);
        expect(await storage.listGoalImageIds(), isEmpty);
        expect(s.images.resolvedUrlCount, 0);
      },
    );

    test('deleting a goal deletes its image and keeps other data', () async {
      final s = await _Session.open(storage);
      final keep = await s.controller.createGoal(
        rawName: 'Резерв',
        rawTargetAmount: '1000',
        currency: CurrencyDto.usd,
      );
      await s.controller.recordDeposit(goalId: keep.id, rawAmount: '125.50');
      final doomed = await s.controller.createGoal(
        rawName: 'Телефон',
        rawTargetAmount: '800',
        currency: CurrencyDto.usd,
        sourceImagePath: await s.pick('small.jpg'),
      );

      await s.controller.deleteGoal(doomed.id);
      expect(await storage.listGoalImageIds(), isEmpty);

      final restarted = await _Session.open(storage);
      final goals = restarted.controller.goals;
      expect(goals.map((g) => g.id), <String>[keep.id]);
      expect(goals.single.savedMinor, 12550);
      final counts = await storage.readStoreCounts();
      expect(counts['transactions'], 1);
    });

    test('orphaned images are removed on startup sweep only', () async {
      final s = await _Session.open(storage);
      final goal = await s.controller.createGoal(
        rawName: 'Гитара',
        rawTargetAmount: '400',
        currency: CurrencyDto.usd,
        sourceImagePath: await s.pick('small.jpg'),
      );
      await storage.putGoalImage(
        StoredGoalImage(
          id: 'web-${'a' * 32}.jpg',
          bytes: _fixture('small.jpg'),
          mimeType: 'image/jpeg',
          width: 64,
          height: 48,
          createdAtMs: 0,
        ),
      );
      final removed = await s.images.removeOrphans(
        s.controller.goals.map((g) => g.imagePath),
      );
      expect(removed, 1);
      expect(await storage.listGoalImageIds(), <String>[goal.imagePath!]);
    });

    test(
      'unsupported, corrupt, HEIC and oversized files are rejected',
      () async {
        final s = await _Session.open(storage);
        Future<void> expectRejected(WebPickedFile file, String message) async {
          s.nextPick = () => file;
          await expectLater(
            s.picker.pickImagePath(),
            throwsA(
              isA<GoalImageImportException>().having(
                (e) => e.message,
                'message',
                message,
              ),
            ),
          );
          expect(s.picker.isProcessing.value, isFalse);
        }

        await expectRejected(
          WebPickedFile.fromBytes(_fixture('not_image.txt')),
          GoalImageLimits.unsupportedFormat,
        );
        await expectRejected(
          WebPickedFile.fromBytes(
            Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 1, 2, 3, 4]),
          ),
          GoalImageLimits.corruptImage,
        );
        await expectRejected(
          WebPickedFile.fromBytes(Uint8List(0)),
          GoalImageLimits.emptyFile,
        );
        await expectRejected(
          WebPickedFile.fromBytes(_fixture('huge_dims.png')),
          GoalImageLimits.tooManyPixels,
        );
        await expectRejected(
          WebPickedFile.fromBytes(_fixture('sample.heic')),
          GoalImageLimits.heicNotDecodable,
        );
        final oversized = Uint8List(GoalImageLimits.maxSourceBytes + 1)
          ..setAll(0, _fixture('small.jpg'));
        await expectRejected(
          WebPickedFile.fromBytes(oversized),
          GoalImageLimits.tooLargeFile,
        );
        expect(s.images.stagedCount, 0);
        expect(await storage.listGoalImageIds(), isEmpty);
      },
    );

    test(
      'a generic IndexedDB write failure reports a Russian message',
      () async {
        final s = await _Session.open(storage);
        final preview = await s.pick('small.jpg');
        storage.failNextImageWrite = true;
        await expectLater(
          s.controller.createGoal(
            rawName: 'Кресло',
            rawTargetAmount: '200',
            currency: CurrencyDto.usd,
            sourceImagePath: preview,
          ),
          throwsA(
            isA<GoalImageImportException>().having(
              (e) => e.message,
              'message',
              GoalImageLimits.writeFailed,
            ),
          ),
        );
        expect(s.controller.goals, isEmpty);
      },
    );

    test('stale previews are released and reported clearly', () async {
      final s = await _Session.open(storage);
      final first = await s.pick('small.jpg');
      for (var i = 0; i < WebGoalImageStore.maxStagedImages; i++) {
        await s.pick('alpha.png');
      }
      expect(s.images.stagedCount, WebGoalImageStore.maxStagedImages);
      expect(WebImageBridge.liveObjectUrls.contains(first), isFalse);
      await expectLater(
        s.images.importFromSourcePath(first!),
        throwsA(
          isA<GoalImageImportException>().having(
            (e) => e.message,
            'message',
            GoalImageLimits.stagedMissing,
          ),
        ),
      );
    });

    test('foreign or malformed refs never resolve or delete', () async {
      final s = await _Session.open(storage);
      expect(await s.images.resolveReadableFile('../etc/passwd'), isNull);
      expect(await s.images.resolveReadableFile('abc.jpg'), isNull);
      expect(await s.images.resolveReadableFile(null), isNull);
      await s.images.deleteManagedImage('../../x'); // no-op, no throw
    });

    test('image writes do not disturb the snapshot stores', () async {
      final s = await _Session.open(storage);
      final goal = await s.controller.createGoal(
        rawName: 'Мотоцикл',
        rawTargetAmount: '5000',
        currency: CurrencyDto.usd,
      );
      await s.controller.recordDeposit(goalId: goal.id, rawAmount: '10');
      final before = await storage.readAllStores();
      await s.controller.updateGoal(
        existing: s.controller.goals.single,
        rawName: goal.name,
        rawTargetAmount: '5000',
        currency: CurrencyDto.usd,
        newSourceImagePath: await s.pick('small.jpg'),
      );
      final after = await storage.readAllStores();
      expect(after['transactions'], before['transactions']);
      expect(after['settings'], before['settings']);
      expect(after['goals']!.single['saved_minor'], '1000');
      expect(after['goals']!.single['image_ref'], isNotNull);
    });

    test('export discloses that images are not included', () async {
      final s = await _Session.open(storage);
      await s.controller.createGoal(
        rawName: 'Фото',
        rawTargetAmount: '100',
        currency: CurrencyDto.usd,
        sourceImagePath: await s.pick('small.jpg'),
      );
      final doc = await WebExportService(
        s.store,
        appInfo: const AppInfo(
          version: '1.0.0',
          buildNumber: '1',
          rustCoreVersion: 'web',
        ),
      ).buildDocument();
      expect(doc['includes_goal_images'], isFalse);
      final goals = doc['goals']! as List<Object?>;
      expect((goals.single! as Map<String, Object?>)['has_image'], isTrue);
      expect(doc.toString(), isNot(contains('blob:')));
    });
  });
}
