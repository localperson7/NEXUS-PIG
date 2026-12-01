import 'dart:io'
    if (dart.library.js_interop) '../../../core/platform/io_file_stub.dart';

/// Thrown when importing a user-selected goal image fails validation or I/O.
class GoalImageImportException implements Exception {
  const GoalImageImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Manages app-private copies of user-selected goal images.
abstract class GoalImageStore {
  /// Validates and atomically copies the image at [sourcePath] into app-managed
  /// local storage, returning its managed reference (e.g., `<uuid>.jpg`).
  ///
  /// Throws [GoalImageImportException] if the file is missing, empty, exceeds
  /// size limits, or fails image magic-byte validation.
  Future<String> importFromSourcePath(String sourcePath);

  /// Resolves [managedRef] into a readable, non-empty [File], or returns `null`
  /// when the reference is empty, invalid, or the underlying file is missing.
  Future<File?> resolveReadableFile(String? managedRef);

  /// Deletes the managed image identified by [managedRef].
  ///
  /// Must be a safe no-op if the file is already missing and must strictly
  /// prevent path traversal outside the managed image directory.
  Future<void> deleteManagedImage(String managedRef);
}
