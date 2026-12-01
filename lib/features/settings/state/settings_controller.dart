import 'package:flutter/foundation.dart';
import 'package:nexus_pig/core/theme/nexus_theme_id.dart';
import 'package:nexus_pig/features/settings/domain/app_settings.dart';
import 'package:nexus_pig/src/rust/api/savings.dart' show CurrencyDto;

/// Publishes preferences after a successful write. Serializing writes prevents
/// a failed setting from rolling back a different, successfully saved choice.
class SettingsController extends ChangeNotifier {
  SettingsController({required this.repository});

  final SettingsRepository repository;

  Map<String, String> _stored = {};
  AppSettings _settings = const AppSettings();
  Future<void> _writes = Future<void>.value();
  bool _disposed = false;
  String? _error;

  final _activeTheme = ValueNotifier(NexusThemeId.emerald);
  int _themeRequest = 0;

  AppSettings get settings => _settings;
  ValueListenable<NexusThemeId> get activeTheme => _activeTheme;
  String? get error => _error;

  Future<void> load() async {
    try {
      _stored = Map.of(await repository.loadAll());
      _settings = AppSettings.fromStored(_stored);
      _error = null;
    } catch (_) {
      _error = 'Не удалось загрузить настройки';
    }
    if (!_disposed) {
      _activeTheme.value = _settings.colorTheme;
      notifyListeners();
    }
  }

  /// Applies the preview immediately while the existing write queue saves it.
  Future<void> setColorTheme(NexusThemeId theme) async {
    if (_disposed || _activeTheme.value == theme) return;
    final request = ++_themeRequest;
    _activeTheme.value = theme;
    await _save(AppSettings.colorThemeKey, theme.storageId);
    if (!_disposed && request == _themeRequest) {
      _activeTheme.value = _settings.colorTheme;
    }
  }

  Future<void> setDecorativeAnimations(bool value) =>
      _save(AppSettings.decorativeAnimationsKey, '$value');

  Future<void> setReduceMotion(bool value) =>
      _save(AppSettings.reduceMotionKey, '$value');

  Future<void> setHaptics(bool value) =>
      _save(AppSettings.hapticsKey, '$value');

  Future<void> setDisplayCurrency(CurrencyDto? currency) => _save(
    AppSettings.displayCurrencyKey,
    AppSettings.encodeCurrency(currency),
  );

  Future<void> _save(String key, String value) {
    return _writes = _writes.then((_) async {
      try {
        if (_stored[key] != value) await repository.write(key, value);
        _stored[key] = value;
        _settings = AppSettings.fromStored(_stored);
        _error = null;
      } catch (_) {
        _error = 'Не удалось сохранить настройку';
      }
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _activeTheme.dispose();
    super.dispose();
  }
}
