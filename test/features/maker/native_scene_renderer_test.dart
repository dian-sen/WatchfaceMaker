import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_renderer.dart';

NativeRgbaImage solid(int width, int height, List<int> color) =>
    NativeRgbaImage(
      width: width,
      height: height,
      rgba: List.generate(width * height * 4, (i) => color[i % 4]),
    );
List<int> pixel(NativeRgbaImage image, int x, int y) => image.rgba.sublist(
  (y * image.width + x) * 4,
  (y * image.width + x) * 4 + 4,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'decoded sprites use data values, alignment, suffix and painter order',
    () async {
      final background = solid(20, 10, [0, 0, 50, 255]);
      final scene = NativeSceneInput(
        width: 20,
        height: 10,
        id: '123456789',
        name: 'render',
        preview: background,
        background: background,
        elements: [
          NativeSceneNumber(
            x: 15,
            y: 2,
            source: 'battery',
            align: 'right',
            leadingZero: false,
            digits: List.generate(10, (i) => solid(2, 2, [i * 10, 0, 0, 255])),
            unit: solid(1, 2, [255, 255, 255, 255]),
          ),
          NativeSceneImage(x: 12, y: 2, image: solid(1, 1, [0, 255, 0, 255])),
          NativeSceneNumber(
            x: 2,
            y: 6,
            source: 'hour',
            digits: List.generate(10, (i) => solid(2, 2, [0, i * 10, 0, 255])),
          ),
        ],
      );
      final rendered = await NativeSceneRenderer.render(
        scene,
        valueFor: (_) => 7,
      );
      expect(pixel(rendered, 0, 0), [0, 0, 50, 255]);
      expect(pixel(rendered, 11, 2), [0, 0, 50, 255]);
      expect(pixel(rendered, 12, 2), [0, 255, 0, 255]);
      expect(pixel(rendered, 13, 2), [70, 0, 0, 255]);
      expect(pixel(rendered, 14, 2), [255, 255, 255, 255]);
      expect(pixel(rendered, 2, 6), [0, 0, 0, 255]);
      expect(pixel(rendered, 4, 6), [0, 70, 0, 255]);
      await expectLater(
        NativeSceneRenderer.render(scene, valueFor: (_) => 101),
        throwsFormatException,
      );
    },
  );

  test(
    'straight alpha is premultiplied only in temporary compositor pixels',
    () async {
      final background = solid(4, 4, [0, 0, 50, 255]);
      final overlay = solid(1, 1, [255, 0, 0, 128]);
      final before = overlay.rgba.toList();
      final scene = NativeSceneInput(
        width: 4,
        height: 4,
        id: '123456789',
        name: 'alpha',
        preview: background,
        background: background,
        elements: [NativeSceneImage(x: 1, y: 1, image: overlay)],
      );
      final rendered = await NativeSceneRenderer.render(
        scene,
        valueFor: (_) => 0,
      );
      final sample = pixel(rendered, 1, 1);
      expect(sample[0], closeTo(128, 1));
      expect(sample[1], 0);
      expect(sample[2], closeTo(25, 1));
      expect(sample[3], 255);
      expect(overlay.rgba, orderedEquals(before));
    },
  );
}
