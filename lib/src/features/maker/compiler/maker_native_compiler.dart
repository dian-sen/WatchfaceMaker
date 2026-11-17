// Adapted from band10-toolkit (MIT); see LICENSE and NOTICE.
import 'dart:convert';
import 'dart:typed_data';

import 'native_face_input.dart';
import 'native_face_inspector.dart';

/// Unverified Band 10 reference structure. No installer or device claim.
final class ExperimentalNativeFace {
  ExperimentalNativeFace._(Uint8List bytes, this.inspection)
    : bytes = bytes.asUnmodifiableView();

  final Uint8List bytes;
  final NativeFaceInspection inspection;
  String get fileName => '${inspection.id}.experimental.face';
  bool get experimental => true;
  bool get deviceValidated => false;
  String get format => 'band10-reference-uncompressed-bgra';
}

/// Pure Dart, deterministic, single-normal-face compiler. No AOD, compression,
/// palettes, unit glyph, spacing, arbitrary widgets or implicit canvas scaling.
final class MakerNativeCompiler {
  const MakerNativeCompiler();

  ExperimentalNativeFace compile(NativeFaceInput input) {
    final bytes = Uint8List(input.encodedLength);
    final data = ByteData.sublistView(bytes);
    void u16(int at, int value) => data.setUint16(at, value, Endian.little);
    void u32(int at, int value) => data.setUint32(at, value, Endian.little);
    void reference(int at, int index, int type) {
      // All references in this deliberately small subset fit in a byte.
      bytes[at] = index;
      bytes[at + 3] = type;
    }

    void definition(int at, int index, int type, int target, int length) {
      u16(at, index);
      bytes[at + 3] = type;
      u32(at + 8, target);
      u32(at + 12, length);
    }

    void imageHeader(int at, NativeRgbaImage image, int count) {
      if (count > 1) bytes[at + 1] = count;
      u16(at + 4, image.width);
      u16(at + 6, image.height);
      u32(at + 8, image.rgba.length * count);
    }

    void pixels(int at, NativeRgbaImage image) {
      for (var i = 0; i < image.rgba.length; i += 4) {
        bytes[at + i] = image.rgba[i + 2];
        bytes[at + i + 1] = image.rgba[i + 1];
        bytes[at + i + 2] = image.rgba[i];
        bytes[at + i + 3] = image.rgba[i + 3];
      }
    }

    const previewAt = 456;
    final backgroundAt = previewAt + 12 + input.preview.rgba.length;
    final digitsAt = backgroundAt + 12 + input.background.rgba.length;
    bytes.setRange(0, 4, const [0x5a, 0xa5, 0x34, 0x12]);
    u32(0x10, 0x800);
    u16(0x1c, 1);
    u16(0x1e, 1);
    u32(0x20, previewAt);
    bytes.setRange(0x28, 0x31, ascii.encode(input.id));
    final name = utf8.encode(input.name);
    bytes.setRange(0x68, 0x68 + name.length, name);
    u32(0xa8 + 4, previewAt);
    // Section order 0..9; empty sections still point at the next definition.
    const counts = [3, 0, 1, 1, 0, 0, 0, 2, 0, 0];
    var table = 256;
    for (var type = 0; type < counts.length; type++) {
      u32(0xa8 + 8 + type * 8, counts[type]);
      u32(0xa8 + 12 + type * 8, table);
      table += counts[type] * 16;
    }
    for (var i = 0; i < 3; i++) {
      definition(256 + i * 16, i, 0, 368 + i * 16, 16);
    }
    definition(304, 0, 2, backgroundAt, 12 + input.background.rgba.length);
    definition(320, 0, 3, digitsAt, 12 + input.digits.first.rgba.length * 10);
    definition(336, 0, 7, 416, 20);
    definition(352, 1, 7, 436, 20);
    reference(368, 0, 2); // Static full background, including caller's colon.
    reference(384, 0, 7);
    reference(400, 1, 7);
    u16(384 + 4, input.hourX);
    u16(384 + 6, input.hourY);
    u16(400 + 4, input.minuteX);
    u16(400 + 6, input.minuteY);
    for (final item in [(416, 0x08), (436, 0x10)]) {
      bytes[item.$1] = item.$2;
      bytes[item.$1 + 1] = 0x11;
      bytes[item.$1 + 2] = 2; // Two digits.
      bytes[item.$1 + 3] = 0x15; // Number + leading zero + left aligned.
      reference(item.$1 + 8, 0, 3); // Shared 0..9 image list.
    }
    imageHeader(previewAt, input.preview, 1);
    pixels(previewAt + 12, input.preview);
    imageHeader(backgroundAt, input.background, 1);
    pixels(backgroundAt + 12, input.background);
    imageHeader(digitsAt, input.digits.first, 10);
    var pixelAt = digitsAt + 12;
    for (final digit in input.digits) {
      pixels(pixelAt, digit);
      pixelAt += digit.rgba.length;
    }
    final inspection = NativeFaceInspector.inspect(
      bytes,
      expectedNativeWidth: input.nativeWidth,
      expectedNativeHeight: input.nativeHeight,
    );
    return ExperimentalNativeFace._(bytes, inspection);
  }
}
