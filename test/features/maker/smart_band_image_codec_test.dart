import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/smart_band_image_codec.dart';

void main() {
  SmartBandImage frame(List<int> c) => SmartBandImage(
    width: 3,
    height: 2,
    rgba: List.generate(24, (i) => c[i % 4]),
  );
  test('single palette indexed image sign 0x10 compressed round trip', () {
    final image = frame([255, 0, 0, 255]);
    final encoded = SmartBandImageCodec.encodeImage(image);
    expect(encoded.sign, 0x10);
    expect(encoded.compressed, isTrue);
    final decoded = SmartBandImageCodec.decodeImage(encoded.bytes);
    expect(decoded.rgba, image.rgba);
  });
  test('10 frames with independent palettes round trip and encode deterministically', () {
    final frames = List.generate(
      10,
      (i) => frame([i * 20, 255 - i * 20, 0, 255]),
    );
    final encoded = SmartBandImageCodec.encodeList(frames);
    expect(encoded.sign, 0x10);
    expect(encoded.frameCount, 10);
    expect(SmartBandImageCodec.encodeList(frames).bytes, encoded.bytes);
    final decoded = SmartBandImageCodec.decodeList(encoded.bytes);
    expect(
      decoded.map((f) => f.rgba).toList(),
      frames.map((f) => f.rgba).toList(),
    );
  });
  test('11 frame list handles mixed transparent palette entries', () {
    final frames = List.generate(
      11,
      (i) => frame([i * 17, 40, 180, i.isEven ? 0 : 255]),
    );
    final encoded = SmartBandImageCodec.encodeList(frames);
    expect(
      SmartBandImageCodec.decodeList(encoded.bytes).map((f) => f.rgba).toList(),
      frames.map((f) => f.rgba).toList(),
    );
  });
  test('more than 256 colors falls back to BGRA RLE v1', () {
    final rgba = <int>[];
    for (var i = 0; i < 300; i++) {
      rgba.addAll([i & 255, (i >> 8) & 255, 17, 255]);
    }
    final image = SmartBandImage(width: 20, height: 15, rgba: rgba);
    final encoded = SmartBandImageCodec.encodeImage(image);
    expect(encoded.sign, 0);
    expect(SmartBandImageCodec.decodeImage(encoded.bytes).rgba, image.rgba);
  });
  test('reject truncated RLE frames lengths and dimension mismatch', () {
    final encoded = SmartBandImageCodec.encodeImage(frame([0, 0, 0, 255]));
    expect(
      () => SmartBandImageCodec.decodeImage(
        encoded.bytes.sublist(0, encoded.bytes.length - 1),
      ),
      throwsFormatException,
    );
    expect(
      () => SmartBandImageCodec.encodeList([
        frame([0, 0, 0, 0]),
        SmartBandImage(width: 2, height: 2, rgba: List.filled(16, 0)),
      ]),
      throwsFormatException,
    );
    expect(
      () => SmartBandImageCodec.decodeList([0, 1, 4]),
      throwsFormatException,
    );
  });
}
