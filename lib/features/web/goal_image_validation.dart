import 'dart:typed_data';

/// Container formats recognised by magic bytes for Web goal images.
enum GoalImageFormat { jpeg, png, webp, gif, heic, avif, unsupported }

/// Pixel dimensions parsed from an image header or a decoded bitmap.
class GoalImageDimensions {
  const GoalImageDimensions(this.width, this.height);

  final int width;
  final int height;

  int get pixels => width * height;

  @override
  String toString() => '${width}x$height';
}

/// A processed, re-encoded goal image ready to be persisted in IndexedDB.
class ProcessedGoalImage {
  const ProcessedGoalImage({
    required this.bytes,
    required this.mimeType,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final String mimeType;
  final int width;
  final int height;

  /// File extension used for the managed reference (`<id>.<ext>`).
  String get extension => switch (mimeType) {
    'image/png' => 'png',
    'image/webp' => 'webp',
    _ => 'jpg',
  };
}

/// A goal image record as stored in the IndexedDB `goal_images` object store.
class StoredGoalImage {
  const StoredGoalImage({
    required this.id,
    required this.bytes,
    required this.mimeType,
    required this.width,
    required this.height,
    required this.createdAtMs,
  });

  final String id;
  final Uint8List bytes;
  final String mimeType;
  final int width;
  final int height;
  final int createdAtMs;
}

/// Thrown when the browser storage quota is exhausted during an image write.
class WebStorageQuotaExceededException implements Exception {
  const WebStorageQuotaExceededException();

  @override
  String toString() => 'WebStorageQuotaExceededException';
}

/// Limits and user-facing Russian messages for Web goal image import.
abstract final class GoalImageLimits {
  /// Largest source file accepted from the picker (40 MB).
  static const int maxSourceBytes = 40 * 1024 * 1024;

  /// Largest source bitmap accepted for decoding (64 MP covers 48 MP iPhone
  /// photos while keeping Safari decode memory bounded).
  static const int maxSourcePixels = 64 * 1000 * 1000;

  /// Longest side of the stored, re-encoded image.
  static const int maxOutputSide = 1280;

  /// Re-encoded PNGs above this size are re-encoded as JPEG instead.
  static const int maxPngOutputBytes = 1536 * 1024;

  /// JPEG encoder quality for stored images.
  static const double jpegQuality = 0.85;

  /// Number of header bytes inspected for format and dimension sniffing.
  static const int headerProbeBytes = 512 * 1024;

  static const String emptyFile = 'Файл изображения пустой или повреждён.';
  static const String tooLargeFile =
      'Файл слишком большой. Максимальный размер — 40 МБ.';
  static const String tooManyPixels =
      'Разрешение фото слишком большое (больше 64 Мп). '
      'Выберите фото меньшего размера.';
  static const String unsupportedFormat =
      'Неподдерживаемый формат. Выберите фото JPEG, PNG, WebP или HEIC.';
  static const String corruptImage =
      'Не удалось прочитать изображение — файл повреждён.';
  static const String heicNotDecodable =
      'Этот браузер не умеет открывать HEIC. Выберите фото через «Медиатеку» '
      '(iPhone сам преобразует его в JPEG) или сохраните его как JPEG.';
  static const String encodeFailed =
      'Не удалось обработать фото. Попробуйте другое изображение.';
  static const String quotaExceeded =
      'Недостаточно места в хранилище браузера для фото. '
      'Освободите место на устройстве или выберите фото меньшего размера.';
  static const String writeFailed =
      'Не удалось сохранить фото в хранилище браузера. Попробуйте ещё раз.';
  static const String stagedMissing =
      'Выбранное фото больше недоступно. Выберите его снова.';
}

/// Detects the container format of an image from its leading bytes.
GoalImageFormat sniffGoalImageFormat(Uint8List h) {
  if (h.length >= 3 && h[0] == 0xFF && h[1] == 0xD8 && h[2] == 0xFF) {
    return GoalImageFormat.jpeg;
  }
  if (h.length >= 8 &&
      h[0] == 0x89 &&
      h[1] == 0x50 &&
      h[2] == 0x4E &&
      h[3] == 0x47 &&
      h[4] == 0x0D &&
      h[5] == 0x0A &&
      h[6] == 0x1A &&
      h[7] == 0x0A) {
    return GoalImageFormat.png;
  }
  if (h.length >= 12 &&
      _ascii(h, 0, 4) == 'RIFF' &&
      _ascii(h, 8, 4) == 'WEBP') {
    return GoalImageFormat.webp;
  }
  if (h.length >= 6 &&
      (_ascii(h, 0, 6) == 'GIF87a' || _ascii(h, 0, 6) == 'GIF89a')) {
    return GoalImageFormat.gif;
  }
  if (h.length >= 12 && _ascii(h, 4, 4) == 'ftyp') {
    final brand = _ascii(h, 8, 4);
    if (brand == 'avif' || brand == 'avis') {
      return GoalImageFormat.avif;
    }
    const heifBrands = <String>{
      'heic',
      'heix',
      'hevc',
      'hevx',
      'heim',
      'heis',
      'mif1',
      'msf1',
    };
    if (heifBrands.contains(brand)) {
      return GoalImageFormat.heic;
    }
  }
  return GoalImageFormat.unsupported;
}

/// Parses pixel dimensions from an image header without decoding it.
///
/// Returns `null` when the header is truncated or the format does not expose
/// dimensions in its leading bytes (HEIC/AVIF are left to the browser).
GoalImageDimensions? parseGoalImageDimensions(
  Uint8List h,
  GoalImageFormat format,
) {
  try {
    switch (format) {
      case GoalImageFormat.png:
        if (h.length < 24 || _ascii(h, 12, 4) != 'IHDR') return null;
        return _positive(_u32be(h, 16), _u32be(h, 20));
      case GoalImageFormat.gif:
        if (h.length < 10) return null;
        return _positive(h[6] | (h[7] << 8), h[8] | (h[9] << 8));
      case GoalImageFormat.webp:
        return _parseWebp(h);
      case GoalImageFormat.jpeg:
        return _parseJpeg(h);
      case GoalImageFormat.heic:
      case GoalImageFormat.avif:
      case GoalImageFormat.unsupported:
        return null;
    }
  } on RangeError {
    return null;
  }
}

/// Scales ([width], [height]) to fit within [maxSide], never upscaling.
GoalImageDimensions fitGoalImageWithin(int width, int height, int maxSide) {
  final longest = width > height ? width : height;
  if (longest <= maxSide) return GoalImageDimensions(width, height);
  final scale = maxSide / longest;
  int scaled(int v) {
    final r = (v * scale).round();
    return r < 1 ? 1 : r;
  }

  return GoalImageDimensions(scaled(width), scaled(height));
}

/// Whether [format] may carry transparency and should first try PNG output.
bool goalImageFormatMayHaveAlpha(GoalImageFormat format) =>
    format == GoalImageFormat.png ||
    format == GoalImageFormat.webp ||
    format == GoalImageFormat.gif;

GoalImageDimensions? _parseWebp(Uint8List h) {
  if (h.length < 30) return null;
  final chunk = _ascii(h, 12, 4);
  switch (chunk) {
    case 'VP8 ':
      if (h[23] != 0x9D || h[24] != 0x01 || h[25] != 0x2A) return null;
      return _positive(
        (h[26] | (h[27] << 8)) & 0x3FFF,
        (h[28] | (h[29] << 8)) & 0x3FFF,
      );
    case 'VP8L':
      if (h[20] != 0x2F) return null;
      final b1 = h[21], b2 = h[22], b3 = h[23], b4 = h[24];
      final w = 1 + (((b2 & 0x3F) << 8) | b1);
      final ht = 1 + (((b4 & 0x0F) << 10) | (b3 << 2) | ((b2 & 0xC0) >> 6));
      return _positive(w, ht);
    case 'VP8X':
      final w = 1 + (h[24] | (h[25] << 8) | (h[26] << 16));
      final ht = 1 + (h[27] | (h[28] << 8) | (h[29] << 16));
      return _positive(w, ht);
  }
  return null;
}

GoalImageDimensions? _parseJpeg(Uint8List h) {
  var i = 2;
  while (i + 9 < h.length) {
    if (h[i] != 0xFF) {
      i++;
      continue;
    }
    final marker = h[i + 1];
    if (marker == 0xFF) {
      i++;
      continue;
    }
    if (marker == 0xD8 ||
        marker == 0x01 ||
        (marker >= 0xD0 && marker <= 0xD7)) {
      i += 2;
      continue;
    }
    final isSof =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isSof) {
      final height = (h[i + 5] << 8) | h[i + 6];
      final width = (h[i + 7] << 8) | h[i + 8];
      return _positive(width, height);
    }
    if (marker == 0xD9 || marker == 0xDA) return null;
    final length = (h[i + 2] << 8) | h[i + 3];
    if (length < 2) return null;
    i += 2 + length;
  }
  return null;
}

GoalImageDimensions? _positive(int w, int h) =>
    w > 0 && h > 0 ? GoalImageDimensions(w, h) : null;

int _u32be(Uint8List h, int o) =>
    (h[o] << 24) | (h[o + 1] << 16) | (h[o + 2] << 8) | h[o + 3];

String _ascii(Uint8List h, int offset, int length) =>
    String.fromCharCodes(h.sublist(offset, offset + length));
