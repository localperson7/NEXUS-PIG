import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Interface preferences that widgets read while building.
///
/// Reduced motion is applied separately through [MediaQueryData] so system
/// accessibility settings and the in-app override behave the same way.
class AppPreferences extends InheritedWidget {
  const AppPreferences({
    super.key,
    required this.decorativeAnimations,
    required this.haptics,
    required this.systemReduceMotion,
    this.visibleCurrencies = CurrencyDto.values,
    required super.child,
  });

  /// Fill sweeps, entrances and number tweens that only decorate.
  final bool decorativeAnimations;

  /// Haptic feedback on devices that support it.
  final bool haptics;

  final bool systemReduceMotion;
  final List<CurrencyDto> visibleCurrencies;

  static const AppPreferences _defaults = AppPreferences(
    decorativeAnimations: true,
    haptics: true,
    systemReduceMotion: false,
    child: SizedBox.shrink(),
  );

  static AppPreferences of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppPreferences>() ?? _defaults;

  @override
  bool updateShouldNotify(AppPreferences oldWidget) =>
      decorativeAnimations != oldWidget.decorativeAnimations ||
      haptics != oldWidget.haptics ||
      systemReduceMotion != oldWidget.systemReduceMotion ||
      !listEquals(visibleCurrencies, oldWidget.visibleCurrencies);
}

/// Haptic feedback that respects the user's setting and ignores platforms
/// without a vibration motor.
abstract final class NexusHaptics {
  static bool get isSupported =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static Future<void> light(BuildContext context) =>
      _run(context, HapticFeedback.lightImpact);

  static Future<void> medium(BuildContext context) =>
      _run(context, HapticFeedback.mediumImpact);

  static Future<void> _run(
    BuildContext context,
    Future<void> Function() feedback,
  ) async {
    if (!isSupported || !AppPreferences.of(context).haptics) return;
    try {
      await feedback();
    } catch (_) {
      // Desktop and headless platforms have no haptic engine.
    }
  }
}
