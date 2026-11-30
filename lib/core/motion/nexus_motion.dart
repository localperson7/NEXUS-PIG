import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/core/preferences/app_preferences.dart';

/// Motion tokens and accessible animation primitives for NEXUS PIG.
abstract final class NexusMotion {
  static const Duration press = Duration(milliseconds: 120);
  static const Duration pageEntrance = Duration(milliseconds: 260);
  static const Duration cardEntrance = Duration(milliseconds: 320);
  static const Duration staggerStep = Duration(milliseconds: 60);
  static const Duration piggyFill = Duration(milliseconds: 950);
  static const Duration sheetOpen = Duration(milliseconds: 280);

  /// Single unified easing curve across all entrances, fills, and presses.
  static const Curve curve = Cubic(0.22, 1.0, 0.36, 1.0);

  /// Returns [Duration.zero] when the platform requests reduced motion.
  static Duration resolve(BuildContext context, Duration duration) {
    return MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
  }

  /// True when decorative motion should not play: reduced motion from the
  /// system or the app, or decorative animations switched off in Settings.
  static bool decorativeDisabled(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ||
      !AppPreferences.of(context).decorativeAnimations;

  /// Like [resolve], also honouring the decorative animations setting.
  static Duration resolveDecorative(BuildContext context, Duration duration) =>
      decorativeDisabled(context) ? Duration.zero : duration;

  /// Subtle slide-up + fade route transition that becomes instant when reduced
  /// motion is enabled.
  static Route<T> slideUpRoute<T>(WidgetBuilder builder) {
    return PageRouteBuilder<T>(
      transitionDuration: sheetOpen,
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, animation, secondaryAnimation) => builder(context),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (MediaQuery.disableAnimationsOf(context)) {
          return child;
        }
        final curved = CurvedAnimation(
          parent: animation,
          curve: curve,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.06),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}

/// Smooth staggered fade + 12px upward slide entrance that respects reduced motion.
class StaggeredEntrance extends StatefulWidget {
  const StaggeredEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.duration = NexusMotion.cardEntrance,
    this.offsetY = 12,
  });

  final Widget child;
  final int index;
  final Duration duration;
  final double offsetY;

  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<double> _translateY;
  Timer? _delayTimer;
  bool _hasStarted = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    final curved = CurvedAnimation(
      parent: _controller,
      curve: NexusMotion.curve,
    );
    _opacity = curved;
    _translateY = Tween<double>(begin: widget.offsetY, end: 0).animate(curved);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hasStarted) return;
    _hasStarted = true;

    final resolvedDuration = NexusMotion.resolveDecorative(
      context,
      widget.duration,
    );
    if (resolvedDuration == Duration.zero) {
      _controller.value = 1;
      return;
    }

    _controller.duration = resolvedDuration;
    final delay = NexusMotion.staggerStep * widget.index;
    if (delay == Duration.zero) {
      _controller.forward();
    } else {
      _delayTimer = Timer(delay, () {
        if (mounted) {
          _controller.forward();
        }
      });
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        return Opacity(
          opacity: _opacity.value,
          child: Transform.translate(
            offset: Offset(0, _translateY.value),
            child: child,
          ),
        );
      },
    );
  }
}

/// Tactile press scale response (120ms, scale 0.975) respecting reduced motion.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.enabled = true,
    this.pressedScale = 0.975,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool enabled;
  final double pressedScale;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _isPressed = false;

  void _setPressed(bool value) {
    if (!widget.enabled || _isPressed == value) return;
    setState(() => _isPressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final duration = NexusMotion.resolve(context, NexusMotion.press);
    final scale = _isPressed && duration != Duration.zero
        ? widget.pressedScale
        : 1.0;

    Widget scaled = AnimatedScale(
      scale: scale,
      duration: duration,
      curve: NexusMotion.curve,
      child: widget.child,
    );

    if (widget.onTap != null && widget.enabled) {
      scaled = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: scaled,
      );
    }

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: widget.enabled ? (_) => _setPressed(true) : null,
      onPointerUp: widget.enabled ? (_) => _setPressed(false) : null,
      onPointerCancel: widget.enabled ? (_) => _setPressed(false) : null,
      child: scaled,
    );
  }
}
