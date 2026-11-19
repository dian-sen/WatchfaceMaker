// Isolated research candidate, NOT a firmware-compatible or installable export.
// MIT reference adaptation: band10-toolkit 015545f7cacfe8904812da438b950933e3937b9a,
// parser/binary.ts and builder/nativeCore.ts. See NOTICE and LICENSE.band10-toolkit.
import 'dart:convert';
import 'dart:typed_data';

import 'native_candidate_inspector.dart';
import 'native_face_input.dart';
import 'native_scene_input.dart';
import 'smart_band_image_codec.dart';

final class NativeCandidateResult {
  NativeCandidateResult._(Uint8List data, this.inspection)
    : bytes = data.asUnmodifiableView();

  final Uint8List bytes;
  final NativeCandidateReport inspection;
  bool get deviceValidated => false;
  bool get experimental => true;
  String get format => 'named-face-optional-rle-research-candidate';
  String get fileName => '${inspection.id}.named.candidate.bin';
}

/// One named 336x480 face only. No UI, default-export or installer integration.
/// Flags 0x800 and counts 1/1 are conservative research choices, not firmware
/// claims. The extra name block's last eight bytes have UNKNOWN semantics and
/// are deliberately zero. Multi-face/style conventions are not extrapolated.
final class NativeCandidateCompiler {
  const NativeCandidateCompiler();

  NativeCandidateResult compile(
    NativeSceneInput scene, {
    bool compress = true,
    String? runtimeId,
    int runtimeVersionCode = 0,
    bool requireIndexedPalette = false,
    SmartBandListLengthConvention listLengthConvention =
        SmartBandListLengthConvention.excludesTable,
  }) {
    if (scene.width != 336 || scene.height != 480) {
      throw const FormatException('Candidate requires a 336x480 canvas');
    }
    final effectiveId = runtimeId ?? scene.id;
    if (!RegExp(r'^\d{9}(?:\d{3})?$').hasMatch(effectiveId) ||
        RegExp(r'^0+$').hasMatch(effectiveId) ||
        effectiveId.startsWith('1209')) {
      throw const FormatException(
        'Candidate ID must be 9/12 digits outside restricted prefix',
      );
    }
    if (runtimeVersionCode < 0 || runtimeVersionCode > 0xffffff) {
      throw const FormatException(
        'Candidate runtime version outside 24-bit range',
      );
    }
    final singles = scene.singles, numbers = scene.numbers;
    SmartBandImage image(NativeRgbaImage value) => SmartBandImage(
      width: value.width,
      height: value.height,
      rgba: value.rgba,
    );

    final counts = [
      scene.elementCount,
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
    const definitionsStart = 0x148; // 0xa8 + 0x58 + 0x48.
    final tables = <int>[];
    var cursor = definitionsStart;
    for (final count in counts) {
      tables.add(cursor);
      cursor += count * 16;
    }
    final propertyStart = cursor;
    cursor += scene.elementCount * 16 + numbers.length * 20;
    final previewOffset = cursor;
    // Always lay out actual encoded byte extents, never scene.encodedLength or
    // its raw-image offsets. Palette overhead and RLE tables both affect size.
    final blocks = <SmartBandEncodedBlock>[];
    final offsets = <int>[];
    void append(SmartBandEncodedBlock block) {
      if (requireIndexedPalette && block.sign != 0x10) {
        throw const FormatException(
          'Palette-only candidate exceeds 256 exact RGBA colors',
        );
      }
      offsets.add(cursor);
      cursor += block.bytes.length;
      if (cursor > NativeFaceLimits.maxPackageBytes) {
        throw const FormatException('Candidate exceeds package budget');
      }
      blocks.add(block);
    }

    append(
      SmartBandImageCodec.encodeImage(image(scene.preview), compress: compress),
    );
    for (final single in singles) {
      append(
        SmartBandImageCodec.encodeImage(image(single), compress: compress),
      );
    }
    for (final number in numbers) {
      append(
        SmartBandImageCodec.encodeList(
          number.digits.map(image).toList(),
          compress: compress,
          // Explicitly excludesTable by default, as in the two locally studied
          // samples; includesTable remains an opt-in reference dialect.
          lengthConvention: listLengthConvention,
        ),
      );
    }
    final out = Uint8List(cursor);
    final data = ByteData.sublistView(out);
    void u16(int at, int value) => data.setUint16(at, value, Endian.little);
    void u32(int at, int value) => data.setUint32(at, value, Endian.little);
    void reference(int at, int index, int type) {
      data.setUint32(at, index | type << 24, Endian.little);
    }

    void definition(int at, int index, int type, int offset, int length) {
      u16(at, index);
      data.setUint8(at + 3, type);
      u32(at + 8, offset);
      u32(at + 12, length);
    }

    u32(0, 0x1234a55a);
    u32(4, runtimeVersionCode);
    u32(0x10, 0x800);
    u16(0x1c, 1);
    u16(0x1e, 1);
    u32(0x20, previewOffset);
    u32(0xac, previewOffset);
    for (var type = 0; type < 10; type++) {
      u32(0xb0 + type * 8, counts[type]);
      u32(0xb4 + type * 8, tables[type]);
    }
    for (var i = 0; i < scene.elementCount; i++) {
      definition(tables[0] + i * 16, i, 0, propertyStart + i * 16, 16);
    }
    for (var i = 0; i < singles.length; i++) {
      definition(
        tables[2] + i * 16,
        i,
        2,
        offsets[1 + i],
        blocks[1 + i].bytes.length,
      );
    }
    for (var i = 0; i < numbers.length; i++) {
      final block = 1 + singles.length + i;
      definition(
        tables[3] + i * 16,
        i,
        3,
        offsets[block],
        blocks[block].bytes.length,
      );
      definition(
        tables[7] + i * 16,
        i,
        7,
        propertyStart + scene.elementCount * 16 + i * 20,
        20,
      );
    }
    reference(propertyStart, 0, 2);
    var singleIndex = 1, numberIndex = 0;
    for (var i = 0; i < scene.elements.length; i++) {
      final element = scene.elements[i], at = propertyStart + (i + 1) * 16;
      switch (element) {
        case NativeSceneImage():
          reference(at, singleIndex++, 2);
        case NativeSceneNumber():
          reference(at, numberIndex++, 7);
      }
      u16(at + 4, element.x);
      u16(at + 6, element.y);
    }
    var unitIndex = 1 + scene.elements.whereType<NativeSceneImage>().length;
    for (var i = 0; i < numbers.length; i++) {
      final number = numbers[i];
      final at = propertyStart + scene.elementCount * 16 + i * 20;
      final code = NativeSources.values[number.source]!.code;
      data.setUint8(at, int.parse(code.substring(0, 2), radix: 16));
      data.setUint8(at + 1, int.parse(code.substring(2), radix: 16));
      data.setUint8(at + 2, number.count);
      data.setUint8(
        at + 3,
        0x10 |
            (number.leadingZero ? 4 : 0) |
            {'right': 0, 'left': 1, 'center': 2}[number.align]!,
      );
      reference(at + 8, i, 3);
      data.setUint8(at + 13, number.spacing);
      if (number.unit != null) reference(at + 16, unitIndex++, 2);
    }
    out.setAll(0x28, ascii.encode(effectiveId));
    out.setAll(0x68, utf8.encode(scene.name));
    // First 0x40 bytes contain <=60 UTF-8 bytes followed by NUL/padding;
    // the final 8 bytes at 0x140 remain zero, with unknown format semantics.
    out.setAll(0x100, utf8.encode(scene.name));
    for (var i = 0; i < blocks.length; i++) {
      out.setAll(offsets[i], blocks[i].bytes);
    }
    return NativeCandidateResult._(out, NativeCandidateInspector.inspect(out));
  }
}
