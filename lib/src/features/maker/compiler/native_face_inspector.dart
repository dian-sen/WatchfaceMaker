// Band 10 reference format adaptation; see LICENSE and NOTICE.
import 'dart:convert';
import 'dart:typed_data';

import 'native_face_input.dart';

final class NativeDefinition {
  const NativeDefinition({
    required this.index,
    required this.type,
    required this.offset,
    required this.length,
    required this.tableOffset,
  });
  final int index;
  final int type;
  final int offset;
  final int length;
  final int tableOffset;
}

final class NativeNumberWidget {
  const NativeNumberWidget({
    required this.source,
    required this.x,
    required this.y,
  });
  final String source;
  final int x;
  final int y;
  int get digits => 2;
  bool get leadingZero => true;
  int get imageListIndex => 0;
}

/// The dimensions describe resources, not proven device compatibility.
final class NativeFaceInspection {
  NativeFaceInspection._({
    required this.id,
    required this.name,
    required this.nativeWidth,
    required this.nativeHeight,
    required this.previewWidth,
    required this.previewHeight,
    required this.digitWidth,
    required this.digitHeight,
    required this.fileSize,
    required this.previewOffset,
    required this.backgroundOffset,
    required this.digitsOffset,
    required List<NativeDefinition> definitions,
    required List<NativeNumberWidget> widgets,
  }) : definitions = List.unmodifiable(definitions),
       widgets = List.unmodifiable(widgets);
  final String id;
  final String name;
  final int nativeWidth;
  final int nativeHeight;
  final int previewWidth;
  final int previewHeight;
  final int digitWidth;
  final int digitHeight;
  final int fileSize;
  final int previewOffset;
  final int backgroundOffset;
  final int digitsOffset;
  final List<NativeDefinition> definitions;
  final List<NativeNumberWidget> widgets;
  int get faceCount => 1;
  bool get experimental => true;
  bool get deviceValidated => false;
}

/// Independent, fail-closed reader for this minimal subset only. This does not
/// accept arbitrary upstream faces. It checks all bytes outside pixel payloads,
/// including reserved fields, exact ranges, references and contiguous ownership.
abstract final class NativeFaceInspector {
  static NativeFaceInspection inspect(
    List<int> input, {
    int? expectedNativeWidth,
    int? expectedNativeHeight,
  }) {
    if ((expectedNativeWidth == null) != (expectedNativeHeight == null)) {
      throw const FormatException('Supply both expected native dimensions');
    }
    if (expectedNativeWidth != null) {
      NativeFaceLimits.checkDimensions(
        expectedNativeWidth,
        expectedNativeHeight!,
      );
    }
    if (input.length < 492 || input.length > NativeFaceLimits.maxPackageBytes) {
      throw const FormatException('Native file length outside limits');
    }
    if (input.any((v) => v < 0 || v > 255)) {
      throw const FormatException('Native file contains non-byte values');
    }
    final reader = _Reader(Uint8List.fromList(input));
    reader.exact(0, const [0x5a, 0xa5, 0x34, 0x12], 'magic');
    reader.equal(reader.u32(0x10), 0x800, 'device flags');
    reader.equal(reader.u16(0x1c), 1, 'single normal face');
    reader.equal(reader.u16(0x1e), 1, 'single style');
    reader.zeros(4, 12);
    reader.zeros(0x14, 8);
    reader.zeros(0x24, 4);
    reader.zeros(0x31, 0x37);
    reader.zeros(0xa4, 4);
    final id = ascii.decode(reader.slice(0x28, 9), allowInvalid: true);
    if (id.length != 9 || !RegExp(r'^[0-9]{9}$').hasMatch(id)) {
      throw const FormatException('Invalid nine-digit ID');
    }
    final nameBytes = reader.slice(0x68, 60);
    final zero = nameBytes.indexOf(0);
    if (zero >= 0) reader.zeros(0x68 + zero, 60 - zero);
    final name = utf8.decode(zero < 0 ? nameBytes : nameBytes.sublist(0, zero));
    if (name.trim().isEmpty || name.runes.any((c) => c < 32 || c == 127)) {
      throw const FormatException('Invalid native name');
    }
    reader.zeros(0xa8, 4);
    final previewAt = reader.u32(0x20);
    reader.equal(reader.u32(0xac), previewAt, 'face preview reference');

    // Only 3 elements, 1 single background, 1 ten-digit list and 2 widgets.
    const sectionCounts = [3, 0, 1, 1, 0, 0, 0, 2, 0, 0];
    final definitions = <NativeDefinition>[];
    var tableEnd = 0x100;
    for (var type = 0; type < sectionCounts.length; type++) {
      final headerAt = 0xb0 + type * 8;
      final count = reader.u32(headerAt);
      reader.equal(count, sectionCounts[type], 'section $type count');
      reader.equal(reader.u32(headerAt + 4), tableEnd, 'section $type table');
      reader.range(tableEnd, count * 16);
      for (var index = 0; index < count; index++) {
        final at = tableEnd + index * 16;
        reader.equal(reader.u16(at), index, 'definition index');
        reader.zeros(at + 2, 1);
        reader.equal(reader.byte(at + 3), type, 'definition type');
        reader.zeros(at + 4, 4);
        final offset = reader.u32(at + 8);
        final length = reader.u32(at + 12);
        reader.range(offset, length);
        definitions.add(
          NativeDefinition(
            index: index,
            type: type,
            offset: offset,
            length: length,
            tableOffset: at,
          ),
        );
      }
      tableEnd += count * 16;
    }
    final elements = definitions.where((d) => d.type == 0).toList();
    final background = definitions.singleWhere((d) => d.type == 2);
    final digitList = definitions.singleWhere((d) => d.type == 3);
    final numbers = definitions.where((d) => d.type == 7).toList();
    var propertyEnd = tableEnd;
    for (final def in [...elements, ...numbers]) {
      reader.equal(def.offset, propertyEnd, 'property offset/overlap');
      reader.equal(def.length, def.type == 0 ? 16 : 20, 'property size');
      propertyEnd += def.length;
    }
    reader.equal(previewAt, propertyEnd, 'preview offset');
    final preview = reader.image(previewAt, 1);
    reader.equal(
      background.offset,
      previewAt + preview.length,
      'background offset',
    );
    final bg = reader.image(background.offset, 1);
    reader.equal(background.length, bg.length, 'background definition length');
    reader.equal(
      digitList.offset,
      background.offset + bg.length,
      'digit list offset',
    );
    final digits = reader.image(digitList.offset, 10);
    reader.equal(
      digitList.length,
      digits.length,
      'digit list definition length',
    );
    reader.equal(
      digitList.offset + digits.length,
      input.length,
      'trailing data',
    );
    if (expectedNativeWidth != null) {
      reader.equal(bg.width, expectedNativeWidth, 'native width');
      reader.equal(bg.height, expectedNativeHeight!, 'native height');
    }
    final widgets = <NativeNumberWidget>[];
    for (var i = 0; i < elements.length; i++) {
      final at = elements[i].offset;
      reader.equal(
        reader.u24(at),
        i == 0 ? 0 : i - 1,
        'element reference index',
      );
      reader.equal(
        reader.byte(at + 3),
        i == 0 ? 2 : 7,
        'element reference type',
      );
      final x = reader.u16(at + 4);
      final y = reader.u16(at + 6);
      reader.zeros(at + 8, 8);
      if (i == 0) {
        reader.equal(x, 0, 'background x');
        reader.equal(y, 0, 'background y');
        continue;
      }
      if (x + 2 * digits.width > bg.width || y + digits.height > bg.height) {
        throw const FormatException('Number widget is outside native canvas');
      }
      final property = numbers[i - 1].offset;
      reader.exact(property, [
        i == 1 ? 0x08 : 0x10,
        0x11,
        2,
        0x15,
      ], 'number source/count/flags');
      reader.zeros(property + 4, 4);
      reader.equal(
        reader.u24(property + 8),
        digitList.index,
        'widget image-list reference',
      );
      reader.equal(reader.byte(property + 11), 3, 'widget image-list type');
      reader.zeros(property + 12, 8);
      widgets.add(
        NativeNumberWidget(source: i == 1 ? '0811' : '1011', x: x, y: y),
      );
    }
    return NativeFaceInspection._(
      id: id,
      name: name,
      nativeWidth: bg.width,
      nativeHeight: bg.height,
      previewWidth: preview.width,
      previewHeight: preview.height,
      digitWidth: digits.width,
      digitHeight: digits.height,
      fileSize: input.length,
      previewOffset: previewAt,
      backgroundOffset: background.offset,
      digitsOffset: digitList.offset,
      definitions: definitions,
      widgets: widgets,
    );
  }
}

final class _ImageRange {
  const _ImageRange(this.width, this.height, this.length);
  final int width;
  final int height;
  final int length;
}

final class _Reader {
  _Reader(this.bytes) : data = ByteData.sublistView(bytes);
  final Uint8List bytes;
  final ByteData data;

  void range(int offset, int length) {
    if (offset < 0 ||
        length < 0 ||
        offset > bytes.length ||
        length > bytes.length - offset) {
      throw const FormatException('Native range is outside file');
    }
  }

  int byte(int at) {
    range(at, 1);
    return bytes[at];
  }

  int u16(int at) {
    range(at, 2);
    return data.getUint16(at, Endian.little);
  }

  int u24(int at) {
    range(at, 3);
    return bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16);
  }

  int u32(int at) {
    range(at, 4);
    return data.getUint32(at, Endian.little);
  }

  Uint8List slice(int at, int length) {
    range(at, length);
    return Uint8List.sublistView(bytes, at, at + length);
  }

  void equal(int actual, int expected, String label) {
    if (actual != expected) {
      throw FormatException('Invalid $label: $actual, expected $expected');
    }
  }

  void zeros(int at, int length) {
    range(at, length);
    for (var i = at; i < at + length; i++) {
      if (bytes[i] != 0) throw FormatException('Nonzero reserved byte at $i');
    }
  }

  void exact(int at, List<int> expected, String label) {
    range(at, expected.length);
    for (var i = 0; i < expected.length; i++) {
      equal(bytes[at + i], expected[i], label);
    }
  }

  _ImageRange image(int at, int count) {
    range(at, 12);
    exact(at, [0, count == 1 ? 0 : count, 0, 0], 'raw BGRA image flags/count');
    final width = u16(at + 4);
    final height = u16(at + 6);
    NativeFaceLimits.checkDimensions(width, height);
    final size = width * height * 4 * count;
    equal(u32(at + 8), size, 'raw BGRA payload length');
    range(at + 12, size);
    return _ImageRange(width, height, 12 + size);
  }
}
