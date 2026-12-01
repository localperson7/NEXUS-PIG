import 'dart:js_interop';

@JS('window.localStorage.getItem')
external JSString? _lsGetItem(JSString key);

@JS('window.localStorage.setItem')
external void _lsSetItem(JSString key, JSString value);

@JS('document.createElement')
external _JsElement _createElement(JSString tag);

@JS('URL.createObjectURL')
external JSString _createObjectUrl(_JsBlob blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectUrl(JSString url);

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

/// Browser `localStorage` + Blob download bridge for the iPhone / Web PWA.
class PlatformWebStorage {
  String? getItem(String key) => _lsGetItem(key.toJS)?.toDart;

  void setItem(String key, String value) => _lsSetItem(key.toJS, value.toJS);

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
