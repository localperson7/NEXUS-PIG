import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'dart:io'
    if (dart.library.js_interop) 'package:nexus_pig/core/platform/io_file_stub.dart';

import 'package:nexus_pig/features/goals/domain/goal_image_picker.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';

import 'goal_image_validation.dart';
import 'web_image_bridge_stub.dart'
    if (dart.library.js_interop) 'web_image_bridge_web.dart';
import 'web_storage_bridge_stub.dart'
    if (dart.library.js_interop) 'web_storage_bridge_web.dart';

/// Browser goal image store backed by the IndexedDB `goal_images` store.
///
/// Flow: [WebGoalImagePicker] processes a picked file and [stage]s it under a
/// temporary `blob:` preview URL. When the goal is saved, the controller calls
/// [importFromSourcePath] with that URL, which writes the bytes to IndexedDB
/// under a new managed reference (`web-<32 hex>.<ext>`). Old images are only
/// deleted by the controller after the goal record is committed, so a failed
/// save never loses the previous picture.
class WebGoalImageStore implements GoalImageStore {
  WebGoalImageStore(
    this._storage, {
    this._bridge = const WebImageBridge(),
    Random? random,
    DateTime Function()? clock,
  }) : _random = random ?? Random.secure(),
       _clock = clock ?? DateTime.now;

  /// How many unsaved picks keep a live preview URL before the oldest is
  /// released.
  static const int maxStagedImages = 3;

  static final RegExp _refPattern = RegExp(
    r'^web-[0-9a-f]{32}\.(jpg|png|webp)$',
  );

  final PlatformWebStorage _storage;
  final WebImageBridge _bridge;
  final Random _random;
  final DateTime Function() _clock;

  final LinkedHashMap<String, ProcessedGoalImage> _staged =
      LinkedHashMap<String, ProcessedGoalImage>();
  final Map<String, String> _resolvedUrls = <String, String>{};
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};

  /// Whether [ref] has the shape of a Web-managed image reference.
  static bool isManagedRef(String ref) => _refPattern.hasMatch(ref);

  /// Number of staged (picked but not yet saved) images.
  @visibleForTesting
  int get stagedCount => _staged.length;

  /// Number of managed images with a live display URL.
  @visibleForTesting
  int get resolvedUrlCount => _resolvedUrls.length;

  /// Holds a processed image in memory and returns a preview `blob:` URL.
  String stage(ProcessedGoalImage image) {
    final url = _bridge.createObjectUrl(image.bytes, image.mimeType);
    _staged[url] = image;
    while (_staged.length > maxStagedImages) {
      final oldest = _staged.keys.first;
      _staged.remove(oldest);
      _bridge.revokeObjectUrl(oldest);
    }
    return url;
  }

  @override
  Future<String> importFromSourcePath(String sourcePath) async {
    final staged = _staged[sourcePath.trim()];
    if (staged == null) {
      throw const GoalImageImportException(GoalImageLimits.stagedMissing);
    }
    final ref = 'web-${_randomHex(16)}.${staged.extension}';
    try {
      await _storage.putGoalImage(
        StoredGoalImage(
          id: ref,
          bytes: staged.bytes,
          mimeType: staged.mimeType,
          width: staged.width,
          height: staged.height,
          createdAtMs: _clock().toUtc().millisecondsSinceEpoch,
        ),
      );
    } on WebStorageQuotaExceededException {
      throw const GoalImageImportException(GoalImageLimits.quotaExceeded);
    } catch (_) {
      throw const GoalImageImportException(GoalImageLimits.writeFailed);
    }
    return ref;
  }

  @override
  Future<File?> resolveReadableFile(String? managedRef) async {
    final ref = managedRef?.trim();
    if (ref == null || ref.isEmpty || !isManagedRef(ref)) return null;
    final cached = _resolvedUrls[ref];
    if (cached != null) return File(cached);
    // Concurrent slots showing the same goal share one read and one URL.
    final url = await (_inFlight[ref] ??= _loadUrl(ref).whenComplete(() {
      _inFlight.remove(ref);
    }));
    return url == null ? null : File(url);
  }

  Future<String?> _loadUrl(String ref) async {
    final StoredGoalImage? record;
    try {
      record = await _storage.getGoalImage(ref);
    } catch (_) {
      return null;
    }
    if (record == null || record.bytes.isEmpty) return null;
    final url = _bridge.createObjectUrl(record.bytes, record.mimeType);
    _resolvedUrls[ref] = url;
    return url;
  }

  @override
  Future<void> deleteManagedImage(String managedRef) async {
    final ref = managedRef.trim();
    if (!isManagedRef(ref)) return;
    await _storage.deleteGoalImage(ref);
    final url = _resolvedUrls.remove(ref);
    if (url != null) _bridge.revokeObjectUrl(url);
  }

  /// Deletes stored images that no goal references (e.g. left behind by a
  /// tab closed between the image write and the goal commit). Returns the
  /// number of removed records. Only call when no save is in flight.
  Future<int> removeOrphans(Iterable<String?> referencedRefs) async {
    final referenced = <String>{
      for (final r in referencedRefs)
        if (r != null && r.trim().isNotEmpty) r.trim(),
    };
    final ids = await _storage.listGoalImageIds();
    var removed = 0;
    for (final id in ids) {
      if (referenced.contains(id)) continue;
      await _storage.deleteGoalImage(id);
      final url = _resolvedUrls.remove(id);
      if (url != null) _bridge.revokeObjectUrl(url);
      removed++;
    }
    return removed;
  }

  String _randomHex(int bytes) {
    final buffer = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}

/// Browser goal image picker: native chooser → validation → resize → stage.
class WebGoalImagePicker implements ProcessingGoalImagePicker {
  WebGoalImagePicker(
    this._store, {
    this._bridge = const WebImageBridge(),
    this._pickFile,
  });

  final WebGoalImageStore _store;
  final WebImageBridge _bridge;
  final Future<WebPickedFile?> Function()? _pickFile;
  final ValueNotifier<bool> _processing = ValueNotifier<bool>(false);

  @override
  ValueListenable<bool> get isProcessing => _processing;

  @override
  Future<String?> pickImagePath() async {
    // The chooser is opened synchronously (before the first await) so iOS
    // Safari treats it as part of the tap gesture.
    final file = await (_pickFile ?? _bridge.pickFile)();
    if (file == null) return null;
    _processing.value = true;
    try {
      final processed = await _bridge.process(file);
      return _store.stage(processed);
    } on GoalImageImportException {
      rethrow;
    } catch (_) {
      throw const GoalImageImportException(GoalImageLimits.encodeFailed);
    } finally {
      _processing.value = false;
    }
  }
}
