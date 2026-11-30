import 'package:flutter/foundation.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Loads and persists [AppSettings]. A failed write restores the previous
/// value so the screen never shows a setting that was not saved.
class SettingsController extends ChangeNotifier {
  SettingsController({required this.repository});

  final SettingsRepository repository;

  AppSettings _settings = const AppSettings();
  bool _loaded = false;
  String? _error;

  AppSettings get settings => _settings;
  bool get isLoaded => _loaded;
  String? get error => _error;

  Future<void> load() async {
    try {
      _settings = AppSettings.fromStored(await repository.loadAll());
      _error = null;
    } catch (_) {
      _error = 'Не удалось загрузить настройки. Используются стандартные';
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> setDecorativeAnimations(bool value) => _update(
    _settings.copyWith(decorativeAnimations: value),
    AppSettings.decorativeAnimationsKey,
    '$value',
  );

  Future<void> setReduceMotion(bool value) => _update(
    _settings.copyWith(reduceMotion: value),
    AppSettings.reduceMotionKey,
    '$value',
  );

  Future<void> setHaptics(bool value) => _update(
    _settings.copyWith(haptics: value),
    AppSettings.hapticsKey,
    '$value',
  );

  Future<void> setDisplayCurrency(CurrencyDto? currency) {
    if (currency == _settings.displayCurrency) return Future<void>.value();
    return _update(
      currency == null
          ? _settings.copyWith(clearDisplayCurrency: true)
          : _settings.copyWith(displayCurrency: currency),
      AppSettings.displayCurrencyKey,
      AppSettings.encodeCurrency(currency),
    );
  }

  Future<void> _update(AppSettings next, String key, String value) async {
    final previous = _settings;
    _settings = next;
    _error = null;
    notifyListeners();
    try {
      await repository.write(key, value);
    } catch (_) {
      _settings = previous;
      _error = 'Не удалось сохранить настройку';
      notifyListeners();
    }
  }
}
