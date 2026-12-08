import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oronbox/src/features/maker/compiler/asset_image_rasterizer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('record nonsquare EXIF JPEG decode dimensions', () async {
    for (final orientation in [1, 6, 8]) {
      final source = image.Image(width: 7, height: 11, numChannels: 3);
      for (var y = 0; y < source.height; y++) {
        for (var x = 0; x < source.width; x++) {
          source.setPixelRgb(x, y, x < 3 ? 240 : 10, y < 5 ? 200 : 20, 40);
        }
      }
      // Inject an exact APP1 block: the image encoder/decoder may bake or drop
      // orientation tags, which would make a generated EXIF fixture misleading.
      final jpeg = image.encodeJpg(source, quality: 100);
      final app1 = <int>[
        0xff,
        0xe1,
        0,
        34,
        69,
        120,
        105,
        102,
        0,
        0,
        73,
        73,
        42,
        0,
        8,
        0,
        0,
        0,
        1,
        0,
        18,
        1,
        3,
        0,
        1,
        0,
        0,
        0,
        orientation,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
      ];
      final bytes = Uint8List.fromList([
        jpeg[0],
        jpeg[1],
        ...app1,
        ...jpeg.sublist(2),
      ]);
      final encoded = AssetImageRasterizer.inspect(bytes, maxEdge: 512);
      final decoded = image.decodeJpg(bytes)!;
      final codec = await ui.instantiateImageCodec(
        bytes,
        allowUpscaling: false,
      );
      final forced = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 7,
        targetHeight: 11,
        allowUpscaling: false,
      );
      final frame = (await codec.getNextFrame()).image;
      final forcedFrame = (await forced.getNextFrame()).image;
      try {
        print(
          'EXIF orientation=$orientation stored=${encoded.width}x${encoded.height} dart=${decoded.width}x${decoded.height} tag=${decoded.exif.imageIfd.orientation} flutter=${frame.width}x${frame.height} forced=${forcedFrame.width}x${forcedFrame.height}',
        );
        expect(encoded.mime, 'image/jpeg');
        expect((encoded.width, encoded.height), (7, 11));
      } finally {
        frame.dispose();
        forcedFrame.dispose();
        codec.dispose();
        forced.dispose();
      }
    }
  });
}
