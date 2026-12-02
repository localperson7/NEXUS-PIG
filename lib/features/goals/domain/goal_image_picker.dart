import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

/// Abstraction over platform file picking for goal images.
abstract class GoalImagePicker {
  /// Opens a platform file picker for images and returns the selected local
  /// file path, or `null` if the user cancelled.
  Future<String?> pickImagePath();
}

/// A picker that performs noticeable work (decoding, resizing) after the user
/// has chosen a file, and reports it so the UI can show progress.
abstract interface class ProcessingGoalImagePicker implements GoalImagePicker {
  /// `true` while a chosen image is being validated and processed.
  ValueListenable<bool> get isProcessing;
}

/// Production image picker backed by `package:file_selector`.
class FileSelectorGoalImagePicker implements GoalImagePicker {
  const FileSelectorGoalImagePicker();

  static const XTypeGroup _imagesTypeGroup = XTypeGroup(
    label: 'Изображения',
    extensions: <String>['png', 'jpg', 'jpeg', 'webp', 'gif'],
  );

  @override
  Future<String?> pickImagePath() async {
    final file = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[_imagesTypeGroup],
    );
    if (file == null || file.path.trim().isEmpty) {
      return null;
    }
    return file.path;
  }
}
