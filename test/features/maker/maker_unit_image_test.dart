import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/compiler/maker_project_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_image_plan.dart';
import 'package:oronbox/src/features/maker/presentation/maker_text_metrics.dart';

const _profiles = [
  MakerDeviceProfiles.band8Pro,
  MakerDeviceProfiles.band9Pro,
  MakerDeviceProfiles.band10,
];
const _types = [MakerComponentType.battery, MakerComponentType.steps];
const _background = 0xff203040;
const _unit = MakerUnitImage(assetId: 'unit-source', width: 7, height: 11);
const _samples = [
  MakerPreviewData(battery: 0, steps: 0),
  MakerPreviewData(battery: 7, steps: 42),
  MakerPreviewData(battery: 100, steps: 999999),
];
// Deliberately independent of NativeSources and production source/budget helpers.
const _counts = {'battery': 3, 'steps': 6};
const _codes = {'battery': (0x08, 0x41), 'steps': (0x08, 0x21)};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);
  final evidence = <_Evidence>[];
  var registered = 0, passed = 0;
  void regression(String description, FutureOr<void> Function() body) {
    registered++;
    test(description, () async {
      await body();
      passed++;
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  tearDownAll(() async {
    final output = Platform.environment['MAKER_UNIT_IMAGE_SAMPLE_DIR'];
    // A failed, filtered or skipped suite cannot publish a success manifest.
    if (output != null &&
        output.isNotEmpty &&
        passed == registered &&
        evidence.length == _profiles.length) {
      await _writeSamples(output, evidence, passed);
    }
  });

  _modelRegressions(regression);
  _decodePlanRegressions(regression);
  _renderRegressions(regression);
  _boundaryRegressions(regression);
  for (final profile in _profiles) {
    regression(
      '${profile.id}: actual candidate BIN units and independent previews',
      () async {
        final fixture = await _fixture(profile);
        try {
          evidence.add(await _verifyCandidate(fixture));
        } finally {
          fixture.dispose();
        }
      },
    );
  }
}

typedef _Register = void Function(String, FutureOr<void> Function());

Map<String, dynamic> _json(Map<String, Object?> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

MakerComponent _number(
  MakerComponentType type, {
  String id = 'number',
  MakerUnitImage? unitImage,
  String? unitText,
  bool visible = true,
}) => MakerComponent(
  id: id,
  type: type,
  rect: const MakerRect(x: 6, y: 24, width: 180, height: 40),
  layer: 1,
  visible: visible,
  unitImage: unitImage,
  unitText: unitText,
  style: const MakerStyle(fontSize: 16, alignment: 'left'),
);

WatchfaceProject _project({
  MakerComponent? component,
  MakerDeviceProfile profile = MakerDeviceProfiles.band10,
  List<MakerAsset> assets = const [],
}) {
  final p = WatchfaceProject.create(
    profile: profile,
    id: 'unit-image-project',
    name: 'Unit image regression',
    now: DateTime.utc(2026, 12, 5),
  );
  return p.copyWith(
    components: [
      p.components.first.copyWith(style: const MakerStyle(color: _background)),
      component ?? _number(MakerComponentType.battery),
    ],
    assets: assets,
  );
}

MakerAsset _asset({
  String id = 'unit-source',
  int width = 7,
  int height = 11,
  int bytes = 1,
}) {
  final hash = crypto.sha256.convert(utf8.encode(id)).toString();
  return MakerAsset(
    id: id,
    path: 'assets/$hash.png',
    mimeType: 'image/png',
    bytes: bytes,
    sha256: hash,
    width: width,
    height: height,
  );
}

void _modelRegressions(_Register regression) {
  regression(
    'legacy schema 1 and 2 omit unitImage and retain default text semantics',
    () {
      for (final schema in [1, 2]) {
        for (final type in MakerComponentType.values) {
          final c = _number(type);
          final raw = _json(c.toJson())..remove('unitImage');
          final restored = MakerComponent.fromJson(raw);
          expect(restored.unitImage, isNull);
          expect(restored.toJson(), raw);
          expect(
            restored.effectiveUnitText,
            type == MakerComponentType.battery ? '%' : '',
          );
        }
        final raw = _json(_project().toJson())..['schemaVersion'] = schema;
        final restored = WatchfaceProject.fromJson(raw);
        expect(restored.components.every((c) => c.unitImage == null), isTrue);
        expect(
          (restored.toJson()['components'] as List).every(
            (c) => !(c as Map).containsKey('unitImage'),
          ),
          isTrue,
        );
      }
    },
  );

  regression(
    'const unit image round trips its original dimensions and validates limits',
    () {
      const constant = MakerUnitImage(
        assetId: 'unit-source',
        width: 7,
        height: 11,
      );
      constant.validate();
      expect(MakerUnitImage.maxImageBytes, 1024 * 1024);
      expect(constant.toJson(), {
        'assetId': 'unit-source',
        'width': 7,
        'height': 11,
      });
      final restored = MakerUnitImage.fromJson(_json(constant.toJson()));
      expect(
        (restored.assetId, restored.width, restored.height),
        ('unit-source', 7, 11),
      );
      for (final dimensions in [(1, 1), (512, 512), (1, 512), (512, 1)]) {
        MakerUnitImage(
          assetId: 'unit-source',
          width: dimensions.$1,
          height: dimensions.$2,
        ).validate();
      }
    },
  );

  regression(
    'unit image rejects unsafe IDs and out of range source dimensions',
    () {
      for (final id in ['', '../unit', '/unit', r'..\unit']) {
        expect(
          () => MakerUnitImage(assetId: id, width: 7, height: 11).validate(),
          throwsFormatException,
        );
      }
      for (final dimensions in [
        (0, 11),
        (7, 0),
        (-1, 11),
        (7, -1),
        (513, 11),
        (7, 513),
      ]) {
        expect(
          () => MakerUnitImage(
            assetId: 'unit-source',
            width: dimensions.$1,
            height: dimensions.$2,
          ).validate(),
          throwsFormatException,
        );
      }
      for (final key in ['width', 'height']) {
        for (final value in [null, '7', 7.5, true, [], <String, Object>{}]) {
          final raw = _json(_unit.toJson())..[key] = value;
          expect(
            () => MakerUnitImage.fromJson(raw),
            throwsFormatException,
            reason: '$key=$value',
          );
        }
      }
      for (final raw in <Map<String, dynamic>>[
        {},
        {'assetId': 'unit-source'},
        {'width': 7, 'height': 11},
        {'assetId': null, 'width': 7, 'height': 11},
      ]) {
        expect(() => MakerUnitImage.fromJson(raw), throwsFormatException);
      }
    },
  );

  regression(
    'component JSON rejects explicit null and malformed unitImage objects',
    () {
      for (final bad in [
        null,
        false,
        1,
        'unit',
        [],
        <String, Object>{},
        {'assetId': 'unit-source', 'width': 7},
      ]) {
        final raw = _json(_number(MakerComponentType.battery).toJson())
          ..['unitImage'] = bad;
        expect(() => MakerComponent.fromJson(raw), throwsFormatException);
      }
    },
  );

  regression('battery and steps image modes suppress text without changing numeric budgets', () {
    for (final type in _types) {
      final c = _number(type, unitImage: _unit);
      c.validateUnitImage();
      expect(c.unitText, isNull);
      expect(c.effectiveUnitText, '');
      expect(c.hasNumberOptions, isTrue);
      final restored = MakerComponent.fromJson(_json(c.toJson()));
      expect(restored.unitImage!.toJson(), _unit.toJson());
      expect(restored.unitText, isNull);
      expect(restored.effectiveUnitText, '');
      expect(
        c.displayText(battery: 7, steps: 42),
        type == MakerComponentType.battery ? '7' : '42',
      );
      final padded = c.copyWith(leadingZero: true);
      expect(
        padded.displayText(battery: 7, steps: 42),
        type == MakerComponentType.battery ? '007' : '000042',
      );
    }
  });

  regression('image and explicit unit text conflict including hidden text and default null JSON', () {
    for (final type in _types) {
      for (final text in ['', '%', '步']) {
        final c = _number(type, unitImage: _unit, unitText: text);
        expect(c.validateUnitImage, throwsFormatException);
        final raw = _json(c.toJson());
        expect(() => MakerComponent.fromJson(raw), throwsFormatException);
        final p = _project(component: c, assets: [_asset()]);
        expect(
          () => WatchfaceProject.fromJson(_json(p.toJson())),
          throwsFormatException,
        );
      }
      final raw = _json(_number(type, unitImage: _unit).toJson())
        ..['unitText'] = null;
      expect(() => MakerComponent.fromJson(raw), throwsFormatException);
    }
  });

  regression(
    'all other component types reject image units even when hidden',
    () {
      for (final type in MakerComponentType.values.where(
        (t) => !_types.contains(t),
      )) {
        for (final visible in [true, false]) {
          final c = _number(type, unitImage: _unit, visible: visible);
          expect(
            c.validateUnitImage,
            throwsFormatException,
            reason: '${type.name} visible=$visible',
          );
          expect(
            () => MakerComponent.fromJson(_json(c.toJson())),
            throwsFormatException,
          );
          expect(
            () => WatchfaceProject.fromJson(
              _json(_project(component: c, assets: [_asset()]).toJson()),
            ),
            throwsFormatException,
          );
        }
      }
    },
  );

  regression('copy preserves image references and selecting each unit mode clears conflicts', () {
    for (final type in _types) {
      final text = _number(type, unitText: 'mAh');
      final selected = text.copyWith(unitImage: _unit, leadingZero: true);
      expect(selected.unitImage, same(_unit));
      expect(selected.unitText, isNull);
      expect(selected.effectiveUnitText, '');
      final copied = selected.copyWith(id: 'copy');
      expect(copied.unitImage, same(selected.unitImage));
      expect(copied.leadingZero, isTrue);
      expect(
        () => copied.copyWith(unitImage: _unit, unitText: ''),
        throwsFormatException,
      );
      final imageWins = text.copyWith(unitImage: _unit, clearUnitText: true);
      expect(imageWins.unitImage, same(_unit));
      expect(imageWins.unitText, isNull);
      expect(copied.copyWith(unitText: '步').unitImage, isNull);
      expect(copied.copyWith(unitText: '').unitImage, isNull);
      final restoredDefault = copied.copyWith(clearUnitText: true);
      expect(restoredDefault.unitImage, isNull);
      expect(restoredDefault.unitText, isNull);
      expect(
        restoredDefault.effectiveUnitText,
        type == MakerComponentType.battery ? '%' : '',
      );
      final cleared = copied.copyWith(clearUnitImage: true);
      expect(cleared.unitImage, isNull);
      expect(cleared.leadingZero, isTrue);
      expect(cleared.style, selected.style);
      expect(text.unitText, 'mAh');
      expect(selected.unitImage, same(_unit));
    }
  });

  regression(
    'asset references include ordinary image digits and the unit source',
    () {
      final c = _number(MakerComponentType.steps, unitImage: _unit).copyWith(
        assetId: 'ordinary',
        digitImages: MakerDigitImages(
          assetIds: List.filled(10, 'digit-source'),
          width: 3,
          height: 5,
        ),
      );
      final references = c.referencedAssetIds.toList();
      expect(references, contains('ordinary'));
      expect(references.where((id) => id == 'digit-source'), hasLength(10));
      expect(references.where((id) => id == 'unit-source'), hasLength(1));
    },
  );

  regression('unit metadata requires declared assets matching both original dimensions and bytes', () {
    _unit.validateAssets({'unit-source': _asset(bytes: 1024 * 1024)});
    for (final assets in <Map<String, MakerAsset>>[
      {},
      {'other': _asset(id: 'other')},
      {'unit-source': _asset(width: 8)},
      {'unit-source': _asset(height: 12)},
      {'unit-source': _asset(bytes: 0)},
      {'unit-source': _asset(bytes: 1024 * 1024 + 1)},
    ]) {
      expect(() => _unit.validateAssets(assets), throwsFormatException);
    }
    final valid = _project(
      component: _number(MakerComponentType.battery, unitImage: _unit),
      assets: [_asset()],
    );
    expect(
      WatchfaceProject.fromJson(_json(valid.toJson()))
          .components
          .last
          .unitImage!
          .toJson(),
      _unit.toJson(),
    );
    for (final axis in ['width', 'height', 'bytes']) {
      final raw = _json(valid.toJson());
      ((raw['assets'] as List).single as Map)[axis] = axis == 'bytes'
          ? 1024 * 1024 + 1
          : 12;
      expect(() => WatchfaceProject.fromJson(raw), throwsFormatException);
    }
    final missing = _json(valid.toJson())..['assets'] = <Object>[];
    expect(() => WatchfaceProject.fromJson(missing), throwsFormatException);
  });

  regression(
    'duplicating a component shares immutable unit metadata and source assets',
    () {
      final p = _project(
        component: _number(MakerComponentType.steps, unitImage: _unit),
        assets: [_asset()],
      );
      final copied = p.duplicateComponent('number', newId: 'duplicate');
      expect(copied.assets, p.assets);
      expect(copied.components.last.unitImage, same(_unit));
      expect(copied.components.last.unitImage!.toJson(), _unit.toJson());
      expect(p.components, hasLength(2));
      expect(copied.components, hasLength(3));
    },
  );
}

MakerDigitImages _digitTable() => MakerDigitImages(
  assetIds: [for (var i = 0; i < 10; i++) 'digit$i'],
  width: 3,
  height: 5,
);

Uint8List _sourcePng({int width = 7, int height = 11, int seed = 0}) {
  final source = image.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final red = (29 + x * 41 + seed * 19) % 256;
      final green = (61 + y * 37 + seed * 11) % 256;
      final blue = (211 + x * 17 + y * 23 + seed * 31) % 256;
      final alpha = [0, 64, 128, 192, 255][(x + y * 2 + seed) % 5];
      source.setPixelRgba(x, y, red, green, blue, alpha);
    }
  }
  return Uint8List.fromList(image.encodePng(source));
}

Future<ui.Image> _loadImage(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<NativeRgbaImage> _pixels(ui.Image value) async {
  final data = (await value.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  ))!;
  return NativeRgbaImage(
    width: value.width,
    height: value.height,
    rgba: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
}

Future<NativeRgbaImage> _decode(Uint8List bytes) async {
  final value = await _loadImage(bytes);
  try {
    return await _pixels(value);
  } finally {
    value.dispose();
  }
}

Future<ui.Image> _image(NativeRgbaImage source) async {
  final bytes = Uint8List.fromList(source.rgba);
  for (var at = 0; at < bytes.length; at += 4) {
    for (var channel = 0; channel < 3; channel++) {
      bytes[at + channel] = (bytes[at + channel] * bytes[at + 3] + 127) ~/ 255;
    }
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: source.width,
      height: source.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    codec = await descriptor.instantiateCodec();
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

Future<NativeRgbaImage> _raster(
  int width,
  int height,
  void Function(Canvas) draw,
) async {
  final recorder = ui.PictureRecorder();
  try {
    draw(Canvas(recorder));
  } catch (_) {
    recorder.endRecording().dispose();
    rethrow;
  }
  final picture = recorder.endRecording();
  ui.Image? value;
  try {
    value = await picture.toImage(width, height);
    return await _pixels(value);
  } finally {
    value?.dispose();
    picture.dispose();
  }
}

Future<NativeRgbaImage> _resize(
  NativeRgbaImage source,
  int width,
  int height,
) async {
  if (source.width == width && source.height == height) return source;
  final value = await _image(source);
  try {
    return await _raster(
      width,
      height,
      (canvas) => canvas.drawImageRect(
        value,
        Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..filterQuality = FilterQuality.high,
      ),
    );
  } finally {
    value.dispose();
  }
}

Future<Uint8List> _png(NativeRgbaImage source) async {
  final value = await _image(source);
  try {
    final bytes = (await value.toByteData(format: ui.ImageByteFormat.png))!;
    return Uint8List.fromList(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
  } finally {
    value.dispose();
  }
}

void _expectPixels(
  NativeRgbaImage actual,
  NativeRgbaImage expected,
  String label, {
  int tolerance = 2,
}) {
  expect(
    (actual.width, actual.height),
    (expected.width, expected.height),
    reason: label,
  );
  var errors = 0, maximum = 0;
  int? first;
  for (var at = 0; at < actual.rgba.length; at++) {
    final error = (actual.rgba[at] - expected.rgba[at]).abs();
    if (error > tolerance) {
      errors++;
      first ??= at;
      maximum = math.max(maximum, error);
    }
  }
  expect(
    errors,
    0,
    reason:
        '$label: first byte $first, max channel error $maximum, tolerance $tolerance',
  );
}

int _peakAlpha(NativeRgbaImage value) {
  var result = 0;
  for (var at = 3; at < value.rgba.length; at += 4) {
    result = math.max(result, value.rgba[at]);
  }
  return result;
}

String _rgbaHash(NativeRgbaImage value) =>
    crypto.sha256.convert(value.rgba).toString();

int _maxChannelError(NativeRgbaImage actual, NativeRgbaImage expected) {
  var maximum = 0;
  for (var at = 0; at < actual.rgba.length; at++) {
    maximum = math.max(maximum, (actual.rgba[at] - expected.rgba[at]).abs());
  }
  return maximum;
}

final class _Fixture {
  const _Fixture(this.project, this.images, this.bytes);
  final WatchfaceProject project;
  final Map<String, ui.Image> images;
  final Map<String, Uint8List> bytes;
  void dispose() {
    for (final value in images.values) {
      value.dispose();
    }
  }
}

Future<_Fixture> _fixture(
  MakerDeviceProfile profile, {
  MakerComponent? only,
}) async {
  final bytes = <String, Uint8List>{
    'unit-source': _sourcePng(),
    for (var i = 0; i < 10; i++)
      'digit$i': _sourcePng(width: 3, height: 5, seed: i + 1),
  };
  final assets = <MakerAsset>[
    for (final entry in bytes.entries)
      MakerAsset(
        id: entry.key,
        path: 'assets/${crypto.sha256.convert(entry.value)}.png',
        mimeType: 'image/png',
        bytes: entry.value.length,
        sha256: crypto.sha256.convert(entry.value).toString(),
        width: entry.key == 'unit-source' ? 7 : 3,
        height: entry.key == 'unit-source' ? 11 : 5,
      ),
  ];
  var project = _project(profile: profile, assets: assets);
  if (only != null) {
    project = project.copyWith(components: [project.components.first, only]);
  } else {
    final rows = <MakerComponent>[];
    var index = 0;
    for (final type in _types) {
      for (final customDigits in [false, true]) {
        for (final alignment in ['left', 'center', 'right']) {
          rows.add(
            _number(type, id: 'row$index', unitImage: _unit).copyWith(
              digitImages: customDigits ? _digitTable() : null,
              leadingZero: index.isOdd,
              layer: index + 1,
              rect: MakerRect(
                x: 4.25,
                y: 9.25 + index * 38,
                width: profile.width - 8.5,
                height: 32.5,
              ),
              style: MakerStyle(
                fontSize: 16.25,
                alignment: alignment,
                fontFamily: customDigits
                    ? 'sans'
                    : ['sans', 'serif', 'monospace'][index % 3],
                digitSpacing: index % 3,
                bold: index % 4 == 0,
                color: index.isEven ? 0x2011ff55 : 0xffdd256b,
                opacity: [1.0, .5, .01, 0.0][index % 4],
              ),
            ),
          );
          index++;
        }
      }
    }
    project = project.copyWith(components: [project.components.first, ...rows]);
  }
  final images = <String, ui.Image>{};
  try {
    for (final entry in bytes.entries) {
      images[entry.key] = await _loadImage(entry.value);
    }
  } catch (_) {
    for (final value in images.values) {
      value.dispose();
    }
    rethrow;
  }
  return _Fixture(project, images, bytes);
}

// This oracle independently measures plain TextPainters, reads the original PNG
// dimensions, and draws source pixels with Canvas. It never calls the production
// number layout, unit painter, rasterizer, adapter, or native scene renderer.
final class _Metrics {
  _Metrics(this.component) {
    if (component.digitImages == null) {
      for (var digit = 0; digit < 10; digit++) {
        painters.add(
          TextPainter(
            text: TextSpan(
              text: '$digit',
              style: TextStyle(
                fontFamily: component.style.fontFamily == 'sans'
                    ? 'MakerSans'
                    : component.style.fontFamily,
                fontSize: component.style.fontSize,
                height: 1,
                letterSpacing: 0,
                fontWeight: component.style.bold
                    ? FontWeight.w700
                    : FontWeight.w400,
                color: Color(component.style.color).withValues(
                  alpha:
                      ((component.style.color >> 24) & 255) /
                      255 *
                      component.style.opacity,
                ),
              ),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
          )..layout(),
        );
      }
      height = painters.map((p) => p.height.ceil()).reduce(math.max);
      digitWidth = painters.map((p) => p.width.ceil()).reduce(math.max);
    } else {
      height = component.style.fontSize.ceil();
      digitWidth =
          (height *
                  component.digitImages!.width /
                  component.digitImages!.height)
              .ceil();
    }
    final source = component.unitImage!;
    unitWidth = (height * source.width / source.height).ceil();
    maximumWidth =
        _counts[component.type.name]! * digitWidth +
        (_counts[component.type.name]! - 1) * component.style.digitSpacing +
        unitWidth;
  }
  final MakerComponent component;
  final painters = <TextPainter>[];
  late final int height, digitWidth, unitWidth, maximumWidth;
  int get requiredWidth =>
      component.style.alignment == 'center' && maximumWidth.isOdd
      ? maximumWidth + 1
      : maximumWidth;
  void dispose() {
    for (final painter in painters) {
      painter.dispose();
    }
  }
}

final class _ExpectedNumber {
  const _ExpectedNumber(this.component, this.x, this.y, this.digits, this.unit);
  final MakerComponent component;
  final int x, y;
  final List<NativeRgbaImage> digits;
  final NativeRgbaImage unit;
  String get source => component.type.name;
  int get count => _counts[source]!;
  int get spacing => component.style.digitSpacing;
  String get align => component.style.alignment;
  bool get padded => component.leadingZero;
}

Future<List<_ExpectedNumber>> _oracle(_Fixture fixture) async {
  final result = <_ExpectedNumber>[];
  final original = <String, ui.Image>{};
  try {
    for (final entry in fixture.bytes.entries) {
      original[entry.key] = await _loadImage(entry.value);
    }
    for (final c in fixture.project.sortedComponents.where(
      (c) => c.visible && _types.contains(c.type),
    )) {
      final metrics = _Metrics(c);
      try {
        final glyphs = <NativeRgbaImage>[];
        for (var digit = 0; digit < 10; digit++) {
          glyphs.add(
            await _raster(metrics.digitWidth, metrics.height, (canvas) {
              if (c.digitImages == null) {
                final painter = metrics.painters[digit];
                painter.paint(
                  canvas,
                  Offset((metrics.digitWidth - painter.width) / 2, 0),
                );
              } else {
                final source = original[c.digitImages!.assetIds[digit]]!;
                canvas.drawImageRect(
                  source,
                  Rect.fromLTWH(
                    0,
                    0,
                    source.width.toDouble(),
                    source.height.toDouble(),
                  ),
                  Rect.fromLTWH(
                    0,
                    0,
                    metrics.digitWidth.toDouble(),
                    metrics.height.toDouble(),
                  ),
                  Paint()
                    ..filterQuality = FilterQuality.high
                    ..color = Color.fromRGBO(255, 255, 255, c.style.opacity),
                );
              }
            }),
          );
        }
        final source = original[c.unitImage!.assetId]!;
        final unit = await _raster(
          metrics.unitWidth,
          metrics.height,
          (canvas) => canvas.drawImageRect(
            source,
            Rect.fromLTWH(
              0,
              0,
              source.width.toDouble(),
              source.height.toDouble(),
            ),
            Rect.fromLTWH(
              0,
              0,
              metrics.unitWidth.toDouble(),
              metrics.height.toDouble(),
            ),
            Paint()
              ..filterQuality = FilterQuality.high
              ..color = Color.fromRGBO(255, 255, 255, c.style.opacity),
          ),
        );
        final left = c.rect.x.round(), top = c.rect.y.round();
        final width = c.rect.right.round() - left,
            height = c.rect.bottom.round() - top;
        final halfWidth = (metrics.maximumWidth / 2).ceil();
        final x = switch (c.style.alignment) {
          'right' => left + width,
          'center' =>
            (left + width / 2)
                .round()
                .clamp(left + halfWidth, left + width - halfWidth)
                .toInt(),
          _ => left,
        };
        result.add(
          _ExpectedNumber(
            c,
            x,
            top + ((height - metrics.height) / 2).round(),
            glyphs,
            unit,
          ),
        );
      } finally {
        metrics.dispose();
      }
    }
    return result;
  } finally {
    for (final value in original.values) {
      value.dispose();
    }
  }
}

String _digits(_ExpectedNumber n, MakerPreviewData data) {
  final value = n.source == 'battery' ? data.battery : data.steps;
  return n.padded ? '$value'.padLeft(n.count, '0') : '$value';
}

Future<NativeRgbaImage> _compose(
  WatchfaceProject project,
  List<_ExpectedNumber> oracle,
  MakerPreviewData data,
) async {
  final sprites = <({double x, double y, NativeRgbaImage pixels})>[];
  for (final n in oracle) {
    final value = _digits(n, data);
    final width =
        value.length * n.digits.first.width +
        (value.length - 1) * n.spacing +
        n.unit.width;
    var x = switch (n.align) {
      'right' => n.x - width.toDouble(),
      'center' => n.x - width / 2,
      _ => n.x.toDouble(),
    };
    for (var i = 0; i < value.length; i++) {
      sprites.add((
        x: x,
        y: n.y.toDouble(),
        pixels: n.digits[value.codeUnitAt(i) - 48],
      ));
      x += n.digits.first.width;
      if (i < value.length - 1) x += n.spacing;
    }
    sprites.add((x: x, y: n.y.toDouble(), pixels: n.unit));
  }
  final images = <ui.Image>[];
  try {
    for (final sprite in sprites) {
      images.add(await _image(sprite.pixels));
    }
    return await _raster(project.profile.width, project.profile.height, (
      canvas,
    ) {
      canvas.drawColor(const Color(_background), BlendMode.src);
      for (var i = 0; i < sprites.length; i++) {
        canvas.drawImage(
          images[i],
          Offset(sprites[i].x, sprites[i].y),
          Paint(),
        );
      }
    });
  } finally {
    for (final value in images) {
      value.dispose();
    }
  }
}

void _decodePlanRegressions(_Register regression) {
  WatchfaceProject many(int count, {bool shared = false}) {
    final assets = <MakerAsset>[
      for (var i = 0; i < (shared ? 1 : count); i++)
        _asset(id: 'unit$i', width: 512, height: 512),
    ];
    final p = _project(assets: assets);
    return p.copyWith(
      components: [
        p.components.first,
        for (var i = 0; i < count; i++)
          _number(
            MakerComponentType.battery,
            id: 'number$i',
            unitImage: MakerUnitImage(
              assetId: 'unit${shared ? 0 : i}',
              width: 512,
              height: 512,
            ),
          ),
      ],
    );
  }

  regression(
    'unit-source decoding respects the 8M boundary before allocation',
    () {
      expect(MakerImagePlans.maxDecodedPixels, 8000000);
      final plans = MakerImagePlans.forProject(many(30));
      expect(plans, hasLength(30));
      expect(
        plans.fold<int>(0, (total, p) => total + p.width * p.height),
        7864320,
      );
      expect(plans.every((p) => p.width == 512 && p.height == 512), isTrue);
      expect(() => MakerImagePlans.forProject(many(31)), throwsFormatException);
    },
  );

  regression(
    'shared unit sources decode once and hidden units do not allocate',
    () {
      final shared = many(31, shared: true);
      final plans = MakerImagePlans.forProject(shared);
      expect(plans, hasLength(1));
      expect(plans.single.width * plans.single.height, 262144);
      final hidden = shared.copyWith(
        components: [
          ...shared.components,
          _number(
            MakerComponentType.steps,
            id: 'hidden',
            visible: false,
            unitImage: const MakerUnitImage(
              assetId: 'missing-hidden',
              width: 512,
              height: 512,
            ),
          ),
        ],
      );
      expect(MakerImagePlans.visibleAssetIds(hidden), {'unit0'});
      expect(MakerImagePlans.forProject(hidden), hasLength(1));
    },
  );

  regression(
    'one photo, digit-table and unit source retains maximum original demand',
    () {
      final p = _project(assets: [_asset()]);
      final mixed = p.copyWith(
        components: [
          p.components.first,
          MakerComponent(
            id: 'photo',
            type: MakerComponentType.image,
            layer: 1,
            rect: const MakerRect(x: 0, y: 0, width: 1, height: 1),
            assetId: 'unit-source',
          ),
          _number(MakerComponentType.steps, unitImage: _unit).copyWith(
            digitImages: MakerDigitImages(
              assetIds: List.filled(10, 'unit-source'),
              width: 7,
              height: 11,
            ),
          ),
        ],
      );
      final plans = MakerImagePlans.forProject(mixed);
      expect(plans, hasLength(1));
      expect(
        (plans.single.asset.id, plans.single.width, plans.single.height),
        ('unit-source', 7, 11),
      );
      for (final assets in <List<MakerAsset>>[
        [],
        [_asset(width: 8)],
        [_asset(bytes: 1024 * 1024 + 1)],
      ]) {
        expect(
          () => MakerImagePlans.forProject(mixed.copyWith(assets: assets)),
          throwsFormatException,
        );
      }
    },
  );
}

Future<NativeRgbaImage> _directFallback(
  _Fixture fixture,
  MakerPreviewData data, {
  bool omitUnit = false,
}) async {
  final originals = <String, ui.Image>{};
  final metrics = <_Metrics>[];
  try {
    for (final entry in fixture.bytes.entries) {
      originals[entry.key] = await _loadImage(entry.value);
    }
    final components = fixture.project.sortedComponents
        .where((c) => c.visible && _types.contains(c.type))
        .toList();
    for (final c in components) {
      metrics.add(_Metrics(c));
    }
    return await _raster(
      fixture.project.profile.width,
      fixture.project.profile.height,
      (canvas) {
        canvas.drawColor(const Color(_background), BlendMode.src);
        for (var at = 0; at < components.length; at++) {
          final c = components[at], m = metrics[at];
          final left = c.rect.x.round(), top = c.rect.y.round();
          final width = c.rect.right.round() - left,
              height = c.rect.bottom.round() - top;
          final value = c.type == MakerComponentType.battery
              ? data.battery
              : data.steps;
          final text = c.leadingZero
              ? '$value'.padLeft(_counts[c.type.name]!, '0')
              : '$value';
          final actualWidth =
              text.length * m.digitWidth +
              (text.length - 1) * c.style.digitSpacing +
              m.unitWidth;
          final halfWidth = (m.maximumWidth / 2).ceil();
          final anchor = (left + width / 2).round().clamp(
            left + halfWidth,
            left + width - halfWidth,
          );
          var x = switch (c.style.alignment) {
            'right' => left + width - actualWidth.toDouble(),
            'center' => anchor - actualWidth / 2,
            _ => left.toDouble(),
          };
          final y = top + ((height - m.height) / 2).round();
          canvas.save();
          canvas.clipRect(
            Rect.fromLTWH(c.rect.x, c.rect.y, c.rect.width, c.rect.height),
          );
          for (var i = 0; i < text.length; i++) {
            final digit = text.codeUnitAt(i) - 48;
            if (c.digitImages == null) {
              final painter = m.painters[digit];
              painter.paint(
                canvas,
                Offset(x + (m.digitWidth - painter.width) / 2, y.toDouble()),
              );
            } else {
              final source = originals[c.digitImages!.assetIds[digit]]!;
              canvas.drawImageRect(
                source,
                Rect.fromLTWH(
                  0,
                  0,
                  source.width.toDouble(),
                  source.height.toDouble(),
                ),
                Rect.fromLTWH(
                  x,
                  y.toDouble(),
                  m.digitWidth.toDouble(),
                  m.height.toDouble(),
                ),
                Paint()
                  ..filterQuality = FilterQuality.high
                  ..color = Color.fromRGBO(255, 255, 255, c.style.opacity),
              );
            }
            x += m.digitWidth;
            if (i < text.length - 1) x += c.style.digitSpacing;
          }
          if (!omitUnit) {
            final source = originals[c.unitImage!.assetId]!;
            canvas.drawImageRect(
              source,
              Rect.fromLTWH(
                0,
                0,
                source.width.toDouble(),
                source.height.toDouble(),
              ),
              Rect.fromLTWH(
                x,
                y.toDouble(),
                m.unitWidth.toDouble(),
                m.height.toDouble(),
              ),
              Paint()
                ..filterQuality = FilterQuality.high
                ..color = Color.fromRGBO(255, 255, 255, c.style.opacity),
            );
          }
          canvas.restore();
        }
      },
    );
  } finally {
    for (final m in metrics) {
      m.dispose();
    }
    for (final original in originals.values) {
      original.dispose();
    }
  }
}

Future<NativeSceneInput> _rasterScene(
  _Fixture fixture, {
  Map<String, ui.Image>? images,
}) => MakerSceneRasterizer.rasterize(
  fixture.project,
  nativeId: '123456789',
  images: images ?? fixture.images,
  previewData: _samples[1],
);

void _renderRegressions(_Register regression) {
  regression(
    'unit dimensions, original RGB and alpha are independent of text color',
    () async {
      for (final type in _types) {
        for (final custom in [false, true]) {
          for (final opacity in [0.0, .01, .5, 1.0]) {
            for (final color in [0x00112233, 0xffff00cc]) {
              final component = _number(type, unitImage: _unit).copyWith(
                digitImages: custom ? _digitTable() : null,
                style: MakerStyle(
                  fontSize: 21.25,
                  color: color,
                  opacity: opacity,
                  digitSpacing: 2,
                  alignment: 'left',
                ),
              );
              final fixture = await _fixture(
                MakerDeviceProfiles.band10,
                only: component,
              );
              final metrics = _Metrics(component);
              final layout = MakerTextMetrics.numberLayout(
                component,
                color: Color(color)
                    .withValues(alpha: ((color >> 24) & 255) / 255 * opacity),
              )!;
              try {
                expect(
                  (
                    layout.height,
                    layout.digitWidth,
                    layout.markerWidth,
                    layout.width,
                  ),
                  (
                    metrics.height,
                    metrics.digitWidth,
                    metrics.unitWidth,
                    metrics.maximumWidth,
                  ),
                );
                expect(
                  layout.marker,
                  isNull,
                  reason: 'image mode suppresses the battery default percent',
                );
                final actual = await _raster(
                  metrics.unitWidth,
                  metrics.height,
                  (canvas) => layout.paintMarker(
                    canvas,
                    component,
                    images: fixture.images,
                  ),
                );
                final expected = (await _oracle(fixture)).single.unit;
                _expectPixels(
                  actual,
                  expected,
                  '${type.name} custom=$custom opacity=$opacity color=$color',
                );
                if (opacity == 0) expect(_peakAlpha(actual), 0);
                if (opacity == 1) {
                  expect(_peakAlpha(actual), greaterThan(0));
                  expect(
                    {
                      for (var p = 0; p < actual.rgba.length; p += 4)
                        if (actual.rgba[p + 3] > 32)
                          (
                            actual.rgba[p],
                            actual.rgba[p + 1],
                            actual.rgba[p + 2],
                          ),
                    }.length,
                    greaterThan(3),
                  );
                }
              } finally {
                layout.dispose();
                metrics.dispose();
                fixture.dispose();
              }
            }
          }
        }
      }
    },
  );

  regression('fractional editor frames match direct original-source fallback for all alignments', () async {
    final fixture = await _fixture(MakerDeviceProfiles.band10);
    try {
      for (final data in _samples) {
        final painter = MakerCanvasPainter(
          document: fixture.project,
          data: data,
          images: fixture.images,
        );
        final actual = await _raster(
          fixture.project.profile.width,
          fixture.project.profile.height,
          (canvas) => painter.paint(
            canvas,
            Size(
              fixture.project.profile.width.toDouble(),
              fixture.project.profile.height.toDouble(),
            ),
          ),
        );
        _expectPixels(
          actual,
          await _directFallback(fixture, data),
          'fractional editing fallback ${data.battery}/${data.steps}',
        );
      }
      final missing = <String, ui.Image>{...fixture.images}
        ..remove('unit-source');
      final painter = MakerCanvasPainter(
        document: fixture.project,
        data: _samples[1],
        images: missing,
      );
      final actual = await _raster(
        fixture.project.profile.width,
        fixture.project.profile.height,
        (canvas) => painter.paint(
          canvas,
          Size(
            fixture.project.profile.width.toDouble(),
            fixture.project.profile.height.toDouble(),
          ),
        ),
      );
      _expectPixels(
        actual,
        await _directFallback(fixture, _samples[1], omitUnit: true),
        'missing editor image remains empty without resurrecting percent text',
      );
    } finally {
      fixture.dispose();
    }
  });

  regression('candidate rasterization rejects missing and downsampled original unit images', () async {
    final fixture = await _fixture(MakerDeviceProfiles.band10);
    ui.Image? resized;
    try {
      final missing = <String, ui.Image>{...fixture.images}
        ..remove('unit-source');
      await expectLater(
        _rasterScene(fixture, images: missing),
        throwsFormatException,
      );
      resized = await _loadImage(_sourcePng(width: 6, height: 11));
      await expectLater(
        _rasterScene(
          fixture,
          images: {...fixture.images, 'unit-source': resized},
        ),
        throwsFormatException,
      );
      expect(
        fixture.images['unit-source']!.width,
        7,
        reason: 'failed export does not dispose borrowed images',
      );
    } finally {
      resized?.dispose();
      fixture.dispose();
    }
  });

  regression(
    'unit-cell width participates in centered worst-case candidate fit',
    () async {
      for (final type in _types) {
        final base = _number(type, unitImage: _unit).copyWith(
          digitImages: _digitTable(),
          style: const MakerStyle(
            fontSize: 17,
            digitSpacing: 2,
            alignment: 'center',
            opacity: 0,
          ),
        );
        final metrics = _Metrics(base);
        try {
          final good = base.copyWith(
            rect: MakerRect(
              x: 4.25,
              y: 24.25,
              width: metrics.requiredWidth.toDouble(),
              height: 32.5,
            ),
          );
          final fixture = await _fixture(
            MakerDeviceProfiles.band10,
            only: good,
          );
          try {
            final scene = await _rasterScene(fixture);
            expect(scene.numbers.single.maxWidth, metrics.maximumWidth);
            final bad = good.copyWith(
              rect: MakerRect(
                x: 4.25,
                y: 24.25,
                width: metrics.requiredWidth - 1.0,
                height: 32.5,
              ),
            );
            await expectLater(
              MakerSceneRasterizer.rasterize(
                fixture.project.copyWith(
                  components: [fixture.project.components.first, bad],
                ),
                nativeId: '234567891',
                images: fixture.images,
              ),
              throwsFormatException,
            );
          } finally {
            fixture.dispose();
          }
        } finally {
          metrics.dispose();
        }
      }
    },
  );
}

void _boundaryRegressions(_Register regression) {
  regression(
    'image units do not promote diagnostic or disabled candidate targets',
    () async {
      expect(
        MakerBinTarget.all
            .where((target) => target.canExport)
            .map((target) => target.id)
            .toSet(),
        {'band8pro', 'band9pro', 'band10'},
      );
      for (final profile in [
        MakerDeviceProfiles.band8,
        MakerDeviceProfiles.band9,
        MakerDeviceProfiles.band11,
      ]) {
        final fixture = await _fixture(profile);
        try {
          final target = MakerBinTarget.byId(profile.id);
          final before = fixture.project.toJson();
          await expectLater(
            MakerBinExportService.build(
              fixture.project,
              targetId: profile.id,
              images: const {},
            ),
            throwsA(
              isA<FormatException>().having(
                (error) => error.message,
                'disabled target reason',
                target.limitation,
              ),
            ),
          );
          expect(fixture.project.toJson(), before);
          expect(fixture.images['unit-source']!.width, 7);
        } finally {
          fixture.dispose();
        }
      }
    },
  );

  regression('basic IR rejects image units instead of silently baking or dropping them', () {
    final validBattery = _project(
      component: _number(MakerComponentType.battery, unitImage: _unit),
      assets: [_asset()],
    );
    expect(
      () => MakerProjectRasterizer.validate(validBattery),
      throwsFormatException,
    );
    // A directly constructed malformed time cannot bypass the dedicated guard.
    final malformedTime = _project(
      component: _number(MakerComponentType.time, unitImage: _unit),
      assets: [_asset()],
    );
    expect(
      () => MakerProjectRasterizer.validate(malformedTime),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'explicit image-unit guard',
          contains('基础 IR 不支持图片单位'),
        ),
      ),
    );
  });

  regression('shared source budget is distinct from repeated unit sprite and native scene budgets', () async {
    final sourceBytes = <String, Uint8List>{
      'tall-digits': _sourcePng(width: 19, height: 30),
      'tall-unit': _sourcePng(width: 9, height: 10),
    };
    final assets = <MakerAsset>[
      for (final entry in sourceBytes.entries)
        MakerAsset(
          id: entry.key,
          path: 'assets/${crypto.sha256.convert(entry.value)}.png',
          mimeType: 'image/png',
          bytes: entry.value.length,
          sha256: crypto.sha256.convert(entry.value).toString(),
          width: entry.key == 'tall-digits' ? 19 : 9,
          height: entry.key == 'tall-digits' ? 30 : 10,
        ),
    ];
    final images = <String, ui.Image>{};
    try {
      for (final entry in sourceBytes.entries) {
        images[entry.key] = await _loadImage(entry.value);
      }
      final initial = _project(
        assets: assets,
        profile: MakerDeviceProfiles.band8Pro,
      );
      WatchfaceProject repeated(int count, {bool units = true}) =>
          initial.copyWith(
            components: [
              initial.components.first,
              for (var i = 0; i < count; i++)
                _number(
                  MakerComponentType.battery,
                  id: 'budget$i',
                  unitImage: units
                      ? const MakerUnitImage(
                          assetId: 'tall-unit',
                          width: 9,
                          height: 10,
                        )
                      : null,
                  unitText: units ? null : '',
                ).copyWith(
                  layer: i + 1,
                  rect: const MakerRect(x: 0, y: 0, width: 336, height: 480),
                  digitImages: MakerDigitImages(
                    assetIds: List.filled(10, 'tall-digits'),
                    width: 19,
                    height: 30,
                  ),
                  style: const MakerStyle(
                    fontSize: 120,
                    alignment: 'left',
                    opacity: 0,
                  ),
                ),
            ],
          );
      final demand = MakerImagePlans.forProject(repeated(19));
      expect(demand, hasLength(2));
      expect(
        demand.fold<int>(0, (total, plan) => total + plan.width * plan.height),
        660,
      );
      final allowed = await MakerSceneRasterizer.rasterize(
        repeated(17),
        nativeId: '345678912',
        images: images,
      );
      expect(allowed.numbers, hasLength(17));
      expect(
        allowed.numbers.every(
          (number) => number.unit!.width == 108 && number.unit!.height == 120,
        ),
        isTrue,
      );
      // Independent format arithmetic: two 336x480 RGBA canvases,
      // 17 groups of ten 76x120 digits plus one 108x120 unit,
      // 328 fixed definition bytes and 124 definition bytes per group.
      const sceneLimit = 8 * 1024 * 1024;
      const canvasBytes = 336 * 480 * 4;
      const digitBytes = 10 * 76 * 120 * 4;
      const unitBytes = 108 * 120 * 4;
      const groupBytes = digitBytes + unitBytes;
      int sceneBytes(int count) =>
          328 + 2 * canvasBytes + count * (124 + groupBytes);
      expect(allowed.encodedLength, sceneBytes(17));
      expect(sceneBytes(17), lessThanOrEqualTo(sceneLimit));
      expect(sceneBytes(18), greaterThan(sceneLimit));
      expect(canvasBytes + 18 * groupBytes, lessThanOrEqualTo(sceneLimit));
      // 18 copies pass raster allocation but fail encoded scene size.
      await expectLater(
        MakerSceneRasterizer.rasterize(
          repeated(18),
          nativeId: '456789123',
          images: images,
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'native scene budget',
            contains('Scene exceeds 8MiB budget'),
          ),
        ),
      );
      // 19 unit sprites count per component, despite only 660 source pixels.
      expect(canvasBytes + 19 * groupBytes, greaterThan(sceneLimit));
      await expectLater(
        MakerSceneRasterizer.rasterize(
          repeated(19),
          nativeId: '567891234',
          images: images,
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'raster allocation budget',
            contains('光栅资源超过8MiB预算'),
          ),
        ),
      );
      final withoutUnits = await MakerSceneRasterizer.rasterize(
        repeated(19, units: false),
        nativeId: '678912345',
        images: images,
      );
      expect(withoutUnits.numbers, hasLength(19));
      expect(
        withoutUnits.numbers.every((number) => number.unit == null),
        isTrue,
      );
      expect(
        images['tall-unit']!.height,
        10,
        reason: 'budget rejection must not dispose borrowed source images',
      );
    } finally {
      for (final source in images.values) {
        source.dispose();
      }
    }
  });
}

void _expectScene(
  NativeSceneInput scene,
  WatchfaceProject project,
  List<_ExpectedNumber> oracle,
) {
  expect(
    (scene.width, scene.height),
    (project.profile.width, project.profile.height),
  );
  expect(scene.elements, hasLength(oracle.length));
  expect(scene.numbers, hasLength(oracle.length));
  for (var i = 0; i < oracle.length; i++) {
    final n = scene.numbers[i], e = oracle[i];
    expect(scene.elements[i], isA<NativeSceneNumber>());
    expect(
      (n.source, n.count, n.x, n.y, n.align, n.leadingZero, n.spacing),
      (e.source, e.count, e.x, e.y, e.align, e.padded, e.spacing),
      reason: 'actual BIN group $i: numeric source, geometry and options',
    );
    expect(n.digits, hasLength(10));
    for (var digit = 0; digit < 10; digit++) {
      _expectPixels(
        n.digits[digit],
        e.digits[digit],
        'actual BIN group $i digit $digit',
      );
    }
    expect(n.unit, isNotNull);
    _expectPixels(n.unit!, e.unit, 'actual BIN group $i unit');
    expect(n.unit!.height, n.digits.first.height);
  }
}

void _expectRawProperties(Uint8List bytes, List<_ExpectedNumber> numbers) {
  final data = ByteData.sublistView(bytes);
  final count = data.getUint32(0xe8, Endian.little),
      table = data.getUint32(0xec, Endian.little);
  expect(count, numbers.length);
  final singleTable = data.getUint32(0xc4, Endian.little);
  expect(data.getUint32(0xc0, Endian.little), 1 + numbers.length);
  for (var i = 0; i < numbers.length; i++) {
    final n = numbers[i],
        at = data.getUint32(table + i * 16 + 8, Endian.little);
    final code = _codes[n.source]!;
    expect(
      (bytes[at], bytes[at + 1], bytes[at + 2]),
      (code.$1, code.$2, n.count),
    );
    final alignment = n.align == 'right'
        ? 0
        : n.align == 'left'
        ? 1
        : 2;
    expect(bytes[at + 3], 0x10 | (n.padded ? 4 : 0) | alignment);
    expect(bytes[at + 13], n.spacing);
    final reference =
        bytes[at + 16] | bytes[at + 17] << 8 | bytes[at + 18] << 16;
    expect(
      (reference, bytes[at + 19]),
      (i + 1, 2),
      reason: 'unit image is a real single-resource reference after background',
    );
    final offset = data.getUint32(
      singleTable + reference * 16 + 8,
      Endian.little,
    );
    expect(
      (
        data.getUint16(offset + 4, Endian.little),
        data.getUint16(offset + 6, Endian.little),
      ),
      (n.unit.width, n.unit.height),
    );
  }
}

Future<T> _withRepository<T>(
  Future<T> Function(MakerProjectRepository, Directory) body,
) async {
  final root = await Directory.systemTemp.createTemp('maker-unit-images-');
  try {
    return await body(MakerProjectRepository(rootDirectory: root), root);
  } finally {
    await root.delete(recursive: true);
  }
}

Future<({Uint8List json, Uint8List zip})> _portableBundles(
  _Fixture fixture,
) async {
  late Uint8List jsonBytes, zipBytes;
  final project = fixture.project;
  await _withRepository((repository, root) async {
    for (final asset in project.assets) {
      final file = File('${root.path}/${project.id}/${asset.path}');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(fixture.bytes[asset.id]!, flush: true);
    }
    await repository.save(project);
    expect((await repository.load(project.id))!.toJson(), project.toJson());
    jsonBytes = await repository.exportProjectJson(project);
    zipBytes = await repository.exportProject(project);
  });
  for (final entry in {
    'embedded JSON': jsonBytes,
    'wfproject ZIP': zipBytes,
  }.entries) {
    await _withRepository((repository, root) async {
      final restored = await repository.importProject(entry.value);
      expect(restored.id, isNot(project.id), reason: entry.key);
      expect(
        restored
            .copyWith(id: project.id, updatedAt: project.updatedAt)
            .toJson(),
        project.toJson(),
        reason:
            '${entry.key} preserves all unit metadata, digit slots and number options',
      );
      expect((await repository.load(restored.id))!.toJson(), restored.toJson());
      for (final asset in restored.assets) {
        final bytes = await repository.readAsset(restored, asset.id);
        expect(
          bytes,
          fixture.bytes[asset.id],
          reason: '${entry.key} original asset ${asset.id}',
        );
        expect(crypto.sha256.convert(bytes!).toString(), asset.sha256);
      }
      for (final component in project.components.where(
        (c) => c.unitImage != null,
      )) {
        expect(
          restored.components
              .singleWhere((c) => c.id == component.id)
              .unitImage!
              .toJson(),
          component.unitImage!.toJson(),
        );
      }
    });
  }
  return (json: jsonBytes, zip: zipBytes);
}

final class _Evidence {
  const _Evidence(
    this.project,
    this.result,
    this.full,
    this.embedded,
    this.samples,
    this.oracles,
    this.oracle,
    this.sourceBytes,
    this.portableJson,
    this.portableZip,
  );
  final WatchfaceProject project;
  final MakerBinExportResult result;
  final NativeRgbaImage full, embedded;
  final List<NativeRgbaImage> samples, oracles;
  final List<_ExpectedNumber> oracle;
  final Map<String, Uint8List> sourceBytes;
  final Uint8List portableJson, portableZip;
}

Future<_Evidence> _verifyCandidate(_Fixture fixture) async {
  final project = fixture.project, oracle = await _oracle(fixture);
  final result = await MakerBinExportService.build(
    project,
    targetId: project.profile.id,
    images: fixture.images,
    previewData: _samples[1],
  );
  final bytes = Uint8List.fromList(result.binary.bytes);
  // Re-read the emitted bytes, with independently measured source-pixel expectations.
  final readback = const MakerBinCompiler().inspect(
    bytes,
    targetId: project.profile.id,
  );
  final scene = readback.decodedScene;
  _expectScene(scene, project, oracle);
  _expectRawProperties(bytes, oracle);
  expect(result.binary.deviceValidated, isFalse);
  expect(readback.deviceValidated, isFalse);
  expect(crypto.sha256.convert(bytes).toString(), result.binary.sha256Hex);
  final report =
      jsonDecode(utf8.decode(result.reportJson)) as Map<String, dynamic>;
  expect(report['candidateOnly'], isTrue);
  expect(report['deviceValidated'], isFalse);
  expect((report['target'] as Map)['id'], project.profile.id);
  final samples = <NativeRgbaImage>[], independent = <NativeRgbaImage>[];
  for (var i = 0; i < _samples.length; i++) {
    final expected = await _compose(project, oracle, _samples[i]);
    final actual = await _decode(await result.renderPreview(_samples[i]));
    _expectPixels(
      actual,
      expected,
      '${project.profile.id} sample $i dynamic actual-BIN readback',
    );
    samples.add(actual);
    independent.add(expected);
  }
  final full = await _decode(result.previewPng);
  _expectPixels(full, independent[1], '${project.profile.id} full preview PNG');
  final expectedEmbedded = await _resize(
    independent[1],
    project.profile.width == 212 ? 212 : 230,
    project.profile.width == 212 ? 520 : 328,
  );
  _expectPixels(
    scene.preview,
    expectedEmbedded,
    '${project.profile.id} actual-BIN embedded preview',
  );
  final embedded = await _decode(result.embeddedPreviewPng);
  _expectPixels(
    embedded,
    expectedEmbedded,
    '${project.profile.id} embedded preview PNG',
  );
  // A visible custom table retains all ten asymmetric source images in slot order.
  final customIndex = oracle.indexWhere(
    (n) => n.component.digitImages != null && n.component.style.opacity > .1,
  );
  expect(customIndex, greaterThanOrEqualTo(0));
  expect(
    scene.numbers[customIndex].digits.map(_rgbaHash).toSet(),
    hasLength(10),
  );
  final portable = await _portableBundles(fixture);
  return _Evidence(
    project,
    result,
    full,
    embedded,
    samples,
    independent,
    oracle,
    <String, Uint8List>{...fixture.bytes},
    portable.json,
    portable.zip,
  );
}

Future<void> _writeSamples(
  String output,
  List<_Evidence> evidence,
  int passed,
) async {
  final pubspec = await File('pubspec.yaml').readAsString();
  final version = RegExp(
    r'^version:[ ]*([^ \r\n]+)',
    multiLine: true,
  ).firstMatch(pubspec)?.group(1);
  expect(
    version,
    isNotNull,
    reason: 'samples must record the actual current application version',
  );
  final utc = DateTime.now().toUtc();
  final stamp = utc.toIso8601String().replaceAll(RegExp('[^0-9TZ]'), '');
  final root = Directory(output);
  await root.create(recursive: true);
  final destination = await root.createTemp('unit-images-$stamp-');
  final targets = <Map<String, Object?>>[];
  for (final item in evidence) {
    final profile = item.project.profile;
    final folder = Directory('${destination.path}/${profile.id}');
    await folder.create();
    final files = <String, Uint8List>{
      'candidate.bin': Uint8List.fromList(item.result.binary.bytes),
      'preview-full.png': item.result.previewPng,
      'preview-embedded.png': item.result.embeddedPreviewPng,
      'candidate-report.json': item.result.reportJson,
      'project.json': Uint8List.fromList(
        utf8.encode(jsonEncode(item.project.toJson())),
      ),
      'portable-project.json': item.portableJson,
      'portable-project.wfproject': item.portableZip,
      'original-unit.png': item.sourceBytes['unit-source']!,
      for (final asset in item.project.assets)
        asset.path: item.sourceBytes[asset.id]!,
    };
    for (var i = 0; i < item.samples.length; i++) {
      files['sample-$i-readback.png'] = await _png(item.samples[i]);
      files['sample-$i-independent.png'] = await _png(item.oracles[i]);
    }
    final decoded = const MakerBinCompiler()
        .inspect(
          Uint8List.fromList(item.result.binary.bytes),
          targetId: profile.id,
        )
        .decodedScene;
    final groups = <Map<String, Object?>>[];
    final csv = StringBuffer(
      'group,component,source,code,count,x,y,alignment,leadingZero,digitSpacing,resource,width,height,rgbaSha256,expectedRgbaSha256,peakAlpha\n',
    );
    for (var group = 0; group < decoded.numbers.length; group++) {
      final n = decoded.numbers[group], expected = item.oracle[group];
      final code = _codes[n.source]!;
      final codeText =
          '${code.$1.toRadixString(16).padLeft(2, '0')}${code.$2.toRadixString(16).padLeft(2, '0')}';
      final digits = <Map<String, Object?>>[];
      for (var digit = 0; digit < 10; digit++) {
        final glyph = n.digits[digit], name = 'group-$group-digit-$digit.png';
        files[name] = await _png(glyph);
        digits.add({
          'digit': digit,
          'png': name,
          'width': glyph.width,
          'height': glyph.height,
          'rgbaSha256': _rgbaHash(glyph),
          'expectedRgbaSha256': _rgbaHash(expected.digits[digit]),
          'rgbaComparedWithTolerance': 2,
          'maximumChannelError': _maxChannelError(
            glyph,
            expected.digits[digit],
          ),
        });
        csv.writeln(
          '$group,${expected.component.id},${n.source},$codeText,${n.count},${n.x},${n.y},${n.align},${n.leadingZero},${n.spacing},digit$digit,${glyph.width},${glyph.height},${_rgbaHash(glyph)},${_rgbaHash(expected.digits[digit])},${_peakAlpha(glyph)}',
        );
      }
      final unit = n.unit!, unitName = 'group-$group-unit.png';
      files[unitName] = await _png(unit);
      final independentUnitName = 'group-$group-unit-independent.png';
      files[independentUnitName] = await _png(expected.unit);
      csv.writeln(
        '$group,${expected.component.id},${n.source},$codeText,${n.count},${n.x},${n.y},${n.align},${n.leadingZero},${n.spacing},unit,${unit.width},${unit.height},${_rgbaHash(unit)},${_rgbaHash(expected.unit)},${_peakAlpha(unit)}',
      );
      groups.add({
        'componentId': expected.component.id,
        'source': n.source,
        'sourceCode': codeText,
        'count': n.count,
        'anchor': {'x': n.x, 'y': n.y, 'alignment': n.align},
        'leadingZero': n.leadingZero,
        'digitSpacing': n.spacing,
        'digits': digits,
        'unitImage': {
          'source': expected.component.unitImage!.toJson(),
          'png': unitName,
          'independentPng': independentUnitName,
          'maximumChannelError': _maxChannelError(unit, expected.unit),
          'width': unit.width,
          'height': unit.height,
          'peakAlpha': _peakAlpha(unit),
          'rgbaSha256': _rgbaHash(unit),
          'expectedRgbaSha256': _rgbaHash(expected.unit),
          'rgbaComparedWithTolerance': 2,
          'rawSingleResourceIndex': group + 1,
          'rawResourceType': 2,
        },
      });
    }
    files['numeric-resources.csv'] = Uint8List.fromList(
      utf8.encode(csv.toString()),
    );
    final hashes = <String, String>{};
    for (final entry in files.entries) {
      final file = File('${folder.path}/${entry.key}');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.value, flush: true);
      hashes[entry.key] = crypto.sha256.convert(entry.value).toString();
    }
    targets.add({
      'targetId': profile.id,
      'canvas': {'width': profile.width, 'height': profile.height},
      'embeddedPreview': {
        'width': item.embedded.width,
        'height': item.embedded.height,
      },
      'candidateOnly': true,
      'deviceValidated': false,
      'actualBytesReinspected': true,
      'binSha256': item.result.binary.sha256Hex,
      'groups': groups,
      'portableProjects': {
        'json': 'portable-project.json',
        'wfproject': 'portable-project.wfproject',
        'completeProjectRoundTripVerifiedInFreshRepositories': true,
      },
      'sourceAssets': [
        for (final asset in item.project.assets)
          {
            'id': asset.id,
            'file': asset.path,
            'bytes': asset.bytes,
            'sha256': asset.sha256,
            'width': asset.width,
            'height': asset.height,
          },
      ],
      'sourceBindings': [
        for (final component in item.project.components.where(
          (c) => c.unitImage != null,
        ))
          {
            'componentId': component.id,
            'unitImage': component.unitImage!.toJson(),
            if (component.digitImages != null)
              'assetIds0Through9': component.digitImages!.assetIds,
          },
      ],
      'samples': [
        for (var i = 0; i < _samples.length; i++)
          {
            'values': {
              'battery': _samples[i].battery,
              'steps': _samples[i].steps,
            },
            'readbackPng': 'sample-$i-readback.png',
            'independentPng': 'sample-$i-independent.png',
            'rgbaComparedWithTolerance': 2,
            'maximumChannelError': _maxChannelError(
              item.samples[i],
              item.oracles[i],
            ),
          },
      ],
      'filesSha256': hashes,
    });
  }
  // Write success last: a failed/filtered suite never creates this manifest.
  final manifest = <String, Object?>{
    'schema': 'watchfacemaker.unit-images-regression.v1',
    'version': version,
    'createdAtUtc': utc.toIso8601String(),
    'testsPassed': passed,
    'candidateOnly': true,
    'deviceValidated': false,
    'oracle': 'Original PNG dimensions and pixels, direct Canvas scaling, independent TextPainters, integer bounds and source budgets. All decoded digits, units and sample previews compared with channel tolerance 2; raw numeric flags and unit references asserted directly from BIN bytes.',
    'targets': targets,
  };
  await File('${destination.path}/manifest.json').writeAsString(
    const JsonEncoder.withIndent('  ').convert(manifest),
    flush: true,
  );
  // ignore: avoid_print
  print('Unit-image evidence: ${destination.path}');
}
