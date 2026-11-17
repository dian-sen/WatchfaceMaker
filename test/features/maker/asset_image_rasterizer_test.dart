import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oronbox/src/features/maker/compiler/asset_image_rasterizer.dart';

void main() {
  image.Image fixture() {
    final result = image.Image(width: 4, height: 2, numChannels: 3);
    for (var y = 0; y < 2; y++) {
      for (var x = 0; x < 4; x++) {
        result.setPixelRgb(x, y, x * 60, y * 100, 20);
      }
    }
    return result;
  }

  Uint8List png() => Uint8List.fromList(image.encodePng(fixture()));
  Uint8List jpg() =>
      Uint8List.fromList(image.encodeJpg(fixture(), quality: 100));

  test('PNG center cover crops horizontally and matches golden pixels', () {
    final out = AssetImageRasterizer.rasterize(png(), width: 2, height: 2);
    expect((out.width, out.height), (2, 2));
    expect(out.rgba.length, 16);
    expect(out.rgba, [
      60,
      0,
      20,
      255,
      120,
      0,
      20,
      255,
      60,
      100,
      20,
      255,
      120,
      100,
      20,
      255,
    ]);
  });

  test('JPEG center cover matches lossy golden within tolerance', () {
    final out = AssetImageRasterizer.rasterize(jpg(), width: 2, height: 2);
    for (final (index, expected) in [
      (0, [60, 0, 20, 255]),
      (4, [120, 0, 20, 255]),
      (8, [60, 100, 20, 255]),
      (12, [120, 100, 20, 255]),
    ]) {
      for (var channel = 0; channel < 3; channel++) {
        expect(
          (out.rgba[index + channel] - expected[channel]).abs(),
          lessThan(20),
        );
      }
      expect(out.rgba[index + 3], 255);
    }
  });

  test('center cover uses the center of a portrait source', () {
    final source = image.Image(width: 2, height: 4, numChannels: 3);
    for (var y = 0; y < 4; y++) {
      for (var x = 0; x < 2; x++) {
        source.setPixelRgb(x, y, y * 50, x * 80, 0);
      }
    }
    final out = AssetImageRasterizer.rasterize(
      Uint8List.fromList(image.encodePng(source)),
      width: 2,
      height: 2,
    );
    expect(out.rgba, [
      50,
      0,
      0,
      255,
      50,
      80,
      0,
      255,
      100,
      0,
      0,
      255,
      100,
      80,
      0,
      255,
    ]);
  });

  test('rejects bad bytes and hard input/output limits', () {
    expect(
      () => AssetImageRasterizer.rasterize(Uint8List(0), width: 1, height: 1),
      throwsFormatException,
    );
    expect(
      () => AssetImageRasterizer.rasterize(Uint8List(4), width: 1, height: 1),
      throwsFormatException,
    );
    expect(
      () => AssetImageRasterizer.rasterize(png(), width: 1025, height: 1),
      throwsFormatException,
    );
    expect(
      () => AssetImageRasterizer.rasterize(
        Uint8List(8 * 1024 * 1024 + 1),
        width: 1,
        height: 1,
      ),
      throwsFormatException,
    );
  });

  test('rejects animated PNG and truncated PNG/JPEG', () {
    final valid = png();
    final animated = Uint8List.fromList([
      ...valid.take(33),
      0,
      0,
      0,
      8,
      0x61,
      0x63,
      0x54,
      0x4c,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      ...valid.skip(33),
    ]);
    expect(
      () => AssetImageRasterizer.rasterize(animated, width: 2, height: 2),
      throwsFormatException,
    );
    expect(
      () => AssetImageRasterizer.rasterize(
        valid.sublist(0, valid.length - 4),
        width: 2,
        height: 2,
      ),
      throwsFormatException,
    );
    final jpeg = jpg();
    expect(
      () => AssetImageRasterizer.rasterize(
        jpeg.sublist(0, jpeg.length - 2),
        width: 2,
        height: 2,
      ),
      throwsFormatException,
    );
  });
}
