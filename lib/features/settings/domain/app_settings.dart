import 'package:nexus_pig/features/goals/domain/goal_entity.dart'
    show currencyDtoToDbCode, tryCurrencyDtoFromDbCode;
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
    this.visibleCurrencies = CurrencyDto.values,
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

  /// UI choices in stable currency order. Financial records are independent.
  final List<CurrencyDto> visibleCurrencies;

  static const String colorThemeKey = 'color_theme';
  static const String decorativeAnimationsKey = 'decorative_animations';
  static const String reduceMotionKey = 'reduce_motion';
  static const String hapticsKey = 'haptics';
  static const String displayCurrencyKey = 'display_currency';
  static const String visibleCurrenciesKey = 'visible_currencies';

  /// Builds settings from stored strings, ignoring unknown or damaged values.
  factory AppSettings.fromStored(Map<String, String> values) {
    bool flag(String key, bool fallback) => switch (values[key]) {
      'true' => true,
      'false' => false,
      _ => fallback,
    };
    final codes = values[visibleCurrenciesKey]?.split(',').toSet();
    final visible = CurrencyDto.values
        .where(
          (currency) => codes?.contains(currencyDtoToDbCode(currency)) ?? true,
        )
        .toList();
    final enabled = visible.isEmpty ? CurrencyDto.values : visible;
    final primary = tryCurrencyDtoFromDbCode(values[displayCurrencyKey] ?? '');
    return AppSettings(
      colorTheme: NexusThemeId.fromStorage(values[colorThemeKey]),
      decorativeAnimations: flag(decorativeAnimationsKey, true),
      reduceMotion: flag(reduceMotionKey, false),
      haptics: flag(hapticsKey, true),
      visibleCurrencies: List.unmodifiable(enabled),
      displayCurrency: primary != null && !enabled.contains(primary)
          ? enabled.first
          : primary,
    );
  }

  /// Stored representation; `goal` means "each goal in its own currency".
  static String encodeCurrency(CurrencyDto? currency) =>
      currency == null ? 'goal' : currencyDtoToDbCode(currency);

  static String encodeVisibleCurrencies(Iterable<CurrencyDto> currencies) =>
      currencies.map(currencyDtoToDbCode).join(',');

  /// Portable preferences included in the export.
  Map<String, Object> toJson() => {
    colorThemeKey: colorTheme.storageId,
    decorativeAnimationsKey: decorativeAnimations,
    reduceMotionKey: reduceMotion,
    hapticsKey: haptics,
    displayCurrencyKey: encodeCurrency(displayCurrency),
    visibleCurrenciesKey: visibleCurrencies.map(currencyDtoToDbCode).toList(),
  };
}

/// Key-value storage for [AppSettings].
abstract class SettingsRepository {
  Future<Map<String, String>> loadAll();
  Future<void> write(String key, String value);

  /// Stores related settings together or leaves both unchanged on failure.
  Future<void> writeAll(Map<String, String> values);
}

/// Non-persistent storage for previews and tests without a database.
class InMemorySettingsRepository implements SettingsRepository {
  final Map<String, String> values = <String, String>{};

  @override
  Future<Map<String, String>> loadAll() async => Map.of(values);

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> writeAll(Map<String, String> updates) async =>
      values.addAll(updates);
}
