// Strict reader for the isolated named-face candidate grammar only.
// MIT reference: band10-toolkit 015545f7cacfe8904812da438b950933e3937b9a,
// parser/binary.ts; see NOTICE and LICENSE.band10-toolkit.
import 'dart:convert';
import 'dart:typed_data';

import 'native_face_input.dart';
import 'native_scene_inspector.dart';
import 'smart_band_image_codec.dart';

final class NativeCandidateResource {
  NativeCandidateResource._({
    required this.type,
    required this.index,
    required this.offset,
    required this.length,
    required this.compressed,
    required this.listLengthConvention,
    required List<SmartBandImage> frames,
  }) : frames = List.unmodifiable(frames);

  /// -1 = preview, 2 = single image, 3 = ten-digit list.
  final int type, index, offset, length;
  final bool compressed;
  final SmartBandListLengthConvention? listLengthConvention;
  final List<SmartBandImage> frames;
}

final class NativeCandidateReport {
  NativeCandidateReport._({
    required this.id,
    required this.name,
    required this.runtimeVersionCode,
    required this.previewOffset,
    required this.backgroundOffset,
    required List<NativeSceneNumberReport> numbers,
    required List<NativeCandidateResource> resources,
  }) : numbers = List.unmodifiable(numbers),
       resources = List.unmodifiable(resources);
  final String id, name;
  final int previewOffset, backgroundOffset, runtimeVersionCode;
  int get width => 336;
  int get height => 480;
  final List<NativeSceneNumberReport> numbers;
  final List<NativeCandidateResource> resources;
  bool get experimental => true;
  bool get deviceValidated => false;
}

final class _Definition {
  const _Definition(this.type, this.index, this.at, this.offset, this.length);
  final int type, index, at, offset, length;
}

final class _Block {
  const _Block(
    this.type,
    this.index,
    this.offset,
    this.length,
    this.width,
    this.height,
    this.compressed,
    this.convention,
  );
  final int type, index, offset, length, width, height;
  final bool compressed;
  final SmartBandListLengthConvention? convention;
  int get count => type == 3 ? 10 : 1;
  int get rawLength => 12 + width * height * 4 * count;
}

/// Structural parsing is independent of the candidate compiler. RLE decoding
/// reuses the bounded codec. Semantic checking is NOT fully independent: after
/// validating the ORIGINAL candidate bytes and every encoded extent, this
/// reader builds a bounded canonical legacy BGRA copy for NativeSceneInspector.
/// Only pointer/extent fields and decoded resources are rewritten in that copy;
/// every element/widget PROPERTY BYTE is copied unchanged, so bad refs, source,
/// coordinates, ordering, reserved bits and leading-zero/alignment bits cannot
/// be repaired or hidden by normalization. Never round-trip via the compiler.
abstract final class NativeCandidateInspector {
  static NativeCandidateReport inspect(List<int> input) {
    if (input.length < 0x148 ||
        input.length > NativeFaceLimits.maxPackageBytes ||
        input.any((v) => v < 0 || v > 255)) {
      throw const FormatException('Candidate outside file budget');
    }
    final bytes = Uint8List.fromList(input);
    final data = ByteData.sublistView(bytes);
    int u16(int at) => data.getUint16(at, Endian.little);
    int u32(int at) => data.getUint32(at, Endian.little);
    void equal(Object? actual, Object? expected, String label) {
      if (actual != expected) throw FormatException('Invalid candidate $label');
    }

    void range(int at, int length) {
      if (at < 0 ||
          length < 0 ||
          at > bytes.length ||
          length > bytes.length - at) {
        throw const FormatException('Candidate range outside file');
      }
    }

    void zeros(int at, int length) {
      range(at, length);
      for (var i = at; i < at + length; i++) {
        equal(bytes[i], 0, 'reserved byte at $i');
      }
    }

    String nameAt(int at, int length, {required bool requireNul}) {
      final field = bytes.sublist(at, at + length);
      final nul = field.indexOf(0);
      if (requireNul && nul < 0) {
        throw const FormatException('Candidate name is not NUL terminated');
      }
      final used = nul < 0 ? length : nul;
      if (used > 60) {
        throw const FormatException('Candidate name exceeds 60 bytes');
      }
      if (nul >= 0) zeros(at + nul, length - nul);
      final name = utf8.decode(field.sublist(0, used), allowMalformed: false);
      if (name.trim().isEmpty || name.runes.any((r) => r < 32 || r == 127)) {
        throw const FormatException('Invalid candidate name');
      }
      return name;
    }

    equal(u32(0), 0x1234a55a, 'magic');
    equal(u32(0x10), 0x800, 'flags');
    equal(u16(0x1c), 1, 'face count');
    equal(u16(0x1e), 1, 'style count');
    final runtimeVersionCode = bytes[4] | bytes[5] << 8 | bytes[6] << 16;
    zeros(7, 9);
    zeros(0x14, 8);
    zeros(0x24, 4);
    final idField = bytes.sublist(0x28, 0x68);
    final idEnd = idField.indexOf(0);
    if (idEnd != 9 && idEnd != 12) {
      throw const FormatException(
        'Candidate ID must be NUL-terminated 9/12 digits',
      );
    }
    final id = ascii.decode(idField.sublist(0, idEnd));
    if (!RegExp(r'^\d+$').hasMatch(id) ||
        RegExp(r'^0+$').hasMatch(id) ||
        id.startsWith('1209')) {
      throw const FormatException('Invalid or restricted candidate ID');
    }
    zeros(0x28 + idEnd, 0x40 - idEnd);
    zeros(0xa4, 8);
    final name = nameAt(0x100, 0x40, requireNul: true);
    equal(
      nameAt(0x68, 60, requireNul: false),
      name,
      'header/name-block agreement',
    );
    zeros(0x140, 8); // Unknown upstream semantics; strict candidate subset = 0.
    equal(u32(0xac), u32(0x20), 'preview pointers');

    final counts = <int>[], tables = <int>[];
    var tableEnd = 0x148;
    const maxima = [64, 0, 96, 32, 0, 0, 0, 32, 0, 0];
    for (var type = 0; type < 10; type++) {
      final count = u32(0xb0 + type * 8), offset = u32(0xb4 + type * 8);
      if (count > maxima[type]) {
        throw const FormatException('Candidate definition budget exceeded');
      }
      equal(offset, tableEnd, 'section $type offset');
      range(offset, count * 16);
      counts.add(count);
      tables.add(offset);
      tableEnd += count * 16;
    }
    if (counts[0] < 1 || counts[2] < 1 || counts[3] != counts[7]) {
      throw const FormatException('Invalid candidate definition counts');
    }
    final definitions = <_Definition>[];
    for (var type = 0; type < 10; type++) {
      for (var i = 0; i < counts[type]; i++) {
        final at = tables[type] + i * 16;
        equal(u16(at), i, 'definition index');
        equal(bytes[at + 3], type, 'definition type');
        zeros(at + 2, 1);
        zeros(at + 4, 4);
        final offset = u32(at + 8), length = u32(at + 12);
        range(offset, length);
        definitions.add(_Definition(type, i, at, offset, length));
      }
    }
    var propertyEnd = tableEnd;
    for (final d in definitions.where((d) => d.type == 0 || d.type == 7)) {
      equal(d.offset, propertyEnd, 'ordered property offset');
      equal(d.length, d.type == 0 ? 16 : 20, 'property length');
      propertyEnd += d.length;
    }
    final previewOffset = u32(0x20);
    equal(previewOffset, propertyEnd, 'preview offset');

    // Preflight ALL sizes before any pixel decode or canonical allocation.
    // Total decoded/canonical size is bounded, not merely each individual image.
    var rawTotal = propertyEnd - 0x48;
    final blocks = <_Block>[];
    void block(int type, int index, int at, int length) {
      range(at, length);
      if (length < 12) throw const FormatException('Truncated candidate image');
      final sign = bytes[at], count = type == 3 ? 10 : 1;
      final compressed = type == 3 ? bytes[at + 2] == 4 : bytes[at + 1] == 4;
      if (sign != 0 && sign != 0x10) {
        throw const FormatException('Unsupported candidate image sign');
      }
      equal(
        bytes[at + 1],
        type == 3 ? 10 : (compressed ? 4 : 0),
        'image count/mode',
      );
      equal(bytes[at + 2], type == 3 && compressed ? 4 : 0, 'compression mode');
      equal(bytes[at + 3], 0, 'image reserved byte');
      final width = u16(at + 4), height = u16(at + 6), declared = u32(at + 8);
      NativeFaceLimits.checkDimensions(width, height);
      final rawFrame = sign == 0x10
          ? 1024 + width * height
          : width * height * 4;
      final rawLength = 12 + width * height * 4 * count;
      rawTotal += rawLength;
      if (rawTotal > NativeFaceLimits.maxPackageBytes) {
        throw const FormatException(
          'Candidate decoded/canonical budget exceeded',
        );
      }
      SmartBandListLengthConvention? convention;
      final tableBytes = compressed && type == 3 ? count * 4 : 0;
      if (compressed && type == 3) {
        if (declared == length - 12 - tableBytes) {
          convention = SmartBandListLengthConvention.excludesTable;
        } else if (declared == length - 12) {
          convention = SmartBandListLengthConvention.includesTable;
        } else {
          throw const FormatException('Candidate list extent mismatch');
        }
      } else {
        equal(declared, length - 12, 'image extent');
      }
      if (!compressed) {
        // Codec accepts some overlong palette payloads; this grammar never does.
        equal(length, 12 + rawFrame * count, 'exact raw payload extent');
      } else {
        range(at + 12, tableBytes);
        var cursor = at + 12 + tableBytes;
        for (var frame = 0; frame < count; frame++) {
          final frameLength = type == 3
              ? u32(at + 12 + frame * 4)
              : length - 12;
          if (frameLength < 8 || frameLength > at + length - cursor) {
            throw const FormatException(
              'Candidate compressed frame outside block',
            );
          }
          equal(u32(cursor), 0x5aa521e0, 'RLE magic');
          equal(
            u32(cursor + 4),
            (rawFrame << 4) | (sign == 0x10 ? 1 : 4),
            'RLE shape/BPP',
          );
          cursor += frameLength;
        }
        equal(cursor, at + length, 'RLE table consumption');
      }
      blocks.add(
        _Block(type, index, at, length, width, height, compressed, convention),
      );
    }

    range(previewOffset, 12);
    final previewLength = 12 + u32(previewOffset + 8);
    block(-1, 0, previewOffset, previewLength);
    var resourceEnd = previewOffset + previewLength;
    for (final d in definitions.where((d) => d.type == 2 || d.type == 3)) {
      equal(d.offset, resourceEnd, 'ordered disjoint resource offset');
      block(d.type, d.index, d.offset, d.length);
      resourceEnd += d.length;
    }
    equal(resourceEnd, bytes.length, 'fully consumed file');
    equal(blocks[1].width, 336, 'canvas width');
    equal(blocks[1].height, 480, 'canvas height');

    final resources = <NativeCandidateResource>[];
    for (final b in blocks) {
      final isolated = bytes.sublist(b.offset, b.offset + b.length);
      // Do not let codec magic sniffing reinterpret raw pixels as compressed
      // data (a legitimate raw first color can happen to match the RLE magic).
      final frames = <SmartBandImage>[];
      if (b.compressed) {
        frames.addAll(
          b.type == 3
              ? SmartBandImageCodec.decodeList(isolated)
              : [SmartBandImageCodec.decodeImage(isolated)],
        );
      } else {
        final indexed = isolated[0] == 0x10;
        final frameLength = indexed
            ? 1024 + b.width * b.height
            : b.width * b.height * 4;
        for (var frame = 0; frame < b.count; frame++) {
          final start = 12 + frame * frameLength;
          final rgba = Uint8List(b.width * b.height * 4);
          for (var pixel = 0; pixel < b.width * b.height; pixel++) {
            final source = indexed
                ? start + isolated[start + 1024 + pixel] * 4
                : start + pixel * 4;
            final dest = pixel * 4;
            rgba[dest] = isolated[source + 2];
            rgba[dest + 1] = isolated[source + 1];
            rgba[dest + 2] = isolated[source];
            rgba[dest + 3] = isolated[source + 3];
          }
          frames.add(
            SmartBandImage(width: b.width, height: b.height, rgba: rgba),
          );
        }
      }
      resources.add(
        NativeCandidateResource._(
          type: b.type,
          index: b.index,
          offset: b.offset,
          length: b.length,
          compressed: b.compressed,
          listLengthConvention: b.convention,
          frames: frames,
        ),
      );
    }

    // This is a semantic adapter, not a second encoding/repair of properties.
    // Keep original property bytes; mutate ONLY layout metadata in a new buffer.
    final canonical = Uint8List(rawTotal);
    canonical.setRange(0, 0x100, bytes);
    // Legacy semantic checker only understands the old 9-digit/zero-version
    // header. Validate the original full identity above, then replace ONLY that
    // header in the temporary adapter; retain every original property byte.
    canonical.fillRange(4, 16, 0);
    canonical.fillRange(0x28, 0x68, 0);
    canonical.setAll(0x28, ascii.encode(id.substring(0, 9)));
    canonical.setRange(0x100, propertyEnd - 0x48, bytes, 0x148);
    final cd = ByteData.sublistView(canonical);
    void put32(int at, int value) => cd.setUint32(at, value, Endian.little);
    put32(0x20, previewOffset - 0x48);
    put32(0xac, previewOffset - 0x48);
    for (var type = 0; type < 10; type++) {
      put32(0xb4 + type * 8, tables[type] - 0x48);
    }
    final canonicalOffsets = <int, int>{};
    var cursor = propertyEnd - 0x48;
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i], r = resources[i];
      canonicalOffsets[b.offset] = cursor;
      canonical[cursor + 1] = b.type == 3 ? 10 : 0;
      cd.setUint16(cursor + 4, b.width, Endian.little);
      cd.setUint16(cursor + 6, b.height, Endian.little);
      put32(cursor + 8, b.rawLength - 12);
      var pixelAt = cursor + 12;
      for (final frame in r.frames) {
        for (var p = 0; p < frame.rgba.length; p += 4) {
          canonical[pixelAt++] = frame.rgba[p + 2];
          canonical[pixelAt++] = frame.rgba[p + 1];
          canonical[pixelAt++] = frame.rgba[p];
          canonical[pixelAt++] = frame.rgba[p + 3];
        }
      }
      cursor += b.rawLength;
    }
    for (final d in definitions) {
      final at = d.at - 0x48;
      if (d.type == 0 || d.type == 7) {
        put32(at + 8, d.offset - 0x48);
      } else {
        put32(at + 8, canonicalOffsets[d.offset]!);
        final b = blocks.firstWhere(
          (b) => b.type == d.type && b.index == d.index,
        );
        put32(at + 12, b.rawLength);
      }
    }
    equal(cursor, canonical.length, 'canonical budget accounting');
    final semantics = NativeSceneInspector.inspect(canonical);
    return NativeCandidateReport._(
      id: id,
      name: name,
      runtimeVersionCode: runtimeVersionCode,
      previewOffset: previewOffset,
      backgroundOffset: blocks[1].offset,
      numbers: semantics.numbers,
      resources: resources,
    );
  }
}
