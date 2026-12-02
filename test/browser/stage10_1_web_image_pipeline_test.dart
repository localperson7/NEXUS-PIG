// Runs in a real browser: flutter test --platform chrome test/browser
@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:nexus_pig/features/web/goal_image_validation.dart';
import 'package:nexus_pig/features/web/web_goal_image_store.dart';
// Conditional like the app itself, so analysis (VM) and the browser run
// resolve the same types the production code uses.
import 'package:nexus_pig/features/web/web_image_bridge_stub.dart'
    if (dart.library.js_interop) 'package:nexus_pig/features/web/web_image_bridge_web.dart';
import 'package:nexus_pig/features/web/web_storage_bridge_stub.dart'
    if (dart.library.js_interop) 'package:nexus_pig/features/web/web_storage_bridge_web.dart';

import 'goal_image_fixtures.dart';

Future<JSAny?> _evalAsync(String script) async {
  final result = globalContext.callMethod<JSAny?>('eval'.toJS, script.toJS);
  if (result != null && result.isA<JSPromise>()) {
    return (result as JSPromise<JSAny?>).toDart;
  }
  return result;
}

Future<void> _deleteDb() => _evalAsync('''
  new Promise((resolve) => {
    const r = indexedDB.deleteDatabase('nexus_pig_db');
    r.onsuccess = r.onerror = r.onblocked = () => resolve(null);
  })
''');

WebPickedFile _file(String b64, [String type = '']) =>
    WebPickedFile.fromBytes(base64Decode(b64), type: type);

Matcher _importError(String message) => throwsA(
  isA<GoalImageImportException>().having((e) => e.message, 'message', message),
);

void main() {
  const bridge = WebImageBridge();

  group('Real browser decode / resize pipeline', () {
    test('JPEG is decoded and re-encoded as JPEG', () async {
      final out = await bridge.process(_file(smallJpegB64, 'image/jpeg'));
      expect(out.mimeType, 'image/jpeg');
      expect((out.width, out.height), (64, 48));
      expect(sniffGoalImageFormat(out.bytes), GoalImageFormat.jpeg);
    });

    test('PNG with transparency stays PNG', () async {
      final out = await bridge.process(_file(alphaPngB64, 'image/png'));
      expect(out.mimeType, 'image/png');
      expect((out.width, out.height), (40, 40));
    });

    test('WebP is supported', () async {
      final out = await bridge.process(_file(photoWebpB64, 'image/webp'));
      expect((out.width, out.height), (50, 30));
    });

    test('EXIF orientation 6 is applied (80x40 stored → 40x80)', () async {
      final out = await bridge.process(_file(exifRot6JpegB64, 'image/jpeg'));
      expect((out.width, out.height), (40, 80));
    });

    test('corrupt, unsupported and oversized-dimension files fail clearly', () {
      expect(
        bridge.process(_file(corruptJpegB64, 'image/jpeg')),
        _importError(GoalImageLimits.corruptImage),
      );
      expect(
        bridge.process(_file(notImageB64, 'text/plain')),
        _importError(GoalImageLimits.unsupportedFormat),
      );
      expect(
        bridge.process(_file(hugeDimsPngB64, 'image/png')),
        _importError(GoalImageLimits.tooManyPixels),
      );
      expect(
        bridge.process(WebPickedFile.fromBytes(Uint8List(0))),
        _importError(GoalImageLimits.emptyFile),
      );
    });

    test('HEIC either decodes (Safari) or fails with HEIC guidance', () async {
      try {
        final out = await bridge.process(_file(sampleHeicB64, 'image/heic'));
        expect(out.mimeType, 'image/jpeg');
      } on GoalImageImportException catch (e) {
        expect(e.message, GoalImageLimits.heicNotDecodable);
      }
    });

    test('a 12 MP camera-sized JPEG is downsized to 1280 px', () async {
      final bytes = await _evalAsync('''
        (async () => {
          const c = document.createElement('canvas');
          c.width = 4032; c.height = 3024;
          const g = c.getContext('2d');
          for (let i = 0; i < 400; i++) {
            g.fillStyle = 'hsl(' + (i * 37 % 360) + ',70%,50%)';
            g.fillRect((i * 97) % 4032, (i * 53) % 3024, 300, 200);
          }
          const blob = await new Promise((r) => c.toBlob(r, 'image/jpeg', 0.95));
          return new Uint8Array(await blob.arrayBuffer());
        })()
      ''');
      final source = (bytes! as JSUint8Array).toDart;
      expect(source.length, greaterThan(200 * 1024));
      final out = await bridge.process(
        WebPickedFile.fromBytes(source, type: 'image/jpeg'),
      );
      expect((out.width, out.height), (1280, 960));
      expect(out.bytes.length, lessThan(source.length));
      expect(out.bytes.length, lessThan(1024 * 1024));
    });
  });

  group('Real IndexedDB goal_images store', () {
    setUp(_deleteDb);

    test('v1 → v2 upgrade preserves financial stores', () async {
      // Seed an exact Stage 10 (v1) database.
      await _evalAsync('''
        new Promise((resolve, reject) => {
          const req = indexedDB.open('nexus_pig_db', 1);
          req.onupgradeneeded = () => {
            const db = req.result;
            const keys = {goals:'id', transactions:'id', savings_plans:'id',
              future_me_letters:'goal_id', exchange_rates:'pair_key',
              settings:'key', meta:'key'};
            for (const [n, k] of Object.entries(keys)) {
              db.createObjectStore(n, {keyPath: k});
            }
          };
          req.onsuccess = () => {
            const db = req.result;
            const tx = db.transaction(['goals','transactions','meta'], 'readwrite');
            tx.objectStore('goals').put({id:'g-1', name:'MacBook',
              target_minor:'100000', saved_minor:'25000', currency:'USD',
              deadline_iso:null, image_ref:null, is_featured:true,
              created_at_ms:1, updated_at_ms:1});
            tx.objectStore('transactions').put({id:'tx-1', goal_id:'g-1'});
            tx.objectStore('meta').put({key:'migration_v1_complete', value:true});
            tx.oncomplete = () => { db.close(); resolve(null); };
            tx.onerror = () => reject(tx.error);
          };
          req.onerror = () => reject(req.error);
        })
      ''');

      final storage = PlatformWebStorage();
      await storage.open();
      final stores = await storage.readAllStores();
      expect(stores['goals']!.single['name'], 'MacBook');
      expect(stores['goals']!.single['saved_minor'], '25000');
      expect(stores['transactions']!.single['id'], 'tx-1');
      expect(await storage.listGoalImageIds(), isEmpty);
    });

    test(
      'images persist across connections and survive snapshot commits',
      () async {
        final storage = PlatformWebStorage();
        final images = WebGoalImageStore(storage);
        final preview = images.stage(
          await bridge.process(_file(smallJpegB64, 'image/jpeg')),
        );
        expect(preview, startsWith('blob:'));
        final ref = await images.importFromSourcePath(preview);

        // Financial snapshot commits clear-and-rewrite their stores only.
        await storage.writeAllStores(<String, List<Map<String, Object?>>>{});
        expect(await storage.listGoalImageIds(), <String>[ref]);

        // A new connection (browser restart) still reads the bytes.
        final reopened = PlatformWebStorage();
        final record = await reopened.getGoalImage(ref);
        expect(record, isNotNull);
        expect(record!.mimeType, 'image/jpeg');
        expect(sniffGoalImageFormat(record.bytes), GoalImageFormat.jpeg);
        final file = await WebGoalImageStore(reopened).resolveReadableFile(ref);
        expect(file?.path, startsWith('blob:'));

        await WebGoalImageStore(reopened).deleteManagedImage(ref);
        expect(await reopened.getGoalImage(ref), isNull);
        expect(await reopened.listGoalImageIds(), isEmpty);
      },
    );
  });
}
