import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_renderer.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';

const _background = 0xff203040;
const _photoBackground = 0x6000ff00;
const _photoOpacity = .5;
const _labelColor = 0xa0f08020;
const _labelOpacity = .65;
const _dynamicIds = {'clock', 'date', 'battery', 'steps'};
const _staticIds = {
  'photo-red',
  'photo-blue',
  'photo-clear',
  'label-left',
  'label-center',
  'label-right',
};

MakerPreviewData _sample({
  int hour = 9,
  int minute = 9,
  int year = 2024,
  int month = 2,
  int day = 28,
  int battery = 9,
  int steps = 9,
}) => MakerPreviewData(
  hour: hour,
  minute: minute,
  year: year,
  month: month,
  day: day,
  battery: battery,
  steps: steps,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  for (final profile in [
    MakerDeviceProfiles.band10,
    MakerDeviceProfiles.band8Pro,
    MakerDeviceProfiles.band9Pro,
  ]) {
    group(profile.id, () {
      test(
        'editor, rasterizer and actual BIN agree for one complete project',
        () async {
          final photo = await _makePhoto();
          addTearDown(photo.image.dispose);
          final project = _project(profile, photo);
          final projectBefore = jsonEncode(project.toJson());
          final sourceBefore = await _pixelsFromImage(photo.image);
          // These probes establish the PNG fixture without using production
          // premultiplication, image-painting or crop helpers as the oracle.
          _expectPixel(
            sourceBefore,
            8,
            16,
            [255, 0, 0, 128],
            'PNG red stripe',
            tolerance: 1,
          );
          _expectPixel(
            sourceBefore,
            48,
            16,
            [0, 0, 0, 0],
            'PNG transparent stripe',
            tolerance: 1,
          );
          _expectPixel(
            sourceBefore,
            88,
            16,
            [0, 0, 255, 192],
            'PNG blue stripe',
            tolerance: 1,
          );

          final views = await _views(project, photo, _sample());
          for (final pixels in [views.editor, views.raster, views.binary]) {
            _expectPhotoOracles(pixels);
            _expectTextAndNumberAnchors(pixels, project);
          }
          final result = views.result;
          expect(result.binary.deviceValidated, isFalse);
          expect(
            result.binary.inspection.numbers.map((number) => number.source),
            ['hour', 'minute', 'year', 'month', 'day', 'battery', 'steps'],
          );
          for (final number in result.decodedScene.numbers) {
            expect(
              number.leadingZero,
              number.source != 'battery' && number.source != 'steps',
            );
          }
          expect(
            result.binary.sha256Hex,
            crypto.sha256.convert(result.binary.bytes).toString(),
          );
          final report = jsonDecode(
            utf8.decode(result.reportJson),
          ) as Map<String, dynamic>;
          expect(report['previewSample'], {
            'hour': 9,
            'minute': 9,
            'second': 0,
            'year': 2024,
            'month': 2,
            'day': 28,
            'battery': 9,
            'steps': 9,
          });
          expect(report['candidate']['sha256'], result.binary.sha256Hex);
          final embedded = await _decodePng(result.embeddedPreviewPng);
          _expectPixels(
            embedded,
            _Pixels.native(result.decodedScene.preview),
            'embedded PNG is the actual BIN preview',
          );
          final redrawn = await _decodePng(
            await result.renderPreview(_sample()),
          );
          _expectPixels(
            redrawn,
            views.binary,
            'same non-default preview data reproduces generated PNG',
          );
          _expectPixels(
            await _pixelsFromImage(photo.image),
            sourceBefore,
            'input PNG remains caller-owned',
          );
          expect(jsonEncode(project.toJson()), projectBefore);
          final output = Platform.environment['MAKER_RENDER_SAMPLE_DIR'];
          if (output != null) {
            final directory = Directory('$output/${profile.id}')
              ..createSync(recursive: true);
            final prefix = '${directory.path}/${result.binary.fileName}';
            File(prefix).writeAsBytesSync(result.binary.bytes);
            File('$prefix.preview.png').writeAsBytesSync(result.previewPng);
            File('$prefix.embedded.png')
                .writeAsBytesSync(result.embeddedPreviewPng);
            File('$prefix.report.json').writeAsBytesSync(result.reportJson);
            final portable = project.toJson()
              ..['embeddedAssets'] = {'photo': base64Encode(photo.png)};
            final json = utf8.encode(
              const JsonEncoder.withIndent('  ').convert(portable),
            );
            File('${directory.path}/sample.project.json')
                .writeAsBytesSync(json);
            final storage = await Directory.systemTemp.createTemp(
              'maker-sample-roundtrip-',
            );
            try {
              final repository = MakerProjectRepository(rootDirectory: storage);
              final imported = await repository.importProject(
                Uint8List.fromList(json),
              );
              final restored = (await repository.load(imported.id))!;
              expect(
                await repository.readAsset(restored, restored.assets.single.id),
                orderedEquals(photo.png),
              );
              final reopened = await renderMakerPng(
                restored,
                data: _sample(),
                images: {restored.assets.single.id: photo.image},
              );
              _expectPixels(
                await _decodePng(reopened),
                views.binary,
                'the portable sample reopens with its photo, crop, text and dynamic data',
              );
            } finally {
              await storage.delete(recursive: true);
            }
          }
        },
        timeout: const Timeout(Duration(minutes: 3)),
      );

      test(
        'each simulated source and its boundaries redraw without mutating BIN',
        () async {
          final photo = await _makePhoto();
          addTearDown(photo.image.dispose);
          final project = _project(profile, photo);
          final initial = await _views(project, photo, _sample());
          final frozen = _Frozen(initial.result);
          final cases =
              <({String name, MakerPreviewData data, Set<String> changed})>[
                (
                  name: 'hour 09 to 10',
                  data: _sample(hour: 10),
                  changed: {'clock'},
                ),
                (
                  name: 'minute 09 to 10',
                  data: _sample(minute: 10),
                  changed: {'clock'},
                ),
                (
                  name: 'year only',
                  data: _sample(year: 2099),
                  changed: {'date'},
                ),
                (
                  name: 'month only',
                  data: _sample(month: 12),
                  changed: {'date'},
                ),
                (
                  name: 'valid leap day',
                  data: _sample(day: 29),
                  changed: {'date'},
                ),
                (
                  name: 'battery 9 to 10',
                  data: _sample(battery: 10),
                  changed: {'battery'},
                ),
                (
                  name: 'steps 9 to 10',
                  data: _sample(steps: 10),
                  changed: {'steps'},
                ),
                (
                  name: 'all minima',
                  data: _sample(
                    hour: 0,
                    minute: 0,
                    year: 2000,
                    month: 1,
                    day: 1,
                    battery: 0,
                    steps: 0,
                  ),
                  changed: _dynamicIds,
                ),
                (
                  name: 'all maxima',
                  data: _sample(
                    hour: 23,
                    minute: 59,
                    year: 2099,
                    month: 12,
                    day: 31,
                    battery: 100,
                    steps: 999999,
                  ),
                  changed: _dynamicIds,
                ),
              ];
          for (final sample in cases) {
            final next = await _views(
              project,
              photo,
              sample.data,
              existing: initial.result,
            );
            for (final id in {..._staticIds, ..._dynamicIds}) {
              final same = _sameRegion(
                initial.binary,
                next.binary,
                _component(project, id).rect,
              );
              expect(
                same,
                !sample.changed.contains(id),
                reason: '${sample.name}: $id',
              );
            }
            _expectPhotoOracles(next.binary);
            _expectTextAndNumberAnchors(next.binary, project);
            frozen.expectUnchanged(initial.result);
          }
          for (final invalid in [
            _sample(hour: 24),
            _sample(battery: -1),
            _sample(steps: 1000000),
            _sample(year: 2023, month: 2, day: 29),
          ]) {
            await expectLater(
              initial.result.renderPreview(invalid),
              throwsFormatException,
            );
          }
          final restored = await _decodePng(
            await initial.result.renderPreview(_sample()),
          );
          _expectPixels(
            restored,
            initial.binary,
            'boundary previews do not leave stale simulation state',
          );
          frozen.expectUnchanged(initial.result);
          expect(
            () => initial.result.binary.bytes[0] = 0,
            throwsUnsupportedError,
          );
        },
        timeout: const Timeout(Duration(minutes: 3)),
      );

      test(
        'photo, text and numeric edits agree and leave the prior export frozen',
        () async {
          final photo = await _makePhoto();
          addTearDown(photo.image.dispose);
          final project = _project(profile, photo);
          final originalJson = jsonEncode(project.toJson());
          final originalPhoto = await _pixelsFromImage(photo.image);
          final initial = await _views(project, photo, _sample());
          final frozen = _Frozen(initial.result);
          var edited = project.updateComponent(
            _component(project, 'photo-red').copyWith(
              crop: const MakerImageCrop(zoom: 2, x: 1, y: .25),
              style: const MakerStyle(
                backgroundColor: 0xa0ff4000,
                opacity: .35,
              ),
            ),
          );
          edited = edited.updateComponent(
            _component(edited, 'label-left').copyWith(
              text: 'CHANGED',
              style: _component(
                edited,
                'label-left',
              ).style.copyWith(alignment: 'right'),
            ),
          );
          edited = edited.updateComponent(
            _component(edited, 'clock').copyWith(
              style: _component(edited, 'clock').style.copyWith(
                fontSize: 30.25,
                bold: false,
                alignment: 'right',
              ),
            ),
          );
          edited = edited.updateComponent(
            _component(edited, 'date').copyWith(format: 'dd/MM'),
          );
          edited = edited.updateComponent(
            _component(edited, 'battery').copyWith(
              style: _component(
                edited,
                'battery',
              ).style.copyWith(fontSize: 16.75, alignment: 'left'),
            ),
          );
          edited = edited.updateComponent(
            _component(edited, 'steps').copyWith(
              style: _component(
                edited,
                'steps',
              ).style.copyWith(fontSize: 21.25, alignment: 'right'),
            ),
          );
          final next = await _views(edited, photo, _sample());
          for (final id in ['photo-red', 'label-left', ..._dynamicIds]) {
            expect(
              _sameRegion(
                initial.binary,
                next.binary,
                _component(project, id).rect,
              ),
              isFalse,
              reason: 'edit must be visible in $id',
            );
          }
          for (final id in [
            'photo-blue',
            'photo-clear',
            'label-center',
            'label-right',
          ]) {
            expect(
              _sameRegion(
                initial.binary,
                next.binary,
                _component(project, id).rect,
              ),
              isTrue,
              reason: 'editing one component must not alter $id',
            );
          }
          _expectPixel(
            next.binary,
            45,
            35,
            _photoExpected(0xc00000ff, background: 0xa0ff4000, opacity: .35),
            'edited crop, background color and opacity',
          );
          _expectPixel(
            next.binary,
            152,
            35,
            _photoExpected(0xc00000ff),
            'other crop of same PNG',
          );
          expect(
            next.result.decodedScene.numbers.map((number) => number.source),
            ['hour', 'minute', 'day', 'month', 'battery', 'steps'],
          );
          frozen.expectUnchanged(initial.result);
          _expectPixels(
            await _decodePng(await initial.result.renderPreview(_sample())),
            initial.binary,
            'old decoded BIN does not borrow the edited project',
          );
          _expectPixels(
            await _pixelsFromImage(photo.image),
            originalPhoto,
            'editing never changes source image',
          );
          expect(jsonEncode(project.toJson()), originalJson);
        },
        timeout: const Timeout(Duration(minutes: 3)),
      );
    });
  }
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
      width: 96,
      height: 32,
    );
  }
}

Future<_Photo> _makePhoto() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  for (final stripe in [
    (0.0, 0x80ff0000),
    (32.0, 0x00000000),
    (64.0, 0xc00000ff),
  ]) {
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
    source = await picture.toImage(96, 32);
    final data = await source.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('Cannot encode test photograph');
    final png = Uint8List.fromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    // Pass an image decoded from genuine PNG bytes, not a raw production helper.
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

WatchfaceProject _project(MakerDeviceProfile profile, _Photo photo) {
  final width = profile.width.toDouble();
  MakerComponent label(String align, double y, int layer) => MakerComponent(
    id: 'label-$align',
    type: MakerComponentType.text,
    layer: layer,
    rect: MakerRect(x: 12.25, y: y, width: width - 24.5, height: 24.5),
    text: 'HI 10',
    style: MakerStyle(
      fontSize: 18.5,
      bold: true,
      alignment: align,
      color: _labelColor,
      opacity: _labelOpacity,
    ),
  );
  MakerComponent number(
    String id,
    MakerComponentType type,
    double y,
    double height,
    double size,
    String align,
    int layer,
    String format,
  ) => MakerComponent(
    id: id,
    type: type,
    layer: layer,
    rect: MakerRect(x: 12.25, y: y, width: width - 24.5, height: height),
    style: MakerStyle(
      fontSize: size,
      alignment: align,
      color: 0xc0e0d0ff,
      opacity: .75,
      bold: type == MakerComponentType.time,
    ),
    format: format,
  );
  return WatchfaceProject.create(
    profile: profile,
    name: 'Render consistency',
    id: 'consistency-${profile.id}',
    template: MakerTemplate.blank,
    now: DateTime.utc(2026, 11, 30),
  ).copyWith(
    updatedAt: DateTime.utc(2026, 11, 30),
    assets: [photo.asset],
    components: [
      MakerComponent(
        id: 'background',
        type: MakerComponentType.background,
        rect: MakerRect(
          x: 0,
          y: 0,
          width: width,
          height: profile.height.toDouble(),
        ),
        style: const MakerStyle(color: _background),
      ),
      const MakerComponent(
        id: 'photo-red',
        type: MakerComponentType.image,
        layer: 1,
        rect: MakerRect(x: 12.4, y: 12.6, width: 80.4, height: 48.4),
        assetId: 'photo',
        crop: MakerImageCrop(zoom: 2, x: 0, y: .25),
        style: MakerStyle(
          backgroundColor: _photoBackground,
          opacity: _photoOpacity,
        ),
      ),
      const MakerComponent(
        id: 'photo-blue',
        type: MakerComponentType.image,
        layer: 2,
        rect: MakerRect(x: 112.6, y: 12.6, width: 82.4, height: 48.4),
        assetId: 'photo',
        crop: MakerImageCrop(zoom: 2, x: 1, y: .75),
        style: MakerStyle(
          backgroundColor: _photoBackground,
          opacity: _photoOpacity,
        ),
      ),
      const MakerComponent(
        id: 'photo-clear',
        type: MakerComponentType.image,
        layer: 3,
        rect: MakerRect(x: 12.4, y: 67.6, width: 80.4, height: 48.4),
        assetId: 'photo',
        crop: MakerImageCrop(zoom: 2, x: .5, y: .5),
        style: MakerStyle(
          backgroundColor: _photoBackground,
          opacity: _photoOpacity,
        ),
      ),
      label('left', 123.75, 4),
      label('center', 151.25, 5),
      label('right', 178.75, 6),
      number(
        'clock',
        MakerComponentType.time,
        214.4,
        44.4,
        28.5,
        'left',
        7,
        'HH:mm',
      ),
      number(
        'date',
        MakerComponentType.date,
        267.6,
        32.4,
        16.25,
        'center',
        8,
        'yyyy-MM-dd',
      ),
      number(
        'battery',
        MakerComponentType.battery,
        316.4,
        36.4,
        22.25,
        'right',
        9,
        '',
      ),
      number(
        'steps',
        MakerComponentType.steps,
        367.6,
        36.4,
        19.75,
        'center',
        10,
        '',
      ),
    ],
  );
}

MakerComponent _component(WatchfaceProject project, String id) =>
    project.components.firstWhere((component) => component.id == id);

final class _Views {
  _Views(this.editor, this.raster, this.binary, this.result);
  final _Pixels editor, raster, binary;
  final MakerBinExportResult result;
}

Future<_Views> _views(
  WatchfaceProject project,
  _Photo photo,
  MakerPreviewData data, {
  MakerBinExportResult? existing,
}) async {
  final images = {'photo': photo.image};
  final editor = await _decodePng(
    await renderMakerPng(project, data: data, images: images),
  );
  final scene = await MakerSceneRasterizer.rasterize(
    project,
    nativeId: '123456789',
    images: images,
    previewData: data,
  );
  // No preview size override: compare the full canvas, not the Pro thumbnail.
  final raster = _Pixels.native(scene.preview);
  final result =
      existing ??
      await MakerBinExportService.build(
        project,
        targetId: project.profile.id,
        images: images,
        previewData: data,
      );
  final binary = await _decodePng(
    existing == null ? result.previewPng : await result.renderPreview(data),
  );
  expect(editor.width, project.profile.width);
  expect(editor.height, project.profile.height);
  _expectPixels(raster, editor, 'scene.preview vs editor PNG');
  _expectPixels(binary, editor, 'actual BIN PNG vs editor PNG');
  final direct = await NativeSceneRenderer.render(
    result.decodedScene,
    valueFor: data.sourceValue,
  );
  _expectPixels(
    _Pixels.native(direct),
    editor,
    'direct decoded-resource rendering vs editor PNG',
  );
  return _Views(editor, raster, binary, result);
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
  _expectBytes(actual.rgba, expected.rgba, reason, width: expected.width);
}

void _expectBytes(
  List<int> actual,
  List<int> expected,
  String reason, {
  int? width,
}) {
  expect(actual.length, expected.length, reason: reason);
  for (var at = 0; at < expected.length; at++) {
    if (actual[at] == expected[at]) continue;
    final location = width == null
        ? 'byte $at'
        : 'pixel (${(at ~/ 4) % width}, ${(at ~/ 4) ~/ width}), '
              'RGBA channel ${at % 4}';
    fail(
      '$reason: first mismatch at $location; '
      'expected ${expected[at]}, got ${actual[at]}',
    );
  }
}

List<int> _rgba(int argb) => [
  (argb >> 16) & 255,
  (argb >> 8) & 255,
  argb & 255,
  (argb >> 24) & 255,
];

// Independent arithmetic oracle. Each paint uses intrinsic alpha * opacity;
// background fill and photograph are two source-over operations, not group alpha.
List<int> _over(List<int> below, List<int> source, double opacity) {
  final a = source[3] / 255 * opacity, b = below[3] / 255;
  final alpha = a + b * (1 - a);
  if (alpha == 0) return [0, 0, 0, 0];
  return [
    for (var c = 0; c < 3; c++)
      ((source[c] * a + below[c] * b * (1 - a)) / alpha).round(),
    (alpha * 255).round(),
  ];
}

List<int> _photoExpected(
  int source, {
  int background = _photoBackground,
  double opacity = _photoOpacity,
}) => _over(
  _over(_rgba(_background), _rgba(background), opacity),
  _rgba(source),
  opacity,
);

void _expectPhotoOracles(_Pixels pixels) {
  _expectPixel(
    pixels,
    2,
    2,
    _rgba(_background),
    'full-canvas opaque background',
    tolerance: 0,
  );
  _expectPixel(
    pixels,
    45,
    35,
    _photoExpected(0x80ff0000),
    'red crop with intrinsic alpha and layer opacity',
  );
  _expectPixel(
    pixels,
    152,
    35,
    _photoExpected(0xc00000ff),
    'independent blue crop of the same PNG',
  );
  _expectPixel(
    pixels,
    45,
    90,
    _photoExpected(0x00000000),
    'transparent PNG reveals the photo background color',
  );
}

void _expectPixel(
  _Pixels pixels,
  int x,
  int y,
  List<int> expected,
  String reason, {
  int tolerance = 3,
}) {
  final at = (y * pixels.width + x) * 4;
  for (var c = 0; c < 4; c++) {
    expect(
      pixels.rgba[at + c],
      closeTo(expected[c], tolerance),
      reason: '$reason, channel $c',
    );
  }
}

({int left, int right, int maxRed}) _ink(_Pixels pixels, MakerRect rect) {
  var left = pixels.width, right = -1, maxRed = 0;
  final bg = _rgba(_background);
  for (
    var y = math.max(0, rect.y.floor());
    y < math.min(pixels.height, rect.bottom.ceil());
    y++
  ) {
    for (
      var x = math.max(0, rect.x.floor());
      x < math.min(pixels.width, rect.right.ceil());
      x++
    ) {
      final at = (y * pixels.width + x) * 4;
      if (!List.generate(
        3,
        (c) => (pixels.rgba[at + c] - bg[c]).abs() > 3,
      ).any((value) => value)) {
        continue;
      }
      left = math.min(left, x);
      right = math.max(right, x + 1);
      maxRed = math.max(maxRed, pixels.rgba[at]);
    }
  }
  if (right < 0) {
    fail('Expected visible text or dynamic digits inside component rectangle');
  }
  return (left: left, right: right, maxRed: maxRed);
}

void _expectTextAndNumberAnchors(_Pixels pixels, WatchfaceProject project) {
  final expectedTextRed = _over(
    _rgba(_background),
    _rgba(_labelColor),
    _labelOpacity,
  )[0];
  for (final id in [
    'label-left',
    'label-center',
    'label-right',
    ..._dynamicIds,
  ]) {
    final component = _component(project, id),
        bounds = _ink(pixels, component.rect);
    expect(
      bounds.right - bounds.left,
      lessThan(component.rect.width * .75),
      reason: '$id is glyphs, not a filled box',
    );
    switch (component.style.alignment) {
      case 'left':
        expect(
          bounds.left,
          closeTo(component.rect.x, 4),
          reason: '$id left anchor',
        );
      case 'center':
        expect(
          (bounds.left + bounds.right) / 2,
          closeTo(component.rect.x + component.rect.width / 2, 4),
          reason: '$id center anchor',
        );
      case 'right':
        expect(
          bounds.right,
          closeTo(component.rect.right, 4),
          reason: '$id right anchor',
        );
    }
    if (id.startsWith('label-')) {
      // Bold H/I has fully covered interior pixels. The bound catches alpha
      // replacement/double-premultiplication even if all render paths agree.
      expect(
        bounds.maxRed,
        closeTo(expectedTextRed, 3),
        reason: '$id intrinsic text alpha times opacity',
      );
    }
  }
}

bool _sameRegion(_Pixels a, _Pixels b, MakerRect rect) {
  expect(a.width, b.width);
  expect(a.height, b.height);
  for (
    var y = math.max(0, rect.y.floor());
    y < math.min(a.height, rect.bottom.ceil());
    y++
  ) {
    for (
      var x = math.max(0, rect.x.floor());
      x < math.min(a.width, rect.right.ceil());
      x++
    ) {
      final at = (y * a.width + x) * 4;
      for (var c = 0; c < 4; c++) {
        if (a.rgba[at + c] != b.rgba[at + c]) return false;
      }
    }
  }
  return true;
}

List<String> _resourceHashes(NativeSceneInput scene) {
  final resources = <NativeRgbaImage>[scene.preview, scene.background];
  for (final element in scene.elements) {
    if (element is NativeSceneImage) resources.add(element.image);
    if (element is NativeSceneNumber) {
      resources.addAll(element.digits);
      if (element.unit != null) resources.add(element.unit!);
    }
  }
  return resources
      .map((image) => crypto.sha256.convert(image.rgba).toString())
      .toList();
}

final class _Frozen {
  _Frozen(MakerBinExportResult result)
    : bytes = Uint8List.fromList(result.binary.bytes),
      preview = Uint8List.fromList(result.previewPng),
      embedded = Uint8List.fromList(result.embeddedPreviewPng),
      report = Uint8List.fromList(result.reportJson),
      hash = result.binary.sha256Hex,
      resources = _resourceHashes(result.decodedScene);
  final Uint8List bytes, preview, embedded, report;
  final String hash;
  final List<String> resources;
  void expectUnchanged(MakerBinExportResult result) {
    _expectBytes(
      result.binary.bytes,
      bytes,
      'candidate BIN must remain byte-identical',
    );
    _expectBytes(
      result.previewPng,
      preview,
      'generated full preview must remain unchanged',
    );
    _expectBytes(
      result.embeddedPreviewPng,
      embedded,
      'embedded preview must remain unchanged',
    );
    _expectBytes(
      result.reportJson,
      report,
      'report keeps its original simulation sample',
    );
    expect(crypto.sha256.convert(result.binary.bytes).toString(), hash);
    expect(result.binary.sha256Hex, hash);
    expect(_resourceHashes(result.decodedScene), orderedEquals(resources));
  }
}
