import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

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

@JS('window.localStorage.getItem')
external JSString? _lsGetItem(JSString key);

@JS('window.localStorage.setItem')
external void _lsSetItem(JSString key, JSString value);

@JS('window.localStorage.removeItem')
external void _lsRemoveItem(JSString key);

@JS('document.createElement')
external _JsElement _createElement(JSString tag);

@JS('URL.createObjectURL')
external JSString _createObjectUrl(_JsBlob blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectUrl(JSString url);

@JS('window.indexedDB')
external _JsIdbFactory? get _indexedDb;

@JS('window.fetch')
external JSPromise<_JsResponse> _windowFetch(JSString url, _JsFetchOptions opts);

@JS('AbortController')
extension type _JsAbortController._(JSObject _) implements JSObject {
  external factory _JsAbortController();
  external JSObject get signal;
  external void abort();
}

extension type _JsFetchOptions._(JSObject _) implements JSObject {
  external factory _JsFetchOptions({
    JSString method,
    JSObject headers,
    JSObject signal,
  });
}

extension type _JsResponse(JSObject _) implements JSObject {
  external bool get ok;
  external int get status;
  external JSPromise<JSString> text();
}

extension type _JsElement(JSObject _) implements JSObject {
  external set href(JSString value);
  external set download(JSString value);
  external void click();
}

@JS('Blob')
extension type _JsBlob._(JSObject _) implements JSObject {
  external factory _JsBlob(JSArray<JSAny> parts, _JsBlobOptions options);
}

extension type _JsBlobOptions._(JSObject _) implements JSObject {
  external factory _JsBlobOptions({JSString type});
}

extension type _JsIdbFactory(JSObject _) implements JSObject {
  external _JsIdbOpenRequest open(JSString name, int version);
}

extension type _JsIdbOpenRequest(JSObject _) implements JSObject {
  external set onupgradeneeded(JSFunction? fn);
  external set onsuccess(JSFunction? fn);
  external set onerror(JSFunction? fn);
  external set onblocked(JSFunction? fn);
  external _JsIdbDatabase get result;
  external JSObject? get error;
}

extension type _JsIdbDatabase(JSObject _) implements JSObject {
  external JSObject get objectStoreNames;
  external _JsIdbObjectStore createObjectStore(
    JSString name,
    _JsStoreOptions options,
  );
  external _JsIdbTransaction transaction(
    JSArray<JSString> storeNames,
    JSString mode,
  );
  external void close();
}

extension type _JsStoreOptions._(JSObject _) implements JSObject {
  external factory _JsStoreOptions({JSString keyPath});
}

extension type _JsIdbTransaction(JSObject _) implements JSObject {
  external set oncomplete(JSFunction? fn);
  external set onerror(JSFunction? fn);
  external set onabort(JSFunction? fn);
  external _JsIdbObjectStore objectStore(JSString name);
  external JSObject? get error;
}

extension type _JsIdbObjectStore(JSObject _) implements JSObject {
  external _JsIdbRequest getAll();
  external _JsIdbRequest clear();
  external _JsIdbRequest put(JSAny? value);
  external _JsIdbRequest count();
}

extension type _JsIdbRequest(JSObject _) implements JSObject {
  external set onsuccess(JSFunction? fn);
  external set onerror(JSFunction? fn);
  external JSAny? get result;
  external JSObject? get error;
}

/// Real browser IndexedDB + `localStorage` + Blob download + `fetch` bridge.
class PlatformWebStorage {
  static const String dbName = 'nexus_pig_db';
  static const int dbVersion = 1;
  static const List<String> storeNames = <String>[
    'goals',
    'transactions',
    'savings_plans',
    'future_me_letters',
    'exchange_rates',
    'settings',
    'meta',
  ];

  static const Map<String, String> _keyPaths = <String, String>{
    'goals': 'id',
    'transactions': 'id',
    'savings_plans': 'id',
    'future_me_letters': 'goal_id',
    'exchange_rates': 'pair_key',
    'settings': 'key',
    'meta': 'key',
  };

  _JsIdbDatabase? _db;

  String? getItem(String key) => _lsGetItem(key.toJS)?.toDart;

  void setItem(String key, String value) => _lsSetItem(key.toJS, value.toJS);

  void removeItem(String key) => _lsRemoveItem(key.toJS);

  Future<void> open() async {
    if (_db != null) return;
    final idb = _indexedDb;
    if (idb == null) {
      throw const WebStorageWriteException(
        'IndexedDB недоступна в этом браузере.',
      );
    }

    final completer = Completer<_JsIdbDatabase>();
    final req = idb.open(dbName.toJS, dbVersion);

    req.onupgradeneeded = ((JSObject event) {
      final db = req.result;
      final existing = db.objectStoreNames;
      for (final name in storeNames) {
        final contains = existing.callMethod<JSBoolean>(
          'contains'.toJS,
          name.toJS,
        );
        if (!contains.toDart) {
          db.createObjectStore(
            name.toJS,
            _JsStoreOptions(keyPath: _keyPaths[name]!.toJS),
          );
        }
      }
    }).toJS;

    req.onsuccess = ((JSObject _) {
      if (!completer.isCompleted) {
        completer.complete(req.result);
      }
    }).toJS;

    req.onerror = ((JSObject _) {
      if (!completer.isCompleted) {
        completer.completeError(
          const WebStorageWriteException('Не удалось открыть базу IndexedDB.'),
        );
      }
    }).toJS;

    req.onblocked = ((JSObject _) {
      if (!completer.isCompleted) {
        completer.completeError(
          const WebStorageWriteException(
            'Открытие IndexedDB заблокировано другой вкладкой.',
          ),
        );
      }
    }).toJS;

    _db = await completer.future;
  }

  Future<Map<String, List<Map<String, Object?>>>> readAllStores() async {
    await open();
    final db = _db!;
    final tx = db.transaction(
      storeNames.map((s) => s.toJS).toList(growable: false).toJS,
      'readonly'.toJS,
    );

    final result = <String, List<Map<String, Object?>>>{};
    final txCompleter = Completer<void>();

    tx.oncomplete = ((JSObject _) {
      if (!txCompleter.isCompleted) txCompleter.complete();
    }).toJS;
    tx.onerror = ((JSObject _) {
      if (!txCompleter.isCompleted) {
        txCompleter.completeError(
          const WebStorageWriteException('Ошибка чтения данных из IndexedDB.'),
        );
      }
    }).toJS;
    tx.onabort = ((JSObject _) {
      if (!txCompleter.isCompleted) {
        txCompleter.completeError(
          const WebStorageWriteException('Чтение из IndexedDB прервано.'),
        );
      }
    }).toJS;

    for (final name in storeNames) {
      final store = tx.objectStore(name.toJS);
      final req = store.getAll();
      req.onsuccess = ((JSObject _) {
        final rawArray = req.result;
        final dartVal = rawArray?.dartify();
        final rows = <Map<String, Object?>>[];
        if (dartVal is List) {
          for (final item in dartVal) {
            if (item is Map) {
              rows.add(
                item.map((k, v) => MapEntry(k.toString(), v)),
              );
            }
          }
        }
        result[name] = rows;
      }).toJS;
    }

    await txCompleter.future;
    return result;
  }

  Future<void> writeAllStores(
    Map<String, List<Map<String, Object?>>> stores, {
    bool isMigration = false,
  }) async {
    await open();
    final db = _db!;
    final tx = db.transaction(
      storeNames.map((s) => s.toJS).toList(growable: false).toJS,
      'readwrite'.toJS,
    );

    final txCompleter = Completer<void>();
    tx.oncomplete = ((JSObject _) {
      if (!txCompleter.isCompleted) txCompleter.complete();
    }).toJS;
    tx.onerror = ((JSObject _) {
      if (!txCompleter.isCompleted) {
        txCompleter.completeError(
          const WebStorageWriteException(
            'Не удалось сохранить данные в IndexedDB.',
          ),
        );
      }
    }).toJS;
    tx.onabort = ((JSObject _) {
      if (!txCompleter.isCompleted) {
        txCompleter.completeError(
          const WebStorageWriteException(
            'Транзакция записи в IndexedDB была отменена.',
          ),
        );
      }
    }).toJS;

    for (final name in storeNames) {
      final store = tx.objectStore(name.toJS);
      store.clear();
      final rows = stores[name] ?? const <Map<String, Object?>>[];
      for (final row in rows) {
        final jsObj = row.jsify();
        if (jsObj != null) {
          store.put(jsObj);
        }
      }
    }

    await txCompleter.future;
  }

  Future<Map<String, int>> readStoreCounts() async {
    await open();
    final db = _db!;
    final tx = db.transaction(
      storeNames.map((s) => s.toJS).toList(growable: false).toJS,
      'readonly'.toJS,
    );

    final counts = <String, int>{};
    final txCompleter = Completer<void>();
    tx.oncomplete = ((JSObject _) {
      if (!txCompleter.isCompleted) txCompleter.complete();
    }).toJS;
    tx.onerror = ((JSObject _) {
      if (!txCompleter.isCompleted) {
        txCompleter.completeError(
          const WebStorageWriteException('Ошибка проверки записей в IndexedDB.'),
        );
      }
    }).toJS;

    for (final name in storeNames) {
      final req = tx.objectStore(name.toJS).count();
      req.onsuccess = ((JSObject _) {
        final val = req.result?.dartify();
        counts[name] = val is num ? val.toInt() : 0;
      }).toJS;
    }

    await txCompleter.future;
    return counts;
  }

  Future<String> fetchGetText(
    String url, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final controller = _JsAbortController();
    final timer = Timer(timeout, () {
      controller.abort();
    });
    try {
      final headers = <String, String>{'accept': 'application/json'}.jsify()!
          as JSObject;
      final res = await _windowFetch(
        url.toJS,
        _JsFetchOptions(
          method: 'GET'.toJS,
          headers: headers,
          signal: controller.signal,
        ),
      ).toDart;
      final body = (await res.text().toDart).toDart;
      if (!res.ok) {
        String message = 'Сервер вернул HTTP ${res.status}.';
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['error'] is String) {
            message = decoded['error'] as String;
          }
        } catch (_) {}
        throw WebStorageWriteException(message);
      }
      return body;
    } finally {
      timer.cancel();
    }
  }

  void downloadJson(String fileName, String jsonContent) {
    final blob = _JsBlob(
      <JSAny>[jsonContent.toJS].toJS,
      _JsBlobOptions(type: 'application/json;charset=utf-8'.toJS),
    );
    final url = _createObjectUrl(blob);
    try {
      final anchor = _createElement('a'.toJS)
        ..href = url
        ..download = fileName.toJS;
      anchor.click();
    } finally {
      _revokeObjectUrl(url);
    }
  }
}
