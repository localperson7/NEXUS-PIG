import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:nexus_pig/features/goals/domain/goal_image_store.dart';

import 'goal_image_validation.dart';

@JS('document.createElement')
external _Element _createElement(JSString tag);

@JS('document.body')
external _Element? get _body;

@JS('URL.createObjectURL')
external JSString _createObjectUrl(_Blob blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectUrl(JSString url);

extension type _Element(JSObject _) implements JSObject {
  external void appendChild(_Element child);
  external void remove();
  external void click();
  external void addEventListener(JSString type, JSFunction listener);
  external void setAttribute(JSString name, JSString value);
}

extension type _FileInput(JSObject _) implements _Element {
  external set type(JSString value);
  external set accept(JSString value);
  external JSObject? get files;
}

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts, _BlobOptions options);
  external int get size;
  external String get type;
  external _Blob slice(int start, int end);
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

extension type _BlobOptions._(JSObject _) implements JSObject {
  external factory _BlobOptions({JSString type});
}

extension type _Image(JSObject _) implements _Element {
  external set src(JSString value);
  external int get naturalWidth;
  external int get naturalHeight;
  external JSPromise<JSAny?> decode();
}

extension type _Canvas(JSObject _) implements _Element {
  external set width(int value);
  external set height(int value);
  external _Context2D? getContext(JSString kind);
  external void toBlob(JSFunction callback, JSString type, JSNumber quality);
}

extension type _Context2D(JSObject _) implements JSObject {
  external set fillStyle(JSString value);
  external set imageSmoothingEnabled(bool value);
  external set imageSmoothingQuality(JSString value);
  external void fillRect(num x, num y, num w, num h);
  external void clearRect(num x, num y, num w, num h);
  external void drawImage(_Image image, num dx, num dy, num dw, num dh);
}

/// A user-selected image file (a browser `File`/`Blob`) awaiting processing.
class WebPickedFile {
  WebPickedFile._(this._blob);

  /// Wraps raw [bytes] as a browser `Blob` (used by in-browser tests).
  factory WebPickedFile.fromBytes(Uint8List bytes, {String type = ''}) {
    return WebPickedFile._(
      _Blob(<JSAny>[bytes.toJS].toJS, _BlobOptions(type: type.toJS)),
    );
  }

  final _Blob _blob;

  int get size => _blob.size;
}

/// Browser image picker and processing pipeline for goal images.
///
/// Opens the native chooser (`<input type=file accept=image/*>`; on iOS this
/// offers Photo Library, Take Photo and Files), validates magic bytes and
/// dimensions, decodes with the browser (which applies EXIF orientation and,
/// on Safari, decodes HEIC), downsizes to [GoalImageLimits.maxOutputSide] and
/// re-encodes to JPEG/PNG before anything is persisted.
class WebImageBridge {
  const WebImageBridge();

  /// Opens the native picker. Must be called synchronously from a user
  /// gesture (iOS Safari requirement). Resolves to `null` on cancel.
  Future<WebPickedFile?> pickFile() {
    final completer = Completer<WebPickedFile?>();
    final input = _FileInput(_createElement('input'.toJS))
      ..type = 'file'.toJS
      ..accept = 'image/*,.heic,.heif'.toJS;
    input.setAttribute(
      'style'.toJS,
      'position:fixed;top:0;left:-9999px;width:1px;height:1px;opacity:0;'.toJS,
    );
    input.setAttribute('aria-hidden'.toJS, 'true'.toJS);

    void finish(WebPickedFile? file) {
      if (completer.isCompleted) return;
      completer.complete(file);
      input.remove();
    }

    input.addEventListener(
      'change'.toJS,
      ((JSObject _) {
        final files = input.files;
        final length = files?.getProperty<JSNumber>('length'.toJS).toDartInt;
        if (files == null || length == null || length == 0) {
          finish(null);
          return;
        }
        final file = files.callMethod<JSObject>('item'.toJS, 0.toJS);
        finish(WebPickedFile._(_Blob._(file)));
      }).toJS,
    );
    input.addEventListener('cancel'.toJS, ((JSObject _) => finish(null)).toJS);

    _body?.appendChild(input);
    input.click();
    return completer.future;
  }

  /// Validates, decodes, downsizes and re-encodes [file].
  ///
  /// Throws [GoalImageImportException] with a Russian message on failure.
  Future<ProcessedGoalImage> process(WebPickedFile file) async {
    final blob = file._blob;
    final size = blob.size;
    if (size <= 0) {
      throw const GoalImageImportException(GoalImageLimits.emptyFile);
    }
    if (size > GoalImageLimits.maxSourceBytes) {
      throw const GoalImageImportException(GoalImageLimits.tooLargeFile);
    }

    final Uint8List head;
    try {
      head = await _readBytes(
        blob.slice(0, math.min(size, GoalImageLimits.headerProbeBytes)),
      );
    } catch (_) {
      throw const GoalImageImportException(GoalImageLimits.corruptImage);
    }

    final format = sniffGoalImageFormat(head);
    if (format == GoalImageFormat.unsupported) {
      throw const GoalImageImportException(GoalImageLimits.unsupportedFormat);
    }
    final declared = parseGoalImageDimensions(head, format);
    if (declared != null && declared.pixels > GoalImageLimits.maxSourcePixels) {
      throw const GoalImageImportException(GoalImageLimits.tooManyPixels);
    }

    final url = _createObjectUrl(blob);
    final image = _Image(_createElement('img'.toJS));
    try {
      image.src = url;
      try {
        await image.decode().toDart;
      } catch (_) {
        throw GoalImageImportException(
          format == GoalImageFormat.heic
              ? GoalImageLimits.heicNotDecodable
              : GoalImageLimits.corruptImage,
        );
      }

      // naturalWidth/Height already reflect EXIF orientation in modern
      // browsers (image-orientation: from-image), as does drawImage below.
      final w = image.naturalWidth;
      final h = image.naturalHeight;
      if (w <= 0 || h <= 0) {
        throw const GoalImageImportException(GoalImageLimits.corruptImage);
      }
      if (w * h > GoalImageLimits.maxSourcePixels) {
        throw const GoalImageImportException(GoalImageLimits.tooManyPixels);
      }

      final target = fitGoalImageWithin(w, h, GoalImageLimits.maxOutputSide);
      final canvas = _Canvas(_createElement('canvas'.toJS))
        ..width = target.width
        ..height = target.height;
      try {
        final ctx = canvas.getContext('2d'.toJS);
        if (ctx == null) {
          throw const GoalImageImportException(GoalImageLimits.encodeFailed);
        }
        ctx
          ..imageSmoothingEnabled = true
          ..imageSmoothingQuality = 'high'.toJS;

        Uint8List? bytes;
        var mime = 'image/jpeg';
        if (goalImageFormatMayHaveAlpha(format)) {
          ctx.clearRect(0, 0, target.width, target.height);
          ctx.drawImage(image, 0, 0, target.width, target.height);
          final png = await _encode(canvas, 'image/png', 1);
          if (png != null && png.length <= GoalImageLimits.maxPngOutputBytes) {
            bytes = png;
            mime = 'image/png';
          }
        }
        if (bytes == null) {
          // JPEG has no alpha: flatten transparent areas onto white.
          ctx
            ..fillStyle = '#FFFFFF'.toJS
            ..fillRect(0, 0, target.width, target.height)
            ..drawImage(image, 0, 0, target.width, target.height);
          bytes = await _encode(
            canvas,
            'image/jpeg',
            GoalImageLimits.jpegQuality,
          );
          mime = 'image/jpeg';
        }
        if (bytes == null || bytes.isEmpty) {
          throw const GoalImageImportException(GoalImageLimits.encodeFailed);
        }
        return ProcessedGoalImage(
          bytes: bytes,
          mimeType: mime,
          width: target.width,
          height: target.height,
        );
      } finally {
        // Release the backing store promptly (important on iOS Safari).
        canvas
          ..width = 0
          ..height = 0;
      }
    } finally {
      image.src = ''.toJS;
      _revokeObjectUrl(url);
    }
  }

  /// Creates a `blob:` URL for displaying [bytes] with `Image.network`.
  String createObjectUrl(Uint8List bytes, String mimeType) {
    final blob = _Blob(
      <JSAny>[bytes.toJS].toJS,
      _BlobOptions(type: mimeType.toJS),
    );
    return _createObjectUrl(blob).toDart;
  }

  void revokeObjectUrl(String url) => _revokeObjectUrl(url.toJS);

  static Future<Uint8List> _readBytes(_Blob blob) async {
    final buffer = await blob.arrayBuffer().toDart;
    return buffer.toDart.asUint8List();
  }

  static Future<Uint8List?> _encode(
    _Canvas canvas,
    String type,
    double quality,
  ) {
    final completer = Completer<_Blob?>();
    canvas.toBlob(
      ((JSObject? blob) {
        completer.complete(blob == null ? null : _Blob._(blob));
      }).toJS,
      type.toJS,
      quality.toJS,
    );
    return completer.future.then((blob) async {
      if (blob == null || blob.size <= 0) return null;
      // Some browsers silently fall back to PNG for unsupported types.
      if (blob.type.isNotEmpty && blob.type != type) return null;
      return _readBytes(blob);
    });
  }
}
