import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Builds a cover image widget on Web (supports `data:` / `blob:` / HTTP URLs).
///
/// When [displaySize] is given, the image is decoded no larger than a square
/// of twice the slot's longest side (in physical pixels). This keeps aspect
/// ratios up to 2:1 crisp under [BoxFit.cover] while bounding GPU memory for
/// stored goal photos on iPhone.
Widget buildPlatformFileImage(
  String path, {
  required WidgetBuilder fallbackBuilder,
  Size? displaySize,
}) {
  if (path.startsWith('data:') ||
      path.startsWith('blob:') ||
      path.startsWith('http://') ||
      path.startsWith('https://')) {
    return Builder(
      builder: (context) {
        ImageProvider provider = NetworkImage(path);
        if (displaySize != null) {
          final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
          final side =
              (math.max(displaySize.width, displaySize.height) * dpr * 2)
                  .ceil()
                  .clamp(1, 1280);
          provider = ResizeImage(
            provider,
            width: side,
            height: side,
            policy: ResizeImagePolicy.fit,
          );
        }
        return Image(
          image: provider,
          fit: BoxFit.cover,
          width: displaySize?.width,
          height: displaySize?.height,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) =>
              fallbackBuilder(context),
        );
      },
    );
  }
  return Builder(builder: fallbackBuilder);
}
