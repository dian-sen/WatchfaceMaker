import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/smart_band_image_codec.dart';

Uint8List block({
  required int sign,
  required int flags,
  int mode = 0,
  required int width,
  required int height,
  required List<int> payload,
}) {
  final out = Uint8List(12 + payload.length);
  out[0] = sign;
  out[1] = flags;
  out[2] = mode;
  out[4] = width & 255;
  out[5] = width >> 8;
  out[6] = height & 255;
  out[7] = height >> 8;
  final n = payload.length;
  for (var i = 0; i < 4; i++) {
    out[8 + i] = (n >> (8 * i)) & 255;
  }
  out.setRange(12, out.length, payload);
  return out;
}

List<int> rleHeader(int rawBytes, int bpp, List<int> packets) {
  final info = rawBytes * 16 + bpp;
  return [
    0xe0,
    0x21,
    0xa5,
    0x5a,
    info & 255,
    (info >> 8) & 255,
    (info >> 16) & 255,
    (info >> 24) & 255,
    ...packets,
  ];
}

void main() {
  test('output blocks match fixed upstream encoder vectors', () {
    final single = SmartBandImageCodec.encodeImage(
      SmartBandImage(width: 1, height: 1, rgba: [10, 20, 30, 255]),
    );
    expect(single.bytes.length, 43);
    expect(single.bytes.take(12).toList(), [
      16,
      4,
      0,
      0,
      1,
      0,
      1,
      0,
      31,
      0,
      0,
      0,
    ]);
    expect(
      sha256.convert(single.bytes).toString(),
      '7c8b5807de645885893902d24ed0bd28073b22ed255cee6bfc06ca6785b49819',
    );

    final list = SmartBandImageCodec.encodeList([
      SmartBandImage(width: 1, height: 1, rgba: [1, 2, 3, 255]),
      SmartBandImage(width: 1, height: 1, rgba: [4, 5, 6, 255]),
    ]);
    expect(list.bytes.length, 82);
    expect(list.bytes.take(20).toList(), [
      16,
      2,
      4,
      0,
      1,
      0,
      1,
      0,
      70,
      0,
      0,
      0,
      31,
      0,
      0,
      0,
      31,
      0,
      0,
      0,
    ]);
    expect(
      sha256.convert(list.bytes).toString(),
      'e08b3e69f417f0df63bf2d15b64ed7ed3d95d902b808018896509b9fc46df490',
    );

    final rgba = <int>[];
    for (var i = 0; i < 300; i++) {
      rgba.addAll([i & 255, (i >> 8) & 255, 17, 255]);
    }
    final truecolor = SmartBandImageCodec.encodeImage(
      SmartBandImage(width: 20, height: 15, rgba: rgba),
    );
    expect(truecolor.bytes.length, 1520);
    expect(truecolor.bytes.take(12).toList(), [
      0,
      4,
      0,
      0,
      20,
      0,
      15,
      0,
      228,
      5,
      0,
      0,
    ]);
    expect(
      sha256.convert(truecolor.bytes).toString(),
      '02f96eed05a7b54b5ed3c5df734ce2aebb7701115d86efc31e8faa3cdd296944',
    );
  });

  test('single compressed image uses flags byte, never list-mode byte', () {
    final image = SmartBandImage(width: 1, height: 1, rgba: [10, 20, 30, 255]);
    final encoded = SmartBandImageCodec.encodeImage(image);
    expect(encoded.bytes[1], 4);
    expect(encoded.bytes[2], 0);
    expect(SmartBandImageCodec.decodeImage(encoded.bytes).rgba, image.rgba);
  });

  test('compressed lists decode both observed header-length conventions', () {
    final frames = [
      SmartBandImage(width: 1, height: 1, rgba: [1, 2, 3, 255]),
      SmartBandImage(width: 1, height: 1, rgba: [4, 5, 6, 255]),
    ];
    for (final convention in SmartBandListLengthConvention.values) {
      final encoded = SmartBandImageCodec.encodeList(
        frames,
        lengthConvention: convention,
      );
      final len =
          encoded.bytes[8] |
          (encoded.bytes[9] << 8) |
          (encoded.bytes[10] << 16) |
          (encoded.bytes[11] << 24);
      if (convention == SmartBandListLengthConvention.includesTable) {
        expect(encoded.bytes.length, 12 + len);
      } else {
        expect(encoded.bytes.length, 12 + 8 + len);
      }
      final decoded = SmartBandImageCodec.decodeList(encoded.bytes);
      expect(decoded.map((f) => f.rgba).toList(), [
        frames[0].rgba,
        frames[1].rgba,
      ]);
    }
  });

  test('RLE1 compressed RGB565 and RGB565-alpha pixels decode', () {
    final rgb565 = block(
      sign: 3,
      flags: 4,
      width: 1,
      height: 1,
      payload: rleHeader(2, 2, [1, 0x00, 0xf8]),
    );
    expect(SmartBandImageCodec.decodeImage(rgb565).rgba, [248, 0, 0, 255]);
    final rgb565a = block(
      sign: 6,
      flags: 4,
      width: 1,
      height: 1,
      payload: rleHeader(3, 3, [1, 0x1f, 0x00, 0x7f]),
    );
    expect(SmartBandImageCodec.decodeImage(rgb565a).rgba, [0, 0, 248, 127]);
  });

  test('RLE1 high-bit literal packet accepts multiple BGRA pixels', () {
    final raw = [10, 20, 30, 40, 50, 60, 70, 80];
    final encoded = block(
      sign: 0,
      flags: 4,
      width: 2,
      height: 1,
      payload: rleHeader(8, 4, [0x82, ...raw]),
    );
    expect(SmartBandImageCodec.decodeImage(encoded).rgba, [
      30,
      20,
      10,
      40,
      70,
      60,
      50,
      80,
    ]);
  });

  test('rejects list dimensions exceeding aggregate RGBA budget', () {
    final encoded = block(
      sign: 0x10,
      flags: 5,
      mode: 4,
      width: 1024,
      height: 1024,
      payload: List<int>.filled(20, 0),
    );
    expect(
      () => SmartBandImageCodec.decodeList(encoded),
      throwsFormatException,
    );
  });
}
