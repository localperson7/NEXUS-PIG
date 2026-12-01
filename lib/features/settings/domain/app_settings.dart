import 'package:nexus_pig/core/theme/nexus_theme_id.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// User interface preferences. They never touch goals, the ledger, exchange
/// rate snapshots or planner baselines.
class AppSettings {
  const AppSettings({
    this.colorTheme = NexusThemeId.emerald,
    this.decorativeAnimations = true,
    this.reduceMotion = false,
    this.haptics = true,
    this.displayCurrency,
  });

  final NexusThemeId colorTheme;

  /// Piggy fills, entrances and number tweens.
  final bool decorativeAnimations;

  /// Turns off motion in the app even when the system allows it.
  final bool reduceMotion;

  /// Haptic feedback on supported devices.
  final bool haptics;

  /// Preferred display currency, or null to show each goal in its own.
  final CurrencyDto? displayCurrency;

  static const String colorThemeKey = 'color_theme';
  static const String decorativeAnimationsKey = 'decorative_animations';
  static const String reduceMotionKey = 'reduce_motion';
  static const String hapticsKey = 'haptics';
  static const String displayCurrencyKey = 'display_currency';

  /// Builds settings from stored strings, ignoring unknown or damaged values.
  factory AppSettings.fromStored(Map<String, String> values) {
    bool flag(String key, bool fallback) => switch (values[key]) {
      'true' => true,
      'false' => false,
      _ => fallback,
    };
    return AppSettings(
      colorTheme: NexusThemeId.fromStorage(values[colorThemeKey]),
      decorativeAnimations: flag(decorativeAnimationsKey, true),
      reduceMotion: flag(reduceMotionKey, false),
      haptics: flag(hapticsKey, true),
      displayCurrency: switch (values[displayCurrencyKey]) {
        'UZS' => CurrencyDto.uzs,
        'USD' => CurrencyDto.usd,
        'EUR' => CurrencyDto.eur,
        _ => null,
      },
    );
  }

  /// Stored representation; `goal` means "each goal in its own currency".
  static String encodeCurrency(CurrencyDto? currency) => switch (currency) {
    CurrencyDto.uzs => 'UZS',
    CurrencyDto.usd => 'USD',
    CurrencyDto.eur => 'EUR',
    null => 'goal',
  };

  /// Portable preferences included in the export.
  Map<String, Object> toJson() => {
    colorThemeKey: colorTheme.storageId,
    decorativeAnimationsKey: decorativeAnimations,
    reduceMotionKey: reduceMotion,
    hapticsKey: haptics,
    displayCurrencyKey: encodeCurrency(displayCurrency),
  };
}

/// Key-value storage for [AppSettings].
abstract class SettingsRepository {
  Future<Map<String, String>> loadAll();
  Future<void> write(String key, String value);
}

/// Non-persistent storage for previews and tests without a database.
class InMemorySettingsRepository implements SettingsRepository {
  final Map<String, String> values = <String, String>{};

  @override
  Future<Map<String, String>> loadAll() async => Map.of(values);

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}
