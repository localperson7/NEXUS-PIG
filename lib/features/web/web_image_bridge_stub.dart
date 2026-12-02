import 'dart:typed_data';

import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';

import 'goal_image_validation.dart';

/// VM stand-in for a browser `File`, holding raw bytes.
class WebPickedFile {
  WebPickedFile._(this.bytes);

  factory WebPickedFile.fromBytes(Uint8List bytes, {String type = ''}) =>
      WebPickedFile._(Uint8List.fromList(bytes));

  final Uint8List bytes;

  int get size => bytes.length;
}

/// Headless VM implementation of the Web image pipeline used by unit tests.
///
/// Performs the same size, magic-byte and header-dimension validation as the
/// browser bridge but cannot decode pixels, so files whose dimensions cannot
/// be parsed are treated as corrupt and HEIC is treated as non-decodable.
class WebImageBridge {
  const WebImageBridge();

  static int _urlCounter = 0;

  /// Object URLs currently alive (exposed for leak assertions in tests).
  static final Set<String> liveObjectUrls = <String>{};

  Future<WebPickedFile?> pickFile() async => null;

  Future<ProcessedGoalImage> process(WebPickedFile file) async {
    final bytes = file.bytes;
    if (bytes.isEmpty) {
      throw const GoalImageImportException(GoalImageLimits.emptyFile);
    }
    if (bytes.length > GoalImageLimits.maxSourceBytes) {
      throw const GoalImageImportException(GoalImageLimits.tooLargeFile);
    }
    final format = sniffGoalImageFormat(bytes);
    if (format == GoalImageFormat.unsupported) {
      throw const GoalImageImportException(GoalImageLimits.unsupportedFormat);
    }
    if (format == GoalImageFormat.heic || format == GoalImageFormat.avif) {
      throw const GoalImageImportException(GoalImageLimits.heicNotDecodable);
    }
    final dims = parseGoalImageDimensions(bytes, format);
    if (dims == null) {
      throw const GoalImageImportException(GoalImageLimits.corruptImage);
    }
    if (dims.pixels > GoalImageLimits.maxSourcePixels) {
      throw const GoalImageImportException(GoalImageLimits.tooManyPixels);
    }
    final target = fitGoalImageWithin(
      dims.width,
      dims.height,
      GoalImageLimits.maxOutputSide,
    );
    return ProcessedGoalImage(
      bytes: Uint8List.fromList(bytes),
      mimeType: format == GoalImageFormat.png ? 'image/png' : 'image/jpeg',
      width: target.width,
      height: target.height,
    );
  }

  String createObjectUrl(Uint8List bytes, String mimeType) {
    final url = 'blob:nexus-test/${++_urlCounter}';
    liveObjectUrls.add(url);
    return url;
  }

  void revokeObjectUrl(String url) => liveObjectUrls.remove(url);
}
