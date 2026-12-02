import 'dart:io' as io;

import 'package:material_ui/material_ui.dart';

/// Builds a cover image widget from a native filesystem [io.File] path.
Widget buildPlatformFileImage(
  String path, {
  required WidgetBuilder fallbackBuilder,
  // Accepted for API parity with Web; native decoding is unchanged.
  Size? displaySize,
}) {
  return Image.file(
    io.File(path),
    fit: BoxFit.cover,
    filterQuality: FilterQuality.medium,
    errorBuilder: (context, error, stackTrace) => fallbackBuilder(context),
  );
}
