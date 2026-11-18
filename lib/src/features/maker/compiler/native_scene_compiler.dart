// MIT band10-toolkit reference adaptation; see NOTICE. Unvalidated on devices.
import 'dart:convert';
import 'dart:typed_data';

import 'native_face_input.dart';
import 'native_scene_input.dart';
import 'native_scene_inspector.dart';

final class NativeSceneResult {
  NativeSceneResult._(Uint8List data, this.inspection)
    : bytes = data.asUnmodifiableView();
  final Uint8List bytes;
  final NativeSceneReport inspection;
  bool get deviceValidated => false;
  bool get experimental => true;
  String get format => 'band10-reference-uncompressed-bgra';
  String get fileName => '${inspection.id}.experimental.face';
}

final class NativeSceneCompiler {
  const NativeSceneCompiler();
  NativeSceneResult compile(NativeSceneInput s) {
    final singles = s.singles, numbers = s.numbers;
    final out = Uint8List(s.encodedLength);
    // Write into the same array: explicit little-endian, no host assumptions.
    final data = ByteData.sublistView(out);
    void u16(int p, int v) => data.setUint16(p, v, Endian.little);
    void u32(int p, int v) => data.setUint32(p, v, Endian.little);
    void reference(int p, int index, int type) {
      out[p] = index;
      out[p + 3] = type;
    }

    void def(int p, int i, int type, int at, int len) {
      u16(p, i);
      out[p + 3] = type;
      u32(p + 8, at);
      u32(p + 12, len);
    }

    out.setAll(0, [0x5a, 0xa5, 0x34, 0x12]);
    u32(0x10, 0x800);
    u16(0x1c, 1);
    u16(0x1e, 1);
    u32(0x20, s.previewOffset);
    out.setAll(0x28, ascii.encode(s.id));
    out.setAll(0x68, utf8.encode(s.name));
    u32(0xac, s.previewOffset);
    final counts = [
      s.elementCount,
      0,
      singles.length,
      numbers.length,
      0,
      0,
      0,
      numbers.length,
      0,
      0,
    ];
    var table = 256;
    final tables = <int>[];
    for (var type = 0; type < 10; type++) {
      tables.add(table);
      u32(0xb0 + type * 8, counts[type]);
      u32(0xb4 + type * 8, table);
      table += 16 * counts[type];
    }
    if (table != s.tableEnd) {
      throw StateError('Scene table length mismatch');
    }
    var cursor = s.backgroundOffset;
    final singleOffsets = <int>[];
    for (final image in singles) {
      singleOffsets.add(cursor);
      cursor += 12 + image.rgba.length;
    }
    final listOffsets = <int>[];
    for (final n in numbers) {
      listOffsets.add(cursor);
      cursor += 12 + 10 * n.digits.first.rgba.length;
    }
    if (cursor != out.length) {
      throw StateError('Scene resource length mismatch');
    }
    for (var i = 0; i < s.elementCount; i++) {
      def(tables[0] + i * 16, i, 0, s.propertyStart + i * 16, 16);
    }
    for (var i = 0; i < singles.length; i++) {
      def(
        tables[2] + i * 16,
        i,
        2,
        singleOffsets[i],
        12 + singles[i].rgba.length,
      );
    }
    for (var i = 0; i < numbers.length; i++) {
      def(
        tables[3] + i * 16,
        i,
        3,
        listOffsets[i],
        12 + 10 * numbers[i].digits.first.rgba.length,
      );
      def(
        tables[7] + i * 16,
        i,
        7,
        s.propertyStart + s.elementCount * 16 + i * 20,
        20,
      );
    }
    reference(s.propertyStart, 0, 2);
    var staticIndex = 1, numberIndex = 0;
    for (var i = 0; i < s.elements.length; i++) {
      final e = s.elements[i], p = s.propertyStart + (i + 1) * 16;
      switch (e) {
        case NativeSceneImage():
          reference(p, staticIndex++, 2);
        case NativeSceneNumber():
          reference(p, numberIndex++, 7);
      }
      // Alignment x is the anchor; do not replace it by the left edge.
      u16(p + 4, e.x);
      u16(p + 6, e.y);
    }
    var unitIndex = 1 + s.elements.whereType<NativeSceneImage>().length;
    for (var i = 0; i < numbers.length; i++) {
      final n = numbers[i], p = s.propertyStart + s.elementCount * 16 + i * 20;
      final code = NativeSources.values[n.source]!.code;
      out[p] = int.parse(code.substring(0, 2), radix: 16);
      out[p + 1] = int.parse(code.substring(2), radix: 16);
      out[p + 2] = n.count;
      out[p + 3] =
          0x10 |
          (n.leadingZero ? 4 : 0) |
          {'right': 0, 'left': 1, 'center': 2}[n.align]!;
      reference(p + 8, i, 3);
      out[p + 13] = n.spacing;
      if (n.unit != null) {
        reference(p + 16, unitIndex++, 2);
      }
    }
    void imageBlock(int p, List<NativeRgbaImage> frames) {
      final first = frames.first;
      out[p + 1] = frames.length == 1 ? 0 : frames.length;
      u16(p + 4, first.width);
      u16(p + 6, first.height);
      u32(p + 8, first.rgba.length * frames.length);
      var at = p + 12;
      for (final frame in frames) {
        for (var j = 0; j < frame.rgba.length; j += 4) {
          out[at++] = frame.rgba[j + 2];
          out[at++] = frame.rgba[j + 1];
          out[at++] = frame.rgba[j];
          out[at++] = frame.rgba[j + 3];
        }
      }
    }

    imageBlock(s.previewOffset, [s.preview]);
    for (var i = 0; i < singles.length; i++) {
      imageBlock(singleOffsets[i], [singles[i]]);
    }
    for (var i = 0; i < numbers.length; i++) {
      imageBlock(listOffsets[i], numbers[i].digits);
    }
    final report = NativeSceneInspector.inspect(out);
    if (report.width != s.width ||
        report.height != s.height ||
        report.numbers.length != numbers.length) {
      throw StateError('Scene inspection mismatch');
    }
    return NativeSceneResult._(out, report);
  }
}
