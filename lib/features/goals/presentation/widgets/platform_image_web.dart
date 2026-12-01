import 'package:material_ui/material_ui.dart';

/// Builds a cover image widget on Web (supports `data:` / `blob:` / HTTP URLs).
Widget buildPlatformFileImage(
  String path, {
  required WidgetBuilder fallbackBuilder,
}) {
  if (path.startsWith('data:') ||
      path.startsWith('blob:') ||
      path.startsWith('http://') ||
      path.startsWith('https://')) {
    return Image.network(
      path,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, stackTrace) => fallbackBuilder(context),
    );
  }
  return Builder(builder: fallbackBuilder);
}
