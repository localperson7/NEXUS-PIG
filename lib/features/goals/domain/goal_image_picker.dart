import 'package:file_selector/file_selector.dart';

/// Abstraction over platform file picking for goal images.
abstract class GoalImagePicker {
  /// Opens a platform file picker for images and returns the selected local
  /// file path, or `null` if the user cancelled.
  Future<String?> pickImagePath();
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
