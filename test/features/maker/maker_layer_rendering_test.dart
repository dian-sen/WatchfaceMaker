import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';

const _background = 0xff203040;
const _red = 0xffff0000;
const _blue = 0xff0000ff;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final profile in [
    MakerDeviceProfiles.band8Pro,
    MakerDeviceProfiles.band9Pro,
    MakerDeviceProfiles.band10,
  ]) {
    group(profile.id, () {
      test('copy and foreground order survive actual BIN rendering', () async {
        final photo = await _makePhoto();
        addTearDown(photo.image.dispose);
        final originalPixels = await _pixelsFromImage(photo.image);
        final original = _project(profile, photo);
        final originalJson = jsonEncode(original.toJson());
        final initial = await _views(original, photo);
        _expectOrder(original, ['background', 'red', 'blue']);
        _expectDecoded(initial.result, [
          (20, 31, 65, 40, _red),
          (41, 40, 64, 41, _blue),
        ]);
        _expectAt(initial, 60, 50, _blue, 'original overlap');
        _expectAt(initial, 35, 75, _background, 'before copy');
        final copied = original.duplicateComponent('red', newId: 'red-copy');
        final source = _component(original, 'red');
        final copy = _component(copied, 'red-copy');
        expect(copy.id, isNot(source.id));
        expect(copy.type, source.type);
        expect(copy.assetId, source.assetId);
        expect(copy.crop.toJson(), source.crop.toJson());
        expect(copy.style.toJson(), source.style.toJson());
        expect(copy.visible, source.visible);
        expect(copy.locked, source.locked);
        expect(
          copy.rect.toJson(),
          const MakerRect(
            x: 28.25,
            y: 38.75,
            width: 64.5,
            height: 40.5,
          ).toJson(),
        );
        expect(copied.assets, hasLength(1));
        expect(copied.assets.single.toJson(), photo.asset.toJson());
        _expectOrder(copied, ['background', 'red', 'red-copy', 'blue']);
        final copiedViews = await _views(copied, photo);
        _expectDecoded(copiedViews.result, [
          (20, 31, 65, 40, _red),
          (28, 39, 65, 40, _red),
          (41, 40, 64, 41, _blue),
        ]);
        _expectAt(copiedViews, 60, 50, _blue, 'copy below blue');
        _expectAt(copiedViews, 35, 75, _red, 'new copy-only area');
        final raised = copied.reorderComponent('red-copy', index: 2);
        _expectOrder(raised, ['background', 'red', 'blue', 'red-copy']);
        final raisedViews = await _views(raised, photo);
        _expectDecoded(raisedViews.result, [
          (20, 31, 65, 40, _red),
          (41, 40, 64, 41, _blue),
          (28, 39, 65, 40, _red),
        ]);
        _expectAt(raisedViews, 60, 50, _red, 'copy brought to top');
        _expectAt(raisedViews, 35, 75, _red, 'copy keeps bounds');
        final lowered = raised.reorderComponent('red-copy', index: 0);
        _expectOrder(lowered, ['background', 'red-copy', 'red', 'blue']);
        final loweredViews = await _views(lowered, photo);
        _expectDecoded(loweredViews.result, [
          (28, 39, 65, 40, _red),
          (20, 31, 65, 40, _red),
          (41, 40, 64, 41, _blue),
        ]);
        _expectAt(loweredViews, 60, 50, _blue, 'copy sent to bottom');
        _expectAt(loweredViews, 35, 75, _red, 'bottom copy still exists');
        for (final document in [copied, raised, lowered]) {
          for (final id in ['background', 'red', 'blue']) {
            _expectPayloadUnchanged(
              _component(document, id),
              _component(original, id),
            );
          }
        }
        _expectPayloadUnchanged(_component(lowered, 'red-copy'), copy);
        final withNeighbors = original.copyWith(
          components: [
            ...original.components,
            source.copyWith(id: 'hidden-neighbor', layer: 30, visible: false),
            _component(
              original,
              'blue',
            ).copyWith(id: 'locked-neighbor', layer: 40, locked: true),
          ],
        );
        final retained = withNeighbors
            .duplicateComponent('red', newId: 'neighbor-copy')
            .reorderComponent('neighbor-copy', index: 4);
        _expectOrder(retained, [
          'background',
          'red',
          'blue',
          'hidden-neighbor',
          'locked-neighbor',
          'neighbor-copy',
        ]);
        for (final id in ['hidden-neighbor', 'locked-neighbor']) {
          _expectPayloadUnchanged(
            _component(retained, id),
            _component(withNeighbors, id),
          );
        }
        expect(_component(retained, 'hidden-neighbor').visible, isFalse);
        expect(_component(retained, 'locked-neighbor').locked, isTrue);
        expect(jsonEncode(original.toJson()), originalJson);
        _expectPixels(
          await _pixelsFromImage(photo.image),
          originalPixels,
          'shared PNG unchanged',
        );
      }, timeout: const Timeout(Duration(minutes: 3)));
      test(
        'precise edge bounds and clamped copy agree across render paths',
        () async {
          final photo = await _makePhoto();
          addTearDown(photo.image.dispose);
          final original = _project(profile, photo);
          final rect = MakerRect(
            x: profile.width - 63.5,
            y: profile.height - 39.5,
            width: 63.5,
            height: 39.5,
          );
          final precise = original.updateComponent(
            _component(original, 'red').copyWith(rect: rect),
          );
          final copied = precise.duplicateComponent('red', newId: 'edge-copy');
          for (final id in ['red', 'edge-copy']) {
            expect(_component(copied, id).rect.toJson(), rect.toJson());
          }
          expect(
            _component(copied, 'edge-copy').crop.toJson(),
            _component(precise, 'red').crop.toJson(),
          );
          _expectPayloadUnchanged(
            _component(copied, 'blue'),
            _component(original, 'blue'),
          );
          _expectOrder(copied, ['background', 'red', 'edge-copy', 'blue']);
          final views = await _views(copied, photo);
          _expectDecoded(views.result, [
            (profile.width - 63, profile.height - 39, 63, 39, _red),
            (profile.width - 63, profile.height - 39, 63, 39, _red),
            (41, 40, 64, 41, _blue),
          ]);
          _expectAt(
            views,
            profile.width - 1,
            profile.height - 1,
            _red,
            'last canvas pixel',
          );
          _expectAt(
            views,
            profile.width - 64,
            profile.height - 20,
            _background,
            'left of edge sprite',
          );
          _expectAt(
            views,
            profile.width - 20,
            profile.height - 40,
            _background,
            'above edge sprite',
          );
        },
        timeout: const Timeout(Duration(minutes: 3)),
      );
    });
  }
}

WatchfaceProject _project(MakerDeviceProfile profile, _Photo photo) =>
    WatchfaceProject.create(
      profile: profile,
      name: 'Layer rendering',
      id: 'layers-${profile.id}',
      template: MakerTemplate.blank,
      now: DateTime.utc(2026, 11, 30),
    ).copyWith(
      assets: [photo.asset],
      components: [
        MakerComponent(
          id: 'background',
          type: MakerComponentType.background,
          rect: MakerRect(
            x: 0,
            y: 0,
            width: profile.width.toDouble(),
            height: profile.height.toDouble(),
          ),
          style: const MakerStyle(color: _background),
        ),
        const MakerComponent(
          id: 'red',
          type: MakerComponentType.image,
          layer: 1,
          rect: MakerRect(x: 20.25, y: 30.75, width: 64.5, height: 40.5),
          assetId: 'photo',
          crop: MakerImageCrop(zoom: 2, x: 0, y: .25),
        ),
        const MakerComponent(
          id: 'blue',
          type: MakerComponentType.image,
          layer: 2,
          rect: MakerRect(x: 40.75, y: 40.25, width: 64.5, height: 40.5),
          assetId: 'photo',
          crop: MakerImageCrop(zoom: 2, x: 1, y: .75),
        ),
      ],
    );
MakerComponent _component(WatchfaceProject p, String id) =>
    p.components.firstWhere((c) => c.id == id);
void _expectOrder(WatchfaceProject p, List<String> ids) =>
    expect(p.sortedComponents.map((c) => c.id), ids);
void _expectPayloadUnchanged(MakerComponent a, MakerComponent b) {
  expect(
    Map<String, Object?>.from(a.toJson())..remove('layer'),
    Map<String, Object?>.from(b.toJson())..remove('layer'),
  );
}

final class _Views {
  _Views(this.editor, this.raster, this.binary, this.result);
  final _Pixels editor, raster, binary;
  final MakerBinExportResult result;
}

Future<_Views> _views(WatchfaceProject p, _Photo photo) async {
  final images = {'photo': photo.image};
  final editor = await _decodePng(await renderMakerPng(p, images: images));
  final scene = await MakerSceneRasterizer.rasterize(
    p,
    nativeId: '123456789',
    images: images,
  );
  final raster = _Pixels.native(scene.preview);
  final result = await MakerBinExportService.build(
    p,
    targetId: p.profile.id,
    images: images,
  );
  final binary = await _decodePng(result.previewPng);
  expect(result.binary.deviceValidated, isFalse);
  expect(result.decodedScene.width, p.profile.width);
  expect(result.decodedScene.height, p.profile.height);
  expect(editor.width, p.profile.width);
  expect(editor.height, p.profile.height);
  _expectPixels(raster, editor, 'scene preview vs editor PNG');
  _expectPixels(binary, editor, 'actual BIN preview vs editor PNG');
  return _Views(editor, raster, binary, result);
}

void _expectDecoded(
  MakerBinExportResult result,
  List<(int, int, int, int, int)> expected,
) {
  final elements = result.decodedScene.elements;
  expect(elements, hasLength(expected.length));
  expect(result.decodedScene.numbers, isEmpty);
  for (var i = 0; i < expected.length; i++) {
    expect(elements[i], isA<NativeSceneImage>());
    final image = elements[i] as NativeSceneImage;
    final (x, y, w, h, color) = expected[i];
    expect(
      [image.x, image.y, image.image.width, image.image.height],
      [x, y, w, h],
    );
    _expectPixel(
      _Pixels.native(image.image),
      w ~/ 2,
      h ~/ 2,
      color,
      'independent crop',
    );
  }
}

void _expectAt(_Views views, int x, int y, int color, String reason) {
  for (final pixels in [views.editor, views.raster, views.binary]) {
    _expectPixel(pixels, x, y, color, reason);
  }
}

final class _Pixels {
  _Pixels(this.width, this.height, List<int> bytes)
    : rgba = Uint8List.fromList(bytes);
  factory _Pixels.native(NativeRgbaImage image) =>
      _Pixels(image.width, image.height, image.rgba);
  final int width, height;
  final Uint8List rgba;
}

Future<_Pixels> _pixelsFromImage(ui.Image image) async {
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  if (data == null) throw StateError('Cannot read test image');
  return _Pixels(
    image.width,
    image.height,
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
}

Future<_Pixels> _decodePng(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  ui.Image? image;
  try {
    image = (await codec.getNextFrame()).image;
    return await _pixelsFromImage(image);
  } finally {
    image?.dispose();
    codec.dispose();
  }
}

void _expectPixels(_Pixels actual, _Pixels expected, String reason) {
  expect(actual.width, expected.width, reason: reason);
  expect(actual.height, expected.height, reason: reason);
  expect(actual.rgba.length, expected.rgba.length, reason: reason);
  for (var i = 0; i < expected.rgba.length; i++) {
    if (actual.rgba[i] != expected.rgba[i]) {
      fail(
        '$reason: first differing RGBA byte at $i, '
        'expected ${expected.rgba[i]}, got ${actual.rgba[i]}',
      );
    }
  }
}

void _expectPixel(_Pixels pixels, int x, int y, int color, String reason) {
  final at = (y * pixels.width + x) * 4;
  expect(pixels.rgba.sublist(at, at + 4), [
    (color >> 16) & 255,
    (color >> 8) & 255,
    color & 255,
    (color >> 24) & 255,
  ], reason: reason);
}

final class _Photo {
  _Photo(this.image, this.png);
  final ui.Image image;
  final Uint8List png;
  MakerAsset get asset {
    final digest = crypto.sha256.convert(png).toString();
    return MakerAsset(
      id: 'photo',
      path: 'assets/$digest.png',
      mimeType: 'image/png',
      bytes: png.length,
      sha256: digest,
      width: 64,
      height: 32,
    );
  }
}

Future<_Photo> _makePhoto() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  for (final stripe in [(0.0, _red), (32.0, _blue)]) {
    canvas.drawRect(
      ui.Rect.fromLTWH(stripe.$1, 0, 32, 32),
      ui.Paint()
        ..color = ui.Color(stripe.$2)
        ..blendMode = ui.BlendMode.src
        ..isAntiAlias = false,
    );
  }
  final picture = recorder.endRecording();
  ui.Image? source;
  try {
    source = await picture.toImage(64, 32);
    final data = await source.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('Cannot encode test photograph');
    final png = Uint8List.fromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    final codec = await ui.instantiateImageCodec(png);
    try {
      return _Photo((await codec.getNextFrame()).image, png);
    } finally {
      codec.dispose();
    }
  } finally {
    source?.dispose();
    picture.dispose();
  }
}
