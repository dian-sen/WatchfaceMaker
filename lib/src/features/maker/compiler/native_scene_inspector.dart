// Independent structural reader for the MIT reference subset only.
import 'dart:convert';
import 'dart:typed_data';

import 'native_face_input.dart';
import 'native_scene_input.dart';

final class _NativeDefinition {
  const _NativeDefinition({
    required this.type,
    required this.index,
    required this.offset,
    required this.length,
  });
  final int type, index, offset, length;
}

final class NativeSceneNumberReport {
  const NativeSceneNumberReport({
    required this.source,
    required this.digits,
    required this.leadingZero,
    required this.alignment,
    required this.spacing,
    required this.x,
    required this.y,
    required this.listIndex,
  });
  final String source;
  final String alignment;
  final int digits;
  final int spacing;
  final int x;
  final int y;
  final int listIndex;
  final bool leadingZero;
}

final class NativeSceneReport {
  NativeSceneReport({
    required this.id,
    required this.name,
    required this.width,
    required this.height,
    required this.previewOffset,
    required this.backgroundOffset,
    required List<NativeSceneNumberReport> numbers,
  }) : numbers = List.unmodifiable(numbers);
  final String id;
  final String name;
  final int width;
  final int height;
  final int previewOffset;
  final int backgroundOffset;
  final List<NativeSceneNumberReport> numbers;
  bool get deviceValidated => false;
}

abstract final class NativeSceneInspector {
  static NativeSceneReport inspect(List<int> input) {
    if (input.length < 0x100 ||
        input.length > NativeFaceLimits.maxPackageBytes ||
        input.any((byte) => byte < 0 || byte > 255)) {
      throw const FormatException('File outside native scene limits');
    }
    final bytes = Uint8List.fromList(input);
    final data = ByteData.sublistView(bytes);
    int u16(int offset) => data.getUint16(offset, Endian.little);
    int u32(int offset) => data.getUint32(offset, Endian.little);
    void equal(int actual, int expected, String label) {
      if (actual != expected) {
        throw FormatException('Invalid $label ($actual != $expected)');
      }
    }

    void range(int offset, int length) {
      if (offset < 0 ||
          length < 0 ||
          offset > bytes.length ||
          length > bytes.length - offset) {
        throw const FormatException('Range outside file');
      }
    }

    void zeros(int offset, int length) {
      range(offset, length);
      for (var index = offset; index < offset + length; index++) {
        if (bytes[index] != 0) {
          throw FormatException('Reserved bytes not zero at $index');
        }
      }
    }

    if (bytes[0] != 0x5a ||
        bytes[1] != 0xa5 ||
        bytes[2] != 0x34 ||
        bytes[3] != 0x12) {
      throw const FormatException('Bad native magic');
    }
    equal(u32(0x10), 0x800, 'device flag');
    equal(u16(0x1c), 1, 'face count');
    equal(u16(0x1e), 1, 'style count');
    zeros(4, 12);
    zeros(0x14, 8);
    zeros(0x24, 4);
    zeros(0x31, 0x37);
    zeros(0xa4, 4);
    zeros(0xa8, 4);

    final id = ascii.decode(bytes.sublist(0x28, 0x31));
    if (!RegExp(r'^\d{9}$').hasMatch(id)) {
      throw const FormatException('Bad face ID');
    }
    final nameBytes = bytes.sublist(0x68, 0xa4);
    final nul = nameBytes.indexOf(0);
    if (nul >= 0) zeros(0x68 + nul, 60 - nul);
    final name = utf8.decode(nul < 0 ? nameBytes : nameBytes.sublist(0, nul));
    if (name.trim().isEmpty ||
        name.runes.any((rune) => rune < 32 || rune == 127)) {
      throw const FormatException('Invalid face name');
    }

    const face = 0xa8;
    equal(u32(face + 4), u32(0x20), 'face preview pointer');
    const sectionHeaders = <int, int>{
      0: 0x08,
      1: 0x10,
      2: 0x18,
      3: 0x20,
      4: 0x28,
      5: 0x30,
      6: 0x38,
      7: 0x40,
      8: 0x48,
      9: 0x50,
    };
    final counts = <int, int>{};
    final offsets = <int, int>{};
    var table = 0x100;
    for (final type in sectionHeaders.keys) {
      final header = face + sectionHeaders[type]!;
      final count = u32(header);
      final offset = u32(header + 4);
      counts[type] = count;
      offsets[type] = offset;
      equal(offset, table, 'type $type table');
      range(offset, count * 16);
      table += count * 16;
    }
    final elementCount = counts[0]!;
    final singleCount = counts[2]!;
    final listCount = counts[3]!;
    final widgetCount = counts[7]!;
    for (final type in [1, 4, 5, 6, 8, 9]) {
      equal(counts[type]!, 0, 'unsupported type $type');
    }
    if (elementCount < 1 ||
        elementCount > 64 ||
        widgetCount > 32 ||
        singleCount > 96 ||
        listCount > 32) {
      throw const FormatException('Scene definition budgets exceeded');
    }
    if (singleCount < 1) {
      throw const FormatException('Missing background resource');
    }
    equal(listCount, widgetCount, 'digit lists');

    final defs = <_NativeDefinition>[];
    for (final type in [0, 2, 3, 7]) {
      for (var index = 0; index < counts[type]!; index++) {
        final at = offsets[type]! + index * 16;
        equal(u16(at), index, 'type $type definition index');
        zeros(at + 2, 1);
        equal(bytes[at + 3], type, 'definition type');
        zeros(at + 4, 4);
        final offset = u32(at + 8);
        final length = u32(at + 12);
        range(offset, length);
        defs.add(
          _NativeDefinition(
            type: type,
            index: index,
            offset: offset,
            length: length,
          ),
        );
      }
    }
    final properties = <_NativeDefinition>[
      ...defs.where((def) => def.type == 0),
      ...defs.where((def) => def.type == 7),
    ];
    var property = table;
    for (final definition in properties) {
      equal(definition.offset, property, 'property order');
      equal(definition.length, definition.type == 0 ? 16 : 20, 'property size');
      property += definition.length;
    }
    final previewOffset = u32(0x20);
    equal(previewOffset, property, 'preview offset');

    ({int width, int height, int length}) imageBlock(int offset, int count) {
      range(offset, 12);
      equal(bytes[offset], 0, 'uncompressed image sign');
      equal(bytes[offset + 1], count == 1 ? 0 : count, 'image count');
      equal(bytes[offset + 2], 0, 'compression');
      equal(bytes[offset + 3], 0, 'image reserved');
      final width = u16(offset + 4);
      final height = u16(offset + 6);
      final length = u32(offset + 8);
      NativeFaceLimits.checkDimensions(width, height);
      equal(length, width * height * 4 * count, 'pixel length');
      range(offset + 12, length);
      return (width: width, height: height, length: 12 + length);
    }

    final preview = imageBlock(previewOffset, 1);
    final singleDefs = defs.where((def) => def.type == 2).toList();
    final listDefs = defs.where((def) => def.type == 3).toList();
    var resources = previewOffset + preview.length;
    final singles = <({int width, int height, int length})>[];
    for (final definition in singleDefs) {
      equal(definition.offset, resources, 'single resource offset');
      final block = imageBlock(resources, 1);
      equal(definition.length, block.length, 'single resource length');
      singles.add(block);
      resources += block.length;
    }
    final background = singles.first;
    final backgroundOffset = singleDefs.first.offset;
    final lists = <({int width, int height, int length})>[];
    for (final definition in listDefs) {
      equal(definition.offset, resources, 'digit list offset');
      final block = imageBlock(resources, 10);
      equal(definition.length, block.length, 'digit list length');
      lists.add(block);
      resources += block.length;
    }
    equal(resources, bytes.length, 'trailing data');
    final widgetDefs = defs.where((def) => def.type == 7).toList();
    final elementDefs = defs.where((def) => def.type == 0).toList();
    final numbers = <NativeSceneNumberReport>[];
    final usedLists = <int>{}, usedSingles = <int>{0};
    var nextSingle = 1;
    final units = <int>[];

    for (var index = 0; index < elementDefs.length; index++) {
      final definition = elementDefs[index];
      final at = definition.offset;
      final reference = bytes[at] | bytes[at + 1] << 8 | bytes[at + 2] << 16;
      final type = bytes[at + 3];
      final x = u16(at + 4);
      final y = u16(at + 6);
      zeros(at + 8, 8);
      if (index == 0) {
        equal(reference, 0, 'background reference');
        equal(type, 2, 'background type');
        equal(x, 0, 'background x');
        equal(y, 0, 'background y');
        continue;
      }
      if (type == 2) {
        equal(reference, nextSingle++, 'static image order');
        if (reference >= singles.length) {
          throw const FormatException('Missing static image');
        }
        final image = singles[reference];
        if (x + image.width > background.width ||
            y + image.height > background.height) {
          throw const FormatException('Static image outside canvas');
        }
        usedSingles.add(reference);
        continue;
      }
      equal(reference, numbers.length, 'number order');
      if (reference >= widgetDefs.length) {
        throw const FormatException('Missing number widget');
      }
      final widget = widgetDefs[reference];
      final widgetAt = widget.offset;
      final listIndex =
          bytes[widgetAt + 8] |
          bytes[widgetAt + 9] << 8 |
          bytes[widgetAt + 10] << 16;
      equal(type, 7, 'number element type');
      equal(listIndex, reference, 'number list reference');
      usedLists.add(listIndex);
      if (listIndex < 0 || listIndex >= lists.length) {
        throw const FormatException('Number points to missing digit list');
      }
      final list = lists[listIndex];
      final count = bytes[widgetAt + 2];
      final spacing = bytes[widgetAt + 13];
      final alignment = bytes[widgetAt + 3] & 3;
      var unitWidth = 0;
      final unitType = bytes[widgetAt + 19];
      if (unitType == 2) {
        final ref =
            bytes[widgetAt + 16] |
            bytes[widgetAt + 17] << 8 |
            bytes[widgetAt + 18] << 16;
        if (ref >= singles.length || ref == 0) {
          throw const FormatException('Missing unit');
        }
        if (singles[ref].height != list.height) {
          throw const FormatException('Unit height mismatch');
        }
        unitWidth = singles[ref].width;
        units.add(ref);
        usedSingles.add(ref);
      } else {
        equal(unitType, 0, 'unit type');
        zeros(widgetAt + 16, 3);
      }
      final width = count * list.width + (count - 1) * spacing + unitWidth;
      final left = alignment == 0
          ? x - width
          : alignment == 2
          ? x - width / 2
          : x;
      if (count < 1 ||
          left < 0 ||
          left + width > background.width ||
          y + list.height > background.height) {
        throw const FormatException('Number widget outside canvas');
      }
      zeros(widgetAt + 4, 4);
      equal(bytes[widgetAt + 12], 0, 'number flags2');
      zeros(widgetAt + 14, 2);
      if ((bytes[widgetAt + 3] & 0xf8) != 0x10 || bytes[widgetAt + 11] != 3) {
        throw const FormatException('Unsupported number widget flags');
      }
      final source = NativeSources.values.entries.firstWhere(
        (entry) =>
            entry.value.code.substring(0, 2).toUpperCase() ==
                bytes[widgetAt]
                    .toRadixString(16)
                    .padLeft(2, '0')
                    .toUpperCase() &&
            entry.value.code.substring(2).toUpperCase() ==
                bytes[widgetAt + 1]
                    .toRadixString(16)
                    .padLeft(2, '0')
                    .toUpperCase(),
        orElse: () => throw const FormatException('Unknown widget source'),
      );
      if (count != source.value.digits) {
        throw const FormatException('Widget digit count mismatches source');
      }
      if (unitType == 2 && !const ['battery', 'steps'].contains(source.key)) {
        throw const FormatException('Unsupported source unit');
      }
      numbers.add(
        NativeSceneNumberReport(
          source: source.key,
          digits: count,
          leadingZero: ((bytes[widgetAt + 3] >> 2) & 1) == 1,
          alignment: switch (alignment) {
            0 => 'right',
            1 => 'left',
            2 => 'center',
            _ => throw const FormatException('Invalid alignment'),
          },
          spacing: spacing,
          x: x,
          y: y,
          listIndex: listIndex,
        ),
      );
    }
    equal(numbers.length, widgetCount, 'unreferenced widgets');
    equal(usedLists.length, listCount, 'unreferenced lists');
    for (final ref in units) {
      equal(ref, nextSingle++, 'unit resource order');
    }
    equal(usedSingles.length, singleCount, 'unreferenced singles');
    return NativeSceneReport(
      id: id,
      name: name,
      width: background.width,
      height: background.height,
      previewOffset: previewOffset,
      backgroundOffset: backgroundOffset,
      numbers: numbers,
    );
  }
}
