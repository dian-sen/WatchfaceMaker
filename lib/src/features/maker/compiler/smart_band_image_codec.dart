// MIT Band 10 toolkit image codec subset adapted for format investigation.
// Copyright (c) 2026 Band 10 Toolkit contributors.
// Source/terms: LICENSE.band10-toolkit and NOTICE.
import 'dart:typed_data';

const _paletteBytes = 1024;
const _maxRun = 127;

final class SmartBandImage {
  factory SmartBandImage({
    required int width,
    required int height,
    required List<int> rgba,
  }) {
    SmartBandImageCodec._dimensions(width, height);
    if (rgba.length != width * height * 4 ||
        rgba.any((v) => v < 0 || v > 255)) {
      throw const FormatException('Invalid bounded RGBA image');
    }
    return SmartBandImage._(width, height, Uint8List.fromList(rgba));
  }

  SmartBandImage._(this.width, this.height, Uint8List rgba)
    : rgba = rgba.asUnmodifiableView();

  final int width, height;
  final Uint8List rgba;
}

/// Two observed length conventions, not a claim of device compatibility.
/// The fixed reference encoder includes the table; the two private 9 Pro BINs
/// exclude it. Decoding requires an exact, isolated definition block.
enum SmartBandListLengthConvention { includesTable, excludesTable }

final class SmartBandEncodedBlock {
  const SmartBandEncodedBlock(
    this.bytes, {
    required this.sign,
    required this.compressed,
    required this.frameCount,
    this.listLengthConvention,
  });
  final Uint8List bytes;
  final int sign;
  final bool compressed;
  final int frameCount;
  final SmartBandListLengthConvention? listLengthConvention;
}

abstract final class SmartBandImageCodec {
  static const _magic = [0xe0, 0x21, 0xa5, 0x5a];
  static const maxBlockBytes = 8 * 1024 * 1024;
  static const maxRgbaBytes = 16 * 1024 * 1024;

  static SmartBandEncodedBlock encodeImage(
    SmartBandImage image, {
    bool compress = true,
  }) {
    final indexed = _index(image.rgba);
    final sign = indexed == null ? 0 : 0x10;
    final raw = indexed ?? _toBgra(image.rgba);
    final payload = compress
        ? _compress(raw, indexed == null ? 4 : 1, palette: indexed != null)
        : raw;
    if (12 + payload.length > maxBlockBytes) {
      throw const FormatException('Image exceeds byte budget');
    }
    final out = Uint8List(12 + payload.length);
    out[0] = sign;
    if (compress) out[1] = 4; // single-image flags, not list count/mode
    _u16(out, 4, image.width);
    _u16(out, 6, image.height);
    _u32(out, 8, payload.length);
    out.setRange(12, out.length, payload);
    return SmartBandEncodedBlock(
      out,
      sign: sign,
      compressed: compress,
      frameCount: 1,
    );
  }

  static SmartBandEncodedBlock encodeList(
    List<SmartBandImage> images, {
    bool compress = true,
    SmartBandListLengthConvention lengthConvention =
        SmartBandListLengthConvention.includesTable,
  }) {
    if (images.isEmpty || images.length > 255) {
      throw const FormatException('Image list must contain 1..255 frames');
    }
    final first = images.first;
    if (images.any((i) => i.width != first.width || i.height != first.height)) {
      throw const FormatException('Image-list dimensions differ');
    }
    _outputBudget(first.width, first.height, images.length);
    // Test palette eligibility without retaining one index array per frame.
    final paletteMode = images.every((i) => _fitsPalette(i.rgba));
    final sign = paletteMode ? 0x10 : 0;
    final tableLength = compress ? images.length * 4 : 0;
    var blockLength = 12 + tableLength;
    final payloads = <Uint8List>[];
    for (final image in images) {
      final raw = paletteMode ? _index(image.rgba)! : _toBgra(image.rgba);
      final payload = compress
          ? _compress(raw, paletteMode ? 1 : 4, palette: paletteMode)
          : raw;
      blockLength += payload.length;
      if (blockLength > maxBlockBytes) {
        throw const FormatException('Image list exceeds byte budget');
      }
      payloads.add(payload);
    }
    final out = Uint8List(blockLength);
    out[0] = sign;
    out[1] = images.length;
    if (compress) out[2] = 4;
    _u16(out, 4, first.width);
    _u16(out, 6, first.height);
    _u32(
      out,
      8,
      blockLength -
          12 -
          (lengthConvention == SmartBandListLengthConvention.excludesTable
              ? tableLength
              : 0),
    );
    var cursor = 12 + tableLength;
    for (var i = 0; i < payloads.length; i++) {
      final frame = payloads[i];
      if (compress) _u32(out, 12 + i * 4, frame.length);
      out.setRange(cursor, cursor + frame.length, frame);
      cursor += frame.length;
    }
    return SmartBandEncodedBlock(
      out,
      sign: sign,
      compressed: compress,
      frameCount: images.length,
      listLengthConvention: lengthConvention,
    );
  }

  static SmartBandImage decodeImage(List<int> block) {
    final b = _bytes(block);
    if (b.length < 12) {
      throw const FormatException('Invalid single-image header');
    }
    final w = _r16(b, 4), h = _r16(b, 6), len = _r32(b, 8);
    _dimensions(w, h);
    _outputBudget(w, h, 1);
    if (len != b.length - 12) {
      throw FormatException(
        'Single-image length mismatch: header=$len, blockPayload=${b.length - 12}, dims=${w}x$h sign=${b[0]} mode=${b[2]}',
      );
    }
    return SmartBandImage(
      width: w,
      height: h,
      rgba: _decodePayload(
        b.sublist(12),
        b[0],
        w * h,
        compressed:
            b[1] == 4 ||
            b[1] == 8 ||
            b[2] == 4 ||
            b[2] == 8 ||
            _hasMagic(b.sublist(12)),
      ),
    );
  }

  static List<SmartBandImage> decodeList(List<int> block) {
    final b = _bytes(block);
    if (b.length < 12) {
      throw const FormatException('Truncated image-list header');
    }
    final sign = b[0],
        count = b[1],
        mode = b[2],
        w = _r16(b, 4),
        h = _r16(b, 6),
        len = _r32(b, 8);
    _dimensions(w, h);
    if (count == 0 || mode != 0 && mode != 4 && mode != 8) {
      throw const FormatException('Invalid image-list header');
    }
    _outputBudget(w, h, count);
    final compressed = mode == 4 || mode == 8;
    final tableLength = compressed ? count * 4 : 0;
    final includesTable = compressed && b.length == 12 + len;
    final excludesTable = compressed && b.length == 12 + tableLength + len;
    if (compressed && !includesTable && !excludesTable ||
        !compressed && b.length != 12 + len) {
      throw const FormatException('Invalid image-list payload length');
    }
    if (compressed && len < (includesTable ? tableLength : 0)) {
      throw const FormatException('Truncated image-list table');
    }
    final framePayloadLength = compressed
        ? (includesTable ? len - tableLength : len)
        : len;
    var cursor = 12 + tableLength;
    var framePayloadSum = 0;
    final result = <SmartBandImage>[];
    for (var i = 0; i < count; i++) {
      final length = compressed ? _r32(b, 12 + i * 4) : len ~/ count;
      if (!compressed && len % count != 0) {
        throw const FormatException('Uneven raw image-list payload');
      }
      if (length > framePayloadLength - framePayloadSum ||
          cursor + length > b.length) {
        throw const FormatException('Image frame exceeds block');
      }
      final frame = b.sublist(cursor, cursor + length);
      result.add(
        SmartBandImage(
          width: w,
          height: h,
          rgba: _decodePayload(
            frame,
            sign,
            w * h,
            compressed: compressed || _hasMagic(frame),
          ),
        ),
      );
      cursor += length;
      framePayloadSum += length;
    }
    if (framePayloadSum != framePayloadLength || cursor != b.length) {
      throw const FormatException('Image-list frame lengths mismatch');
    }
    return List.unmodifiable(result);
  }

  static Uint8List _bytes(List<int> input) {
    if (input.length < 12 ||
        input.length > maxBlockBytes ||
        input.any((v) => v < 0 || v > 255)) {
      throw const FormatException('Image block outside limits');
    }
    return Uint8List.fromList(input);
  }

  static void _dimensions(int w, int h) {
    if (w < 1 || h < 1 || w > 1024 || h > 1024 || w * h > 1024 * 1024) {
      throw const FormatException('Image dimensions outside limits');
    }
  }

  static void _outputBudget(int width, int height, int count) {
    final bytes = width * height * 4 * count;
    if (bytes > maxRgbaBytes) {
      throw const FormatException('Decoded RGBA exceeds memory budget');
    }
  }

  static bool _fitsPalette(List<int> rgba) {
    final colors = <int>{};
    for (var i = 0; i < rgba.length; i += 4) {
      colors.add(
        (rgba[i + 3] << 24) |
            (rgba[i] << 16) |
            (rgba[i + 1] << 8) |
            rgba[i + 2],
      );
      if (colors.length > 256) return false;
    }
    return true;
  }

  static Uint8List? _index(List<int> rgba) {
    final map = <int, int>{};
    final colors = <int>[];
    final indices = Uint8List(rgba.length ~/ 4);
    for (var p = 0, i = 0; i < rgba.length; p++, i += 4) {
      final c =
          (rgba[i + 3] << 24) |
          (rgba[i] << 16) |
          (rgba[i + 1] << 8) |
          rgba[i + 2];
      var n = map[c];
      if (n == null) {
        if (map.length == 256) return null;
        n = map.length;
        map[c] = n;
        colors.add(c);
      }
      indices[p] = n;
    }
    final out = Uint8List(_paletteBytes + indices.length);
    for (var n = 0; n < colors.length; n++) {
      final c = colors[n], i = n * 4;
      out[i] = c & 255;
      out[i + 1] = (c >> 8) & 255;
      out[i + 2] = (c >> 16) & 255;
      out[i + 3] = (c >> 24) & 255;
    }
    out.setRange(_paletteBytes, out.length, indices);
    return out;
  }

  static Uint8List _toBgra(List<int> rgba) {
    final o = Uint8List(rgba.length);
    for (var i = 0; i < rgba.length; i += 4) {
      o[i] = rgba[i + 2];
      o[i + 1] = rgba[i + 1];
      o[i + 2] = rgba[i];
      o[i + 3] = rgba[i + 3];
    }
    return o;
  }

  static Uint8List _decodePayload(
    List<int> payload,
    int sign,
    int pixels, {
    required bool compressed,
  }) {
    final hasMagic = payload.length >= 8 && _hasMagic(payload);
    if (compressed && !hasMagic) {
      throw const FormatException('Compressed image magic mismatch');
    }
    if (!compressed && hasMagic) {
      throw const FormatException(
        'Unexpected RLE payload without compressed mode',
      );
    }
    var raw = payload;
    var bpp = sign == 0x10
        ? 1
        : sign == 3
        ? 2
        : sign == 6
        ? 3
        : 4;
    if (compressed) {
      final info = _r32(payload, 4);
      bpp = info & 15;
      final expected = info >> 4;
      final palette = sign == 0x10 || bpp == 1;
      if (palette ? bpp != 1 : bpp < 2 || bpp > 4) {
        throw const FormatException('Unsupported compressed BPP');
      }
      final expectedPixels = palette ? _paletteBytes + pixels : pixels * bpp;
      if (expected != expectedPixels) {
        throw const FormatException('Compressed output dimensions mismatch');
      }
      raw = _rleDecode(payload.sublist(8), expected, palette, bpp);
    }
    if (sign == 0x10 || bpp == 1) {
      if (raw.length < _paletteBytes + pixels) {
        throw const FormatException('Indexed image payload truncated');
      }
      final rgba = Uint8List(pixels * 4);
      for (var p = 0; p < pixels; p++) {
        final i = raw[_paletteBytes + p] * 4, o = p * 4;
        rgba[o] = raw[i + 2];
        rgba[o + 1] = raw[i + 1];
        rgba[o + 2] = raw[i];
        rgba[o + 3] = raw[i + 3];
      }
      return rgba;
    }
    if ((sign == 0 || sign == 3 || sign == 6) &&
        (bpp == 2 || bpp == 3 || bpp == 4)) {
      if (raw.length != pixels * bpp) {
        throw const FormatException('True-color payload length mismatch');
      }
      final rgba = Uint8List(pixels * 4);
      for (var p = 0; p < pixels; p++) {
        final i = p * bpp, o = p * 4;
        if (bpp == 4) {
          rgba[o] = raw[i + 2];
          rgba[o + 1] = raw[i + 1];
          rgba[o + 2] = raw[i];
          rgba[o + 3] = raw[i + 3];
        } else {
          final low = raw[i], high = raw[i + 1];
          rgba[o] = high & 0xf8;
          rgba[o + 1] = (((high & 7) << 5) | ((low & 0xe0) >> 3)) & 0xfc;
          rgba[o + 2] = (low & 0x1f) << 3;
          rgba[o + 3] = bpp == 3 ? raw[i + 2] : 255;
        }
      }
      return rgba;
    }
    throw const FormatException('Unsupported sign/BPP/payload combination');
  }

  static Uint8List _compress(List<int> raw, int bpp, {required bool palette}) {
    final r = palette ? _rle2(raw) : _rle1(raw, bpp);
    final o = Uint8List(8 + r.length);
    o.setRange(0, 4, _magic);
    _u32(o, 4, (raw.length << 4) | bpp);
    o.setRange(8, o.length, r);
    return o;
  }

  static bool _hasMagic(List<int> b) =>
      b.length >= 8 &&
      List.generate(4, (i) => b[i] == _magic[i]).every((v) => v);

  static Uint8List _rleDecode(
    List<int> src,
    int expected,
    bool palette,
    int bytesPerPixel,
  ) {
    if (expected < 0 ||
        expected > maxBlockBytes ||
        !palette && (bytesPerPixel < 2 || bytesPerPixel > 4)) {
      throw const FormatException('RLE output outside limits');
    }
    final out = Uint8List(expected);
    var i = 0, o = 0;
    while (i < src.length && o < expected) {
      final c = src[i++], n = c & 127;
      if (n == 0) throw const FormatException('Zero-length RLE packet');
      if (palette) {
        if ((c & 128) != 0) {
          if (i + n > src.length || o + n > expected) {
            throw const FormatException('RLE2 literal overflow');
          }
          out.setRange(o, o + n, src, i);
          i += n;
          o += n;
        } else {
          if (i >= src.length || o + n > expected) {
            throw const FormatException('RLE2 repeat overflow');
          }
          out.fillRange(o, o + n, src[i++]);
          o += n;
        }
      } else if ((c & 128) != 0) {
        final bytes = n * bytesPerPixel;
        if (i + bytes > src.length || o + bytes > expected) {
          throw const FormatException('RLE1 literal overflow');
        }
        out.setRange(o, o + bytes, src, i);
        i += bytes;
        o += bytes;
      } else {
        if (i + bytesPerPixel > src.length ||
            o + n * bytesPerPixel > expected) {
          throw const FormatException('RLE1 repeat overflow');
        }
        for (var k = 0; k < n; k++) {
          out.setRange(o, o + bytesPerPixel, src, i);
          o += bytesPerPixel;
        }
        i += bytesPerPixel;
      }
    }
    if (i != src.length || o != expected) {
      throw const FormatException('RLE output length mismatch');
    }
    return out;
  }

  static Uint8List _rle1(List<int> d, int bpp) {
    final o = <int>[];
    var i = 0;
    while (i < d.length) {
      var n = 1;
      while (n < _maxRun &&
          i + (n + 1) * bpp <= d.length &&
          _equal(d, i, i + n * bpp, bpp)) {
        n++;
      }
      o.add(n);
      o.addAll(d.sublist(i, i + bpp));
      i += n * bpp;
    }
    return Uint8List.fromList(o);
  }

  static bool _equal(List<int> d, int a, int b, int n) {
    for (var i = 0; i < n; i++) {
      if (d[a + i] != d[b + i]) return false;
    }
    return true;
  }

  static Uint8List _rle2(List<int> d) {
    final o = <int>[];
    var i = 0;
    while (i < d.length) {
      var repeat = 1;
      while (repeat < _maxRun &&
          i + repeat < d.length &&
          d[i + repeat] == d[i]) {
        repeat++;
      }
      if (repeat >= 3) {
        o
          ..add(repeat)
          ..add(d[i]);
        i += repeat;
        continue;
      }
      final start = i;
      i += repeat;
      while (i < d.length && i - start < _maxRun) {
        var next = 1;
        while (next < 3 && i + next < d.length && d[i + next] == d[i]) {
          next++;
        }
        if (next >= 3) break;
        i += next < _maxRun - (i - start) ? next : _maxRun - (i - start);
      }
      final n = i - start;
      o.add(0x80 | n);
      o.addAll(d.sublist(start, i));
    }
    return Uint8List.fromList(o);
  }

  static int _r16(List<int> b, int i) => b[i] | (b[i + 1] << 8);
  static int _r32(List<int> b, int i) =>
      b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24);
  static void _u16(Uint8List b, int i, int v) {
    b[i] = v & 255;
    b[i + 1] = (v >> 8) & 255;
  }

  static void _u32(Uint8List b, int i, int v) {
    for (var n = 0; n < 4; n++) {
      b[i + n] = (v >> (8 * n)) & 255;
    }
  }
}
