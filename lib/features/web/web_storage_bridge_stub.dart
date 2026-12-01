import 'dart:async';
import 'dart:convert';

/// Thrown when writing to browser persistence (IndexedDB / storage) fails.
class WebStorageWriteException implements Exception {
  const WebStorageWriteException(this.message);
  final String message;

  @override
  String toString() => 'WebStorageWriteException: $message';
}

/// Thrown when migrating `localStorage` (`nexus_pig_store_v1`) into IndexedDB fails.
class WebStorageMigrationException implements Exception {
  const WebStorageMigrationException(this.message);
  final String message;

  @override
  String toString() => 'WebStorageMigrationException: $message';
}

/// In-memory IndexedDB + `localStorage` + HTTP fetch driver for VM tests.
class PlatformWebStorage {
  PlatformWebStorage({
    this.httpGetFetcher,
  });

  final Future<String> Function(String url)? httpGetFetcher;
  final Map<String, String> _localStorage = <String, String>{};
  final Map<String, List<Map<String, Object?>>> _idbStores =
      <String, List<Map<String, Object?>>>{
        'goals': <Map<String, Object?>>[],
        'transactions': <Map<String, Object?>>[],
        'savings_plans': <Map<String, Object?>>[],
        'future_me_letters': <Map<String, Object?>>[],
        'exchange_rates': <Map<String, Object?>>[],
        'settings': <Map<String, Object?>>[],
        'meta': <Map<String, Object?>>[],
      };

  /// Test hooks for simulating IndexedDB write failure or mid-migration abort.
  bool failNextWrite = false;
  bool failBeforeMetaCommit = false;
  bool _opened = false;

  String? getItem(String key) => _localStorage[key];

  void setItem(String key, String value) {
    _localStorage[key] = value;
  }

  void removeItem(String key) {
    _localStorage.remove(key);
  }

  Future<void> open() async {
    _opened = true;
  }

  Future<Map<String, List<Map<String, Object?>>>> readAllStores() async {
    if (!_opened) await open();
    return <String, List<Map<String, Object?>>>{
      for (final entry in _idbStores.entries)
        entry.key: entry.value
            .map((row) => Map<String, Object?>.from(
                  jsonDecode(jsonEncode(row)) as Map<String, dynamic>,
                ))
            .toList(growable: false),
    };
  }

  Future<void> writeAllStores(
    Map<String, List<Map<String, Object?>>> stores, {
    bool isMigration = false,
  }) async {
    if (!_opened) await open();
    if (failNextWrite) {
      failNextWrite = false;
      throw const WebStorageWriteException('Simulated IndexedDB write failure.');
    }
    if (isMigration && failBeforeMetaCommit) {
      failBeforeMetaCommit = false;
      // Simulate atomic IDBTransaction abort before meta commit: nothing persisted.
      throw const WebStorageMigrationException(
        'Simulated migration interruption before verification commit.',
      );
    }
    for (final key in _idbStores.keys) {
      final rows = stores[key] ?? const <Map<String, Object?>>[];
      _idbStores[key] = rows
          .map((row) => Map<String, Object?>.from(
                jsonDecode(jsonEncode(row)) as Map<String, dynamic>,
              ))
          .toList(growable: false);
    }
  }

  Future<Map<String, int>> readStoreCounts() async {
    if (!_opened) await open();
    return <String, int>{
      for (final entry in _idbStores.entries) entry.key: entry.value.length,
    };
  }

  Future<String> fetchGetText(
    String url, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final fetcher = httpGetFetcher;
    if (fetcher == null) {
      throw const WebStorageWriteException(
        'HTTP fetch is not configured in headless VM tests.',
      );
    }
    return fetcher(url).timeout(timeout);
  }

  void downloadJson(String fileName, String jsonContent) {
    // No-op in headless VM tests; verified via DataExportPort tests.
  }
}
