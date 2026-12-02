import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/motion/nexus_motion.dart';

import 'dart:io'
    if (dart.library.js_interop) 'package:nexus_pig/core/platform/io_file_stub.dart';

import 'package:nexus_pig/core/theme/nexus_colors.dart';
import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';
import 'package:nexus_pig/features/goals/presentation/widgets/platform_image_web.dart'
    if (dart.library.io) 'package:nexus_pig/features/goals/presentation/widgets/platform_image_io.dart';
import 'package:nexus_pig/features/home/presentation/widgets/pixel_product_artwork.dart';

/// Displays a goal's local cover photo, demo Pixel artwork, or a refined
/// minimalist geometric default illustration inside a hairline-bordered slot.
class GoalArtworkSlot extends StatefulWidget {
  const GoalArtworkSlot({
    super.key,
    this.width = 60,
    this.height = 74,
    this.borderRadius = 10,
    this.previewSourcePath,
    this.managedImageRef,
    this.imageStore,
    this.useDemoPixelArtwork = false,
  });

  final double width;
  final double height;
  final double borderRadius;
  final String? previewSourcePath;
  final String? managedImageRef;
  final GoalImageStore? imageStore;
  final bool useDemoPixelArtwork;

  @override
  State<GoalArtworkSlot> createState() => _GoalArtworkSlotState();
}

class _GoalArtworkSlotState extends State<GoalArtworkSlot> {
  File? _resolvedManagedFile;
  int _resolveGeneration = 0;

  @override
  void initState() {
    super.initState();
    _resolveManagedImageIfNeeded();
  }

  @override
  void didUpdateWidget(covariant GoalArtworkSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.managedImageRef != widget.managedImageRef ||
        oldWidget.imageStore != widget.imageStore ||
        oldWidget.previewSourcePath != widget.previewSourcePath) {
      _resolveManagedImageIfNeeded();
    }
  }

  Future<void> _resolveManagedImageIfNeeded() async {
    final generation = ++_resolveGeneration;
    if (widget.previewSourcePath != null &&
        widget.previewSourcePath!.trim().isNotEmpty) {
      return;
    }

    final ref = widget.managedImageRef;
    final store = widget.imageStore;
    if (ref == null || ref.trim().isEmpty || store == null) {
      if (_resolvedManagedFile != null && mounted) {
        setState(() => _resolvedManagedFile = null);
      }
      return;
    }

    final file = await store.resolveReadableFile(ref);
    if (!mounted || generation != _resolveGeneration) {
      return;
    }
    if (_resolvedManagedFile?.path != file?.path) {
      setState(() => _resolvedManagedFile = file);
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.all(Radius.circular(widget.borderRadius));
    final duration = NexusMotion.resolve(
      context,
      const Duration(milliseconds: 220),
    );

    final Widget content;
    final String stateKey;

    final previewPath = widget.previewSourcePath?.trim();
    if (previewPath != null && previewPath.isNotEmpty) {
      stateKey = 'preview:$previewPath';
      content = _buildFileImage(File(previewPath));
    } else if (_resolvedManagedFile != null) {
      stateKey = 'managed:${_resolvedManagedFile!.path}';
      content = _buildFileImage(_resolvedManagedFile!);
    } else if (widget.useDemoPixelArtwork) {
      stateKey = 'demo:pixel';
      content = PixelProductArtwork(width: widget.width, height: widget.height);
    } else {
      stateKey = 'default:prism';
      content = _buildDefaultIllustration(context);
    }

    if (widget.useDemoPixelArtwork && stateKey == 'demo:pixel') {
      return content;
    }

    return Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(
        color: context.nexusColors.elevatedSurface,
        borderRadius: radius,
        border: Border.all(color: context.nexusColors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: NexusMotion.curve,
        switchOutCurve: NexusMotion.curve,
        child: KeyedSubtree(
          key: ValueKey<String>(stateKey),
          child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _buildFileImage(File file) {
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: buildPlatformFileImage(
        file.path,
        fallbackBuilder: _buildDefaultIllustration,
        displaySize: Size(widget.width, widget.height),
      ),
    );
  }

  Widget _buildDefaultIllustration(BuildContext context) {
    return CustomPaint(
      size: Size(widget.width, widget.height),
      painter: _DefaultGoalArtworkPainter(context.nexusColors),
    );
  }
}

class _DefaultGoalArtworkPainter extends CustomPainter {
  const _DefaultGoalArtworkPainter(this.colors);

  final NexusColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // Matte titanium surface gradient.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[colors.surfaceHighlight, colors.surface],
        ).createShader(rect),
    );

    final cx = size.width / 2;
    final cy = size.height / 2;
    final unit = (size.width < size.height ? size.width : size.height) * 0.28;

    // Subtle geometric vault octagon / diamond frame.
    final framePath = Path()
      ..moveTo(cx, cy - unit * 1.15)
      ..lineTo(cx + unit * 0.95, cy - unit * 0.45)
      ..lineTo(cx + unit * 0.95, cy + unit * 0.45)
      ..lineTo(cx, cy + unit * 1.15)
      ..lineTo(cx - unit * 0.95, cy + unit * 0.45)
      ..lineTo(cx - unit * 0.95, cy - unit * 0.45)
      ..close();

    canvas.drawPath(
      framePath,
      Paint()..color = colors.navSurface.withValues(alpha: 0.72),
    );
    canvas.drawPath(
      framePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = Colors.white.withValues(alpha: 0.16),
    );

    // Subtle geometric N-monogram prism inside the vault.
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = Colors.white.withValues(alpha: 0.55);

    final nPath = Path()
      ..moveTo(cx - unit * 0.42, cy + unit * 0.42)
      ..lineTo(cx - unit * 0.42, cy - unit * 0.42)
      ..lineTo(cx + unit * 0.42, cy + unit * 0.42)
      ..lineTo(cx + unit * 0.42, cy - unit * 0.42);
    canvas.drawPath(nPath, stroke);

    // Controlled emerald indicator point.
    canvas.drawCircle(
      Offset(cx + unit * 0.42, cy - unit * 0.42),
      2.2,
      Paint()..color = colors.primary,
    );
  }

  @override
  bool shouldRepaint(covariant _DefaultGoalArtworkPainter oldDelegate) =>
      oldDelegate.colors != colors;
}
