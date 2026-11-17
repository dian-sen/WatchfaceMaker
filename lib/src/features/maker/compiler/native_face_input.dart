// Band 10 reference format adaptation; see LICENSE and NOTICE in this directory.
import 'dart:convert';
import 'dart:typed_data';

/// Resource limits for this experimental subset, not device capabilities.
abstract final class NativeFaceLimits {
  static const maxDimension = 1024;
  static const maxPixels = 1024 * 1024;
  static const maxPackageBytes = 8 * 1024 * 1024;

  static void checkDimensions(int width, int height) {
    if (width < 1 ||
        height < 1 ||
        width > maxDimension ||
        height > maxDimension ||
        width * height > maxPixels) {
      throw const FormatException(
        'Native image/canvas dimensions exceed limits',
      );
    }
  }
}

/// Owned, immutable straight RGBA bytes; no image decoding or rasterization.
final class NativeRgbaImage {
  NativeRgbaImage({
    required this.width,
    required this.height,
    required List<int> rgba,
  }) : rgba = _pixels(width, height, rgba);

  factory NativeRgbaImage.fromMap(Map<String, Object?> value) {
    _keys(value, const {'width', 'height', 'rgba'});
    final bytes = value['rgba'];
    if (bytes is! List<int>) {
      throw const FormatException('rgba must be a byte list');
    }
    return NativeRgbaImage(
      width: _integer(value, 'width'),
      height: _integer(value, 'height'),
      rgba: bytes,
    );
  }

  final int width;
  final int height;
  final Uint8List rgba;

  static Uint8List _pixels(int width, int height, List<int> bytes) {
    NativeFaceLimits.checkDimensions(width, height);
    if (bytes.length != width * height * 4) {
      throw const FormatException('RGBA length must equal width * height * 4');
    }
    if (bytes.any((value) => value < 0 || value > 255)) {
      throw const FormatException('RGBA bytes must be in 0..255');
    }
    return Uint8List.fromList(bytes).asUnmodifiableView();
  }
}

/// Independent of project IR and device profiles. The caller composites the
/// static colon into [background]; only hour/minute remain dynamic. Preview is
/// supplied independently and may have different dimensions from the canvas.
final class NativeFaceInput {
  NativeFaceInput({
    required this.nativeWidth,
    required this.nativeHeight,
    required this.id,
    required this.name,
    required this.background,
    required this.preview,
    required List<NativeRgbaImage> digits,
    required this.hourX,
    required this.hourY,
    required this.minuteX,
    required this.minuteY,
  }) : digits = List.unmodifiable(digits) {
    NativeFaceLimits.checkDimensions(nativeWidth, nativeHeight);
    if (id.length != 9 || !RegExp(r'^[0-9]{9}$').hasMatch(id)) {
      throw const FormatException(
        'Native ID must contain exactly 9 ASCII digits',
      );
    }
    final encodedName = utf8.encode(name);
    if (name.trim().isEmpty ||
        encodedName.length > 60 ||
        utf8.decode(encodedName) != name ||
        name.runes.any((c) => c < 32 || c == 127)) {
      throw const FormatException(
        'Name must be 1..60 UTF-8 bytes without controls',
      );
    }
    if (background.width != nativeWidth || background.height != nativeHeight) {
      throw const FormatException('Background must cover the native canvas');
    }
    if (digits.length != 10) {
      throw const FormatException(
        'Exactly ten digit images (0..9) are required',
      );
    }
    final first = digits.first;
    if (digits.any(
      (image) => image.width != first.width || image.height != first.height,
    )) {
      throw const FormatException('All ten digits must have equal dimensions');
    }
    for (final position in [(hourX, hourY), (minuteX, minuteY)]) {
      if (position.$1 < 0 ||
          position.$2 < 0 ||
          position.$1 + first.width * 2 > nativeWidth ||
          position.$2 + first.height > nativeHeight) {
        throw const FormatException(
          'Two-digit widget is outside the native canvas',
        );
      }
    }
    // 456 bytes of headers/definitions/properties + three image headers.
    if (encodedLength > NativeFaceLimits.maxPackageBytes) {
      throw const FormatException('Native package exceeds resource limit');
    }
  }

  /// Strict external boundary: rejects unknown/missing keys and coerces nothing.
  factory NativeFaceInput.fromMap(Map<String, Object?> value) {
    _keys(value, const {
      'nativeWidth',
      'nativeHeight',
      'id',
      'name',
      'background',
      'preview',
      'digits',
      'hourX',
      'hourY',
      'minuteX',
      'minuteY',
    });
    final digits = value['digits'];
    if (digits is! List || digits.length != 10) {
      throw const FormatException('digits must contain exactly ten image maps');
    }
    return NativeFaceInput(
      nativeWidth: _integer(value, 'nativeWidth'),
      nativeHeight: _integer(value, 'nativeHeight'),
      id: _string(value, 'id'),
      name: _string(value, 'name'),
      background: NativeRgbaImage.fromMap(_map(value['background'])),
      preview: NativeRgbaImage.fromMap(_map(value['preview'])),
      digits: digits.map((v) => NativeRgbaImage.fromMap(_map(v))).toList(),
      hourX: _integer(value, 'hourX'),
      hourY: _integer(value, 'hourY'),
      minuteX: _integer(value, 'minuteX'),
      minuteY: _integer(value, 'minuteY'),
    );
  }

  final int nativeWidth;
  final int nativeHeight;
  final String id;
  final String name;
  final NativeRgbaImage background;
  final NativeRgbaImage preview;
  final List<NativeRgbaImage> digits;
  final int hourX;
  final int hourY;
  final int minuteX;
  final int minuteY;

  int get encodedLength =>
      492 +
      background.rgba.length +
      preview.rgba.length +
      digits.fold<int>(0, (sum, image) => sum + image.rgba.length);
}

void _keys(Map<String, Object?> value, Set<String> expected) {
  if (value.length != expected.length ||
      value.keys.any((key) => !expected.contains(key))) {
    throw const FormatException('Unknown or missing native compiler parameter');
  }
}

int _integer(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result is! int) throw FormatException('$key must be an integer');
  return result;
}

String _string(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result is! String) throw FormatException('$key must be a string');
  return result;
}

Map<String, Object?> _map(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Image must be a string-keyed map');
  }
  return value;
}
