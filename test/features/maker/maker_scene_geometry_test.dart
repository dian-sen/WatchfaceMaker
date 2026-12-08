import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_project_scene_adapter.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_text_metrics.dart';

NativeRgbaImage _solid(int width, int height) => NativeRgbaImage(
  width: width,
  height: height,
  rgba: List.generate(width * height * 4, (i) => i % 4 == 3 ? 255 : 0),
);

WatchfaceProject _project(MakerComponent component) => WatchfaceProject.create(
  profile: MakerDeviceProfiles.band10,
  template: MakerTemplate.blank,
).addComponent(component);

NativeSceneInput _decoded(NativeSceneInput scene) => const MakerBinCompiler()
    .compile(scene, targetId: 'band10')
    .inspection
    .decodedScene;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  test('fractional static rectangles at every edge retain one integer extent in BIN', () async {
    final cases = [
      (
        rect: const MakerRect(x: 0, y: 10.5, width: 201.5, height: 24.5),
        expected: (0, 11, 202, 24),
      ),
      (
        rect: const MakerRect(x: 10.5, y: 10.5, width: 201.5, height: 24.5),
        expected: (11, 11, 201, 24),
      ),
      (
        rect: const MakerRect(x: 10.5, y: 0, width: 201.5, height: 24.5),
        expected: (11, 0, 201, 25),
      ),
      (
        rect: const MakerRect(x: 10.5, y: 495.5, width: 201.5, height: 24.5),
        expected: (11, 496, 201, 24),
      ),
      (
        rect: const MakerRect(x: .25, y: .25, width: 10.5, height: 10.5),
        expected: (0, 0, 11, 11),
      ),
      (
        rect: const MakerRect(x: .75, y: .75, width: 10.5, height: 10.5),
        expected: (1, 1, 10, 10),
      ),
    ];
    for (final sample in cases) {
      final component = MakerComponent(
        id: 'static',
        type: MakerComponentType.text,
        layer: 1,
        rect: sample.rect,
        text: 'I',
        style: const MakerStyle(fontSize: 8),
      );
      final scene = await MakerSceneRasterizer.rasterize(
        _project(component),
        nativeId: '123456789',
      );
      final image = _decoded(scene).elements.single as NativeSceneImage;
      expect((
        image.x,
        image.y,
        image.image.width,
        image.image.height,
      ), sample.expected);
      expect(image.x + image.image.width, lessThanOrEqualTo(212));
      expect(image.y + image.image.height, lessThanOrEqualTo(520));
    }
  });

  test('logical text that exactly fits remains exportable when its pixel extent shrinks', () async {
    var component = const MakerComponent(
      id: 'text',
      type: MakerComponentType.text,
      layer: 1,
      rect: MakerRect(x: 20.5, y: 20.5, width: 100, height: 40),
      text: 'WW',
      style: MakerStyle(fontSize: 18.25),
    );
    final painter = MakerTextMetrics.text(component, component.text);
    try {
      component = component.copyWith(
        rect: component.rect.copyWith(
          width: painter.width,
          height: painter.height.ceilToDouble() + .25,
        ),
      );
    } finally {
      painter.dispose();
    }
    final scene = await MakerSceneRasterizer.rasterize(
      _project(component),
      nativeId: '123456789',
    );
    final image = _decoded(scene).elements.single as NativeSceneImage;
    expect(image.image.width, lessThan(component.rect.width));
    expect(image.image.height, lessThan(component.rect.height));
    expect([
      for (var i = 3; i < image.image.rgba.length; i += 4) image.image.rgba[i],
    ], contains(greaterThan(0)));
  });

  for (final alignment in ['left', 'center', 'right']) {
    test(
      'odd-width battery $alignment anchors stay in canvas and component at all edges',
      () {
        final background = _solid(212, 520);
        final glyphs = List.generate(10, (_) => _solid(5, 8));
        final unit = _solid(
          4,
          8,
        ); // Three digits + unit = 19 pixels, deliberately odd.
        NativeSceneInput adapt(MakerRect rect) {
          final component = MakerComponent(
            id: 'battery',
            type: MakerComponentType.battery,
            layer: 1,
            rect: rect,
            style: MakerStyle(alignment: alignment),
          );
          return MakerProjectSceneAdapter.adapt(
            _project(component),
            nativeId: '123456789',
            background: background,
            preview: background,
            numberGlyphs: {'battery': glyphs},
            units: {'battery': unit},
          );
        }

        const tightRects = [
          MakerRect(x: 0, y: 0, width: 19, height: 8),
          MakerRect(x: 193, y: 0, width: 19, height: 8),
          MakerRect(x: 0, y: 512, width: 19, height: 8),
          MakerRect(x: 193, y: 512, width: 19, height: 8),
          MakerRect(x: .5, y: .5, width: 19.5, height: 8.5),
          MakerRect(x: 192.5, y: 511.5, width: 19.5, height: 8.5),
        ];
        if (alignment == 'center') {
          for (final rect in tightRects) {
            // Integer center anchors need a spare pixel for odd sprite widths.
            expect(() => adapt(rect), throwsFormatException);
          }
        }
        final rects = alignment == 'center'
            ? const [
                MakerRect(x: 0, y: 0, width: 20, height: 8),
                MakerRect(x: 192, y: 0, width: 20, height: 8),
                MakerRect(x: 0, y: 512, width: 20, height: 8),
                MakerRect(x: 192, y: 512, width: 20, height: 8),
                MakerRect(x: .5, y: .5, width: 20.5, height: 8.5),
                MakerRect(x: 191.5, y: 511.5, width: 20.5, height: 8.5),
              ]
            : tightRects;
        for (final rect in rects) {
          final number = _decoded(adapt(rect)).numbers.single;
          final pixels = MakerProjectSceneAdapter.pixelBounds(rect);
          expect(number.align, alignment);
          expect(number.leadingZero, isFalse);
          expect(number.maxWidth, 19);
          expect(number.left, greaterThanOrEqualTo(0));
          expect(number.left + number.maxWidth, lessThanOrEqualTo(212));
          expect(number.y, greaterThanOrEqualTo(0));
          expect(number.y + number.height, lessThanOrEqualTo(520));
          expect(number.left, greaterThanOrEqualTo(pixels.x));
          expect(
            number.left + number.maxWidth,
            lessThanOrEqualTo(pixels.x + pixels.width),
          );
          expect(number.y, greaterThanOrEqualTo(pixels.y));
          expect(
            number.y + number.height,
            lessThanOrEqualTo(pixels.y + pixels.height),
          );
          if (rect.x == 192 && alignment == 'center') {
            expect(number.x, 202);
          }
        }
      },
    );

    test('multi-source $alignment groups use the same quantized bounds', () {
      final background = _solid(212, 520);
      final component = MakerComponent(
        id: 'clock',
        type: MakerComponentType.time,
        layer: 1,
        rect: const MakerRect(x: 198.5, y: 511.5, width: 13.5, height: 8.5),
        style: MakerStyle(alignment: alignment),
      );
      final scene = MakerProjectSceneAdapter.adapt(
        _project(component),
        nativeId: '123456789',
        background: background,
        preview: background,
        numberGlyphs: {'clock': List.generate(10, (_) => _solid(3, 8))},
        separators: {
          'clock': [_solid(1, 8)],
        },
      );
      final decoded = _decoded(scene);
      expect(decoded.numbers.map((n) => n.source), ['hour', 'minute']);
      expect(decoded.numbers.map((n) => n.x), [199, 206]);
      expect(decoded.numbers.map((n) => n.y), [512, 512]);
      expect(decoded.numbers.last.x + decoded.numbers.last.maxWidth, 212);
      final divider = decoded.elements.whereType<NativeSceneImage>().single;
      expect((divider.x, divider.y, divider.image.width), (205, 512, 1));
    });
  }

  test(
    'quantization never admits genuinely out-of-canvas rectangles',
    () async {
      for (final type in [
        MakerComponentType.text,
        MakerComponentType.battery,
      ]) {
        for (final rect in [
          const MakerRect(x: -.01, y: 0, width: 20, height: 20),
          const MakerRect(x: 0, y: -.01, width: 20, height: 20),
          const MakerRect(x: 192.01, y: 0, width: 20, height: 20),
          const MakerRect(x: 0, y: 500.01, width: 20, height: 20),
        ]) {
          final component = MakerComponent(
            id: 'outside',
            type: type,
            layer: 1,
            rect: rect,
            text: type == MakerComponentType.text ? 'I' : '',
            style: const MakerStyle(fontSize: 8),
          );
          await expectLater(
            MakerSceneRasterizer.rasterize(
              _project(component),
              nativeId: '123456789',
            ),
            throwsFormatException,
          );
        }
      }
    },
  );
}
