import 'dart:io';
import 'dart:typed_data';

import 'package:nexus_pig/features/goals/domain/goal_entity.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// App-managed local filesystem store for goal cover images.
///
/// Copies validated user-selected images into `<baseDir>/goal_images/` using
/// atomic `.tmp -> rename` writes, magic-byte validation (PNG/JPEG/WEBP/GIF),
/// a 15 MB size limit, and path-traversal-safe reference resolution.
class LocalGoalImageStore implements GoalImageStore {
  LocalGoalImageStore({required Directory baseDirectory})
    : _imagesDirectory = Directory(
        p.join(baseDirectory.path, imagesSubdirectory),
      );

  /// Maximum allowed image file size (15 MB).
  static const int maxFileSizeBytes = 15 * 1024 * 1024;

  /// Subdirectory under the app support base directory holding managed images.
  static const String imagesSubdirectory = 'goal_images';

  final Directory _imagesDirectory;

  /// Directory where managed image copies are persisted.
  Directory get imagesDirectory => _imagesDirectory;

  /// Creates a [LocalGoalImageStore] backed by `getApplicationSupportDirectory`.
  static Future<LocalGoalImageStore> createDefault() async {
    final appSupportDir = await getApplicationSupportDirectory();
    return LocalGoalImageStore(baseDirectory: appSupportDir);
  }

  @override
  Future<String> importFromSourcePath(String sourcePath) async {
    final trimmedPath = sourcePath.trim();
    if (trimmedPath.isEmpty) {
      throw const GoalImageImportException(
        'Не указан путь к файлу изображения.',
      );
    }

    final sourceFile = File(trimmedPath);
    if (!await sourceFile.exists()) {
      throw const GoalImageImportException(
        'Выбранный файл изображения не найден.',
      );
    }

    final int fileLength;
    try {
      fileLength = await sourceFile.length();
    } on FileSystemException {
      throw const GoalImageImportException(
        'Не удалось прочитать выбранный файл изображения.',
      );
    }

    if (fileLength <= 0) {
      throw const GoalImageImportException(
        'Файл изображения пустой или повреждён.',
      );
    }

    if (fileLength > maxFileSizeBytes) {
      throw const GoalImageImportException(
        'Файл слишком большой. Максимальный размер — 15 МБ.',
      );
    }

    final Uint8List header;
    try {
      header = await _readHeaderBytes(sourceFile, maxBytes: 16);
    } on FileSystemException {
      throw const GoalImageImportException(
        'Не удалось прочитать заголовок файла изображения.',
      );
    }

    final extension = _detectImageExtension(header);
    if (extension == null) {
      throw const GoalImageImportException(
        'Неподдерживаемый или повреждённый формат изображения. '
        'Поддерживаются PNG, JPEG, WEBP и GIF.',
      );
    }

    if (!await _imagesDirectory.exists()) {
      await _imagesDirectory.create(recursive: true);
    }

    final managedRef = '${generateGoalId()}.$extension';
    final targetFile = File(p.join(_imagesDirectory.path, managedRef));
    final tempFile = File(p.join(_imagesDirectory.path, '$managedRef.tmp'));

    try {
      await _copyFileAtomically(source: sourceFile, temp: tempFile, target: targetFile);
      return managedRef;
    } on GoalImageImportException {
      await _safeDeleteTemp(tempFile);
      rethrow;
    } catch (_) {
      await _safeDeleteTemp(tempFile);
      throw const GoalImageImportException(
        'Не удалось сохранить локальную копию изображения.',
      );
    }
  }

  @override
  Future<File?> resolveReadableFile(String? managedRef) async {
    final safeFile = _resolveSafeManagedFile(managedRef);
    if (safeFile == null) {
      return null;
    }

    try {
      if (!await safeFile.exists()) {
        return null;
      }
      final size = await safeFile.length();
      if (size <= 0) {
        return null;
      }
      return safeFile;
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> deleteManagedImage(String managedRef) async {
    final safeFile = _resolveSafeManagedFile(managedRef);
    if (safeFile == null) {
      return;
    }

    try {
      if (await safeFile.exists()) {
        await safeFile.delete();
      }
    } on FileSystemException {
      // Safe no-op if already removed concurrently.
    }
  }

  /// Resolves [managedRef] only if it is a safe, separator-free filename inside
  /// [_imagesDirectory], blocking any path-traversal attempts.
  File? _resolveSafeManagedFile(String? managedRef) {
    if (managedRef == null || managedRef.isEmpty) {
      return null;
    }

    if (managedRef != managedRef.trim()) {
      return null;
    }

    if (managedRef.contains('/') ||
        managedRef.contains('\\') ||
        managedRef.contains('..') ||
        managedRef == '.' ||
        p.basename(managedRef) != managedRef) {
      return null;
    }

    final normalizedRoot = p.normalize(_imagesDirectory.absolute.path);
    final candidatePath = p.normalize(p.join(normalizedRoot, managedRef));
    if (!p.isWithin(normalizedRoot, candidatePath)) {
      return null;
    }

    return File(candidatePath);
  }

  static Future<Uint8List> _readHeaderBytes(
    File file, {
    required int maxBytes,
  }) async {
    final raf = await file.open(mode: FileMode.read);
    try {
      return await raf.read(maxBytes);
    } finally {
      await raf.close();
    }
  }

  static String? _detectImageExtension(Uint8List bytes) {
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'png';
    }

    // JPEG: FF D8 FF
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }

    // WEBP: RIFF....WEBP
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 && // R
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x46 && // F
        bytes[8] == 0x57 && // W
        bytes[9] == 0x45 && // E
        bytes[10] == 0x42 && // B
        bytes[11] == 0x50) // P
    {
      return 'webp';
    }

    // GIF: GIF87a or GIF89a
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 && // G
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x38 && // 8
        (bytes[4] == 0x37 || bytes[4] == 0x39) && // 7 or 9
        bytes[5] == 0x61) // a
    {
      return 'gif';
    }

    return null;
  }

  static Future<void> _copyFileAtomically({
    required File source,
    required File temp,
    required File target,
  }) async {
    final sink = temp.openWrite(mode: FileMode.writeOnly);
    var totalWritten = 0;
    try {
      await for (final chunk in source.openRead()) {
        totalWritten += chunk.length;
        if (totalWritten > maxFileSizeBytes) {
          throw const GoalImageImportException(
            'Файл слишком большой. Максимальный размер — 15 МБ.',
          );
        }
        sink.add(chunk);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if (totalWritten <= 0) {
      throw const GoalImageImportException(
        'Файл изображения пустой или повреждён.',
      );
    }

    await temp.rename(target.path);
  }

  static Future<void> _safeDeleteTemp(File tempFile) async {
    try {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    } catch (_) {
      // Ignore cleanup failures for temporary files.
    }
  }
}
