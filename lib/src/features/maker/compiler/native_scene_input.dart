// MIT band10-toolkit reference format; see NOTICE. No device compatibility claim.
import 'dart:convert';

import 'native_face_input.dart';

final class NativeSourceDefinition {
  const NativeSourceDefinition(this.code, this.digits, this.maximum);
  final String code;
  final int digits;

  /// Display budget, not a verified firmware cap for steps/year.
  final int maximum;
}

abstract final class NativeSources {
  static const values = <String, NativeSourceDefinition>{
    'hour': NativeSourceDefinition('0811', 2, 23),
    'minute': NativeSourceDefinition('1011', 2, 59),
    'second': NativeSourceDefinition('1811', 2, 59),
    'year': NativeSourceDefinition('0812', 4, 9999),
    'month': NativeSourceDefinition('1012', 2, 12),
    'day': NativeSourceDefinition('1812', 2, 31),
    'battery': NativeSourceDefinition('0841', 3, 100),
    'steps': NativeSourceDefinition('0821', 6, 999999),
  };
}

sealed class NativeSceneElement {
  const NativeSceneElement(this.x, this.y);
  final int x, y;
}

final class NativeSceneImage extends NativeSceneElement {
  const NativeSceneImage({required int x, required int y, required this.image})
    : super(x, y);
  final NativeRgbaImage image;
}

final class NativeSceneNumber extends NativeSceneElement {
  NativeSceneNumber({
    required int x,
    required int y,
    required this.source,
    required List<NativeRgbaImage> digits,
    this.align = 'left',
    this.leadingZero = true,
    this.spacing = 0,
    this.unit,
  }) : digits = List.unmodifiable(digits),
       super(x, y) {
    if (!NativeSources.values.containsKey(source) ||
        !const ['left', 'center', 'right'].contains(align)) {
      throw const FormatException('Unsupported native source/alignment');
    }
    if (digits.length != 10 ||
        digits.any(
          (d) =>
              d.width != digits.first.width || d.height != digits.first.height,
        )) {
      throw const FormatException(
        'Number requires ten equally sized digit images',
      );
    }
    if (spacing < 0 || spacing > 255) {
      throw const FormatException('Spacing must be 0..255');
    }
    if (unit != null &&
        (unit!.height != height ||
            !const ['battery', 'steps'].contains(source))) {
      throw const FormatException(
        'Unit must match digits and belong to battery/steps',
      );
    }
  }
  final String source, align;
  final List<NativeRgbaImage> digits;
  final bool leadingZero;
  final int spacing;
  final NativeRgbaImage? unit;
  int get count => NativeSources.values[source]!.digits;
  int get digitWidth => digits.first.width;
  int get height => digits.first.height;
  int get maxWidth =>
      count * digitWidth + (count - 1) * spacing + (unit?.width ?? 0);
  double get left => switch (align) {
    'right' => x - maxWidth.toDouble(),
    'center' => x - maxWidth / 2,
    _ => x.toDouble(),
  };
}

final class NativeSceneInput {
  NativeSceneInput({
    required this.width,
    required this.height,
    required this.id,
    required this.name,
    required this.preview,
    required this.background,
    List<NativeSceneNumber>? numbers,
    List<NativeSceneElement>? elements,
  }) : elements = List.unmodifiable(elements ?? numbers ?? const []) {
    NativeFaceLimits.checkDimensions(width, height);
    final encoded = utf8.encode(name);
    if (!RegExp(r'^\d{9}$').hasMatch(id) ||
        name.trim().isEmpty ||
        encoded.length > 60 ||
        utf8.decode(encoded) != name ||
        name.runes.any((r) => r < 32 || r == 127)) {
      throw const FormatException('Invalid native metadata');
    }
    if (numbers != null && elements != null) {
      throw const FormatException(
        'Supply numbers or ordered elements, not both',
      );
    }
    if (background.width != width || background.height != height) {
      throw const FormatException('Background must cover canvas');
    }
    if (this.elements.length > 63 || this.numbers.length > 32) {
      throw const FormatException('Scene component budget exceeded');
    }
    for (final e in this.elements) {
      final (left, w, h) = switch (e) {
        NativeSceneImage() => (e.x.toDouble(), e.image.width, e.image.height),
        NativeSceneNumber() => (e.left, e.maxWidth, e.height),
      };
      if (left < 0 || e.y < 0 || left + w > width || e.y + h > height) {
        throw const FormatException('Element outside canvas');
      }
    }
    if (encodedLength > NativeFaceLimits.maxPackageBytes) {
      throw const FormatException('Scene exceeds 8MiB budget');
    }
  }
  final int width, height;
  final String id, name;
  final NativeRgbaImage preview, background;

  /// Background is implicit first, then these elements in painter/z order.
  final List<NativeSceneElement> elements;
  List<NativeSceneNumber> get numbers =>
      elements.whereType<NativeSceneNumber>().toList();
  List<NativeRgbaImage> get singles => [
    background,
    for (final e in elements)
      if (e is NativeSceneImage) e.image,
    for (final n in numbers)
      if (n.unit != null) n.unit!,
  ];
  int get elementCount => 1 + elements.length;
  int get definitionCount => elementCount + singles.length + 2 * numbers.length;
  int get tableEnd => 256 + definitionCount * 16;
  int get propertyStart => tableEnd;
  int get propertySize => elementCount * 16 + numbers.length * 20;
  int get previewOffset => tableEnd + propertySize;
  int get previewBlockLength => 12 + preview.rgba.length;
  int get backgroundOffset => previewOffset + previewBlockLength;
  int get backgroundBlockLength => 12 + background.rgba.length;
  int get digitsOffset =>
      backgroundOffset + singles.fold<int>(0, (s, i) => s + 12 + i.rgba.length);
  int get digitsBlockLength =>
      numbers.fold<int>(0, (s, n) => s + 12 + n.digits.first.rgba.length * 10);
  int get encodedLength => digitsOffset + digitsBlockLength;
}
