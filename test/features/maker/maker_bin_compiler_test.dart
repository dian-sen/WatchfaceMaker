import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/smart_band_image_codec.dart';

const _compiler = MakerBinCompiler();
const _exportable = ['band8pro', 'band9pro', 'band10'];
const _serializable = ['band8', 'band8pro', 'band9pro', 'band10'];

NativeRgbaImage _image(
  int w,
  int h, {
  int seed = 0,
  bool gradient = false,
  List<int>? color,
}) => NativeRgbaImage(
  width: w,
  height: h,
  rgba: List.generate(w * h * 4, (i) {
    if (color != null) return color[i % 4];
    final p = i ~/ 4;
    return switch (i % 4) {
      0 => (gradient ? p : p % 3) + seed & 255,
      1 => (gradient ? p ~/ 256 : 120) + seed & 255,
      2 => p * (gradient ? 7 : 0) + seed * 13 & 255,
      _ =>
        p % 3 == 0
            ? 0
            : p % 3 == 1
            ? 127
            : 255,
    };
  }),
);

NativeSceneInput _scene(
  String id, {
  bool gradient = false,
  NativeRgbaImage? preview,
  NativeRgbaImage? background,
  List<NativeSceneElement>? elements,
}) {
  final t = MakerBinTarget.byId(id);
  final w = gradient ? 17 : 5, h = gradient ? 17 : 7;
  final digits = List.generate(
    10,
    (i) => _image(w, h, seed: i, gradient: gradient),
  );
  final ordered = <NativeSceneElement>[
    NativeSceneImage(
      x: 3,
      y: 3,
      image: _image(w, h, seed: 11, gradient: gradient),
    ),
    for (var i = 0; i < NativeSources.values.length; i++) ...[
      NativeSceneNumber(
        x: 80,
        y: 40 + i * 40,
        source: NativeSources.values.keys.elementAt(i),
        digits: digits,
        align: ['left', 'center', 'right'][i % 3],
        leadingZero: i.isEven,
        spacing: i % 2,
        unit:
            const [
              'battery',
              'steps',
            ].contains(NativeSources.values.keys.elementAt(i))
            ? _image(3, h, seed: i + 30)
            : null,
      ),
      if (i == 1) NativeSceneImage(x: 4, y: 20, image: _image(4, 4, seed: 22)),
    ],
  ];
  return NativeSceneInput(
    width: t.width,
    height: t.height,
    id: '123456789',
    name: '编译测试 Test',
    preview:
        preview ??
        _image(t.previewWidth, t.previewHeight, color: [23, 45, 67, 255]),
    background: background ?? _image(t.width, t.height, color: [1, 2, 3, 255]),
    elements: elements ?? ordered,
  );
}

int _u16(Uint8List b, int at) =>
    ByteData.sublistView(b).getUint16(at, Endian.little);
int _u32(Uint8List b, int at) =>
    ByteData.sublistView(b).getUint32(at, Endian.little);
void _put16(Uint8List b, int at, int v) =>
    ByteData.sublistView(b).setUint16(at, v, Endian.little);
void _put32(Uint8List b, int at, int v) =>
    ByteData.sublistView(b).setUint32(at, v, Endian.little);
int _table(Uint8List b, int type) => _u32(b, 0xb4 + type * 8);
int _def(Uint8List b, int type, int index) => _table(b, type) + index * 16;
int _property(Uint8List b, int type, int index) =>
    _u32(b, _def(b, type, index) + 8);
Uint8List _block(Uint8List b, int type, int index) {
  final def = _def(b, type, index),
      at = _u32(b, def + 8),
      length = _u32(b, def + 12);
  return Uint8List.fromList(b.sublist(at, at + length));
}

// Test-side raw reader deliberately never calls the production image decoder:
// raw BGRA can start with the four bytes that otherwise identify RLE.
List<Uint8List> _rawRgba(Uint8List block, int count) {
  final length = _u16(block, 4) * _u16(block, 6) * 4;
  const channels = [2, 1, 0, 3];
  return List.generate(
    count,
    (frame) => Uint8List.fromList(
      List.generate(length, (i) {
        final at = 12 + frame * length + i ~/ 4 * 4;
        return block[at + channels[i % 4]];
      }),
    ),
  );
}

void _expectImage(NativeRgbaImage actual, NativeRgbaImage expected) {
  expect(actual, isNot(same(expected)));
  expect(actual.width, expected.width);
  expect(actual.height, expected.height);
  expect(actual.rgba, expected.rgba);
}

void _expectScene(NativeSceneInput actual, NativeSceneInput expected) {
  expect(actual, isNot(same(expected)));
  expect(actual.id, expected.id);
  expect(actual.name, expected.name);
  expect(actual.width, expected.width);
  expect(actual.height, expected.height);
  expect(actual.encodedLength, expected.encodedLength);
  _expectImage(actual.preview, expected.preview);
  _expectImage(actual.background, expected.background);
  expect(actual.elements, isNot(same(expected.elements)));
  expect(actual.elements.length, expected.elements.length);
  for (var i = 0; i < expected.elements.length; i++) {
    final a = actual.elements[i], e = expected.elements[i];
    expect(a.runtimeType, e.runtimeType);
    expect(a.x, e.x);
    expect(a.y, e.y);
    if (e is NativeSceneImage) {
      _expectImage((a as NativeSceneImage).image, e.image);
    } else {
      final an = a as NativeSceneNumber, en = e as NativeSceneNumber;
      expect(an.source, en.source);
      expect(an.align, en.align);
      expect(an.leadingZero, en.leadingZero);
      expect(an.spacing, en.spacing);
      for (var digit = 0; digit < 10; digit++) {
        _expectImage(an.digits[digit], en.digits[digit]);
      }
      if (en.unit == null) {
        expect(an.unit, isNull);
      } else {
        _expectImage(an.unit!, en.unit!);
      }
    }
  }
}

void _reject(
  Uint8List good,
  void Function(Uint8List) mutate, {
  String id = 'band10',
}) {
  final bad = Uint8List.fromList(good);
  mutate(bad);
  expect(() => _compiler.inspect(bad, targetId: id), throwsFormatException);
}

void main() {
  group('bounded maker BIN targets', () {
    test('export, serialization and recognition capabilities are explicit', () {
      expect(MakerBinTarget.all.map((t) => t.id), [
        'band8',
        'band8pro',
        'band9',
        'band9pro',
        'band10',
        'band11',
      ]);
      expect(
        MakerBinTarget.all.where((t) => t.canExport).map((t) => t.id),
        _exportable,
      );
      expect(
        MakerBinTarget.all.where((t) => t.canSerialize).map((t) => t.id),
        _serializable,
      );
      expect(
        MakerBinTarget.all.where((t) => t.canRecognize).map((t) => t.id),
        _serializable,
      );
      expect(() => MakerBinTarget.byId('not-a-model'), throwsFormatException);
      expect(MakerBinTarget.byId('band8').limitation, contains('HH:mm'));
      for (final id in ['band9', 'band11']) {
        expect(
          () => _compiler.compile(_scene(id), targetId: id),
          throwsFormatException,
        );
        expect(
          () => _compiler.inspect(const [], targetId: id),
          throwsFormatException,
        );
      }
    });

    for (final id in _serializable) {
      test(
        '$id emits exact header, raw preview, sources and lossless pixels',
        () {
          final t = MakerBinTarget.byId(id), input = _scene(id);
          final result = _compiler.compile(input, targetId: id),
              b = result.bytes;
          expect(b.sublist(0, 4), [0x5a, 0xa5, 0x34, 0x12]);
          expect(_u32(b, 0x10), t.headerFlag);
          expect(_u16(b, 0x1c), 1);
          expect(_u16(b, 0x1e), t.styleCount);
          expect(result.target, same(t));
          expect(result.deviceValidated, isFalse);
          expect(result.inspection.deviceValidated, isFalse);
          expect(result.fileName, '123456789.$id.candidate.bin');
          expect(result.validationSummary, contains('未真机验证'));
          expect(result.sha256Hex, crypto.sha256.convert(b).toString());
          expect(result.sha256Hex.length, 64);
          expect(result.inspection.encodedBytes, b.length);
          expect(result.inspection.width, t.width);
          expect(result.inspection.height, t.height);
          expect(result.inspection.name, input.name);
          final report = _compiler.inspect(Uint8List.fromList(b), targetId: id);
          _expectScene(result.inspection.decodedScene, input);
          _expectScene(report.decodedScene, input);
          expect(_compiler.compile(report.decodedScene, targetId: id).bytes, b);
          expect(
            report.numbers.map((n) => n.source),
            NativeSources.values.keys,
          );
          expect(report.numbers.map((n) => n.digits), [2, 2, 2, 4, 2, 2, 3, 6]);
          expect(
            report.numbers.map((n) => n.alignment),
            input.numbers.map((n) => n.align),
          );
          expect(
            report.numbers.map((n) => n.leadingZero),
            input.numbers.map((n) => n.leadingZero),
          );
          expect(
            report.numbers.map((n) => n.spacing),
            input.numbers.map((n) => n.spacing),
          );
          final p = _u32(b, 0x20),
              previewLength = 12 + input.preview.rgba.length;
          final preview = Uint8List.fromList(b.sublist(p, p + previewLength));
          expect(preview.sublist(0, 4), [0, 0, 0, 0]);
          expect(_u16(preview, 4), t.previewWidth);
          expect(_u16(preview, 6), t.previewHeight);
          expect(_u32(preview, 8), t.previewWidth * t.previewHeight * 4);
          expect(_rawRgba(preview, 1).single, input.preview.rgba);
          for (var i = 0; i < input.singles.length; i++) {
            final block = _block(b, 2, i);
            final pixels = t.compressedImages
                ? SmartBandImageCodec.decodeImage(block).rgba
                : _rawRgba(block, 1).single;
            expect(pixels, input.singles[i].rgba, reason: '$id single $i');
          }
          for (var i = 0; i < input.numbers.length; i++) {
            final block = _block(b, 3, i);
            final frames = t.compressedImages
                ? SmartBandImageCodec.decodeList(block)
                      .map((f) => f.rgba)
                      .toList()
                : _rawRgba(block, 10);
            expect(frames.length, 10);
            for (var n = 0; n < 10; n++) {
              expect(
                frames[n],
                input.numbers[i].digits[n].rgba,
                reason: '$id source $i digit $n including hidden RGB and alpha',
              );
            }
          }
          expect(() => b[0] = 0, throwsUnsupportedError);
          expect(_compiler.compile(input, targetId: id).bytes, b);
          expect(result.inspection.decodedBytes, input.encodedLength);
        },
      );
    }

    test('palette and >256-color BGRA RLE branches preserve every channel', () {
      final input = _scene('band10', gradient: true);
      final result = _compiler.compile(input, targetId: 'band10');
      _expectScene(result.inspection.decodedScene, input);
      expect(result.inspection.imageSigns, contains(0));
      expect(result.inspection.imageSigns, contains(0x10));
      final single = _block(result.bytes, 2, 1),
          list = _block(result.bytes, 3, 0);
      expect(single[0], 0);
      expect(list[0], 0);
      expect(
        SmartBandImageCodec.decodeImage(single).rgba,
        input.singles[1].rgba,
      );
      final frames = SmartBandImageCodec.decodeList(list);
      for (var n = 0; n < 10; n++) {
        expect(frames[n].rgba, input.numbers.first.digits[n].rgba);
      }
    });

    test(
      'raw BGRA starting with RLE magic stays raw for Band8 and all previews',
      () {
        const magicPixel = [0xa5, 0x21, 0xe0, 0x5a];
        for (final id in _serializable) {
          final t = MakerBinTarget.byId(id);
          final input = _scene(
            id,
            preview: _image(t.previewWidth, t.previewHeight, color: magicPixel),
            background: _image(t.width, t.height, color: magicPixel),
          );
          final b = _compiler.compile(input, targetId: id).bytes;
          final p = _u32(b, 0x20);
          expect(b.sublist(p + 12, p + 16), [0xe0, 0x21, 0xa5, 0x5a]);
          if (id == 'band8') {
            final bg = _block(b, 2, 0);
            expect(bg.sublist(0, 4), [0, 0, 0, 0]);
            expect(bg.sublist(12, 16), [0xe0, 0x21, 0xa5, 0x5a]);
            expect(_rawRgba(bg, 1).single, input.background.rgba);
          }
          final inspection = _compiler.inspect(b, targetId: id);
          expect(inspection.id, '123456789');
          _expectScene(inspection.decodedScene, input);
        }
      },
    );

    test('9 Pro uses its own digit-list length convention', () {
      for (final id in ['band8pro', 'band9pro']) {
        final b = _compiler.compile(_scene(id), targetId: id).bytes;
        final block = _block(b, 3, 0);
        expect(_u32(block, 8), block.length - 12 - (id == 'band9pro' ? 40 : 0));
        final other = id == 'band9pro' ? 'band8pro' : 'band9pro';
        expect(
          () => _compiler.inspect(b, targetId: other),
          throwsFormatException,
        );
      }
    });

    test('static-only faces are valid in this subset', () {
      for (final id in _serializable) {
        final input = _scene(id, elements: []);
        final result = _compiler.compile(input, targetId: id);
        _expectScene(result.inspection.decodedScene, input);
        expect(result.inspection.numbers, isEmpty);
        expect(_u32(result.bytes, 0xc8), 0);
        expect(_u32(result.bytes, 0xe8), 0);
      }
    });

    test('decoded scene reads actual BIN pixels widgets metadata and painter order', () {
      final input = _scene('band8');
      final bytes = Uint8List.fromList(
        _compiler.compile(input, targetId: 'band8').bytes,
      );
      final preview = _u32(bytes, 0x20), background = _property(bytes, 2, 0);
      final image = _property(bytes, 2, 1), list = _property(bytes, 3, 0);
      final unit = _property(bytes, 2, 3);
      bytes[unit + 13] = 0xd3;
      bytes[0x28] = 57;
      bytes[preview + 12] = 0xcc;
      bytes[background + 12] = 0xef;
      bytes[image + 13] = 0xd1;
      bytes[list + 12 + 2 * 5 * 7 * 4 + 2] = 0xd2;
      final first = _property(bytes, 0, 1), second = _property(bytes, 0, 2);
      final saved = Uint8List.fromList(bytes.sublist(first, first + 16));
      bytes.setRange(first, first + 16, bytes, second);
      bytes.setRange(second, second + 16, saved);
      _put16(bytes, first + 4, 81);
      final widget = _property(bytes, 7, 0);
      bytes[widget] = 0x10; // minute source, while original input has hour
      bytes[widget + 1] = 0x11;
      bytes[widget + 3] = 0x12; // center alignment, no leading zero
      bytes[widget + 13] = 1;
      final hash = crypto.sha256.convert(bytes).toString();
      final inspection = _compiler.inspect(bytes, targetId: 'band8');
      final decoded = inspection.decodedScene;
      expect(crypto.sha256.convert(bytes).toString(), hash);
      expect(decoded.id, '923456789');
      expect(inspection.scene.id, decoded.id);
      expect(decoded.preview.rgba[2], 0xcc);
      expect(decoded.background.rgba[2], 0xef);
      expect(decoded.elements.first, isA<NativeSceneNumber>());
      expect(decoded.elements[1], isA<NativeSceneImage>());
      expect((decoded.elements[1] as NativeSceneImage).image.rgba[1], 0xd1);
      final number = decoded.numbers.first;
      expect(number.source, 'minute');
      expect(number.x, 81);
      expect(number.align, 'center');
      expect(number.leadingZero, isFalse);
      expect(number.spacing, 1);
      expect(number.digits[2].rgba[0], 0xd2);
      expect(decoded.numbers[1].digits[2].rgba[0], 2);
      expect(
        decoded.numbers.firstWhere((n) => n.source == 'battery').unit!.rgba[1],
        0xd3,
      );
      expect(input.id, '123456789');
      expect(input.numbers.first.source, 'hour');
      expect(input.preview.rgba[2], 67);
      expect(_compiler.compile(decoded, targetId: 'band8').bytes, bytes);
      expect(() => decoded.elements.clear(), throwsUnsupportedError);
      expect(() => decoded.preview.rgba[0] = 0, throwsUnsupportedError);
      bytes[preview + 12] = 0x11;
      expect(decoded.preview.rgba[2], 0xcc);
    });

    test(
      'wrong canvas and preview are rejected rather than silently resized',
      () {
        expect(
          () => _compiler.compile(_scene('band8'), targetId: 'band10'),
          throwsFormatException,
        );
        expect(
          () => _compiler.compile(
            _scene('band10', preview: _image(24, 60)),
            targetId: 'band10',
          ),
          throwsFormatException,
        );
      },
    );

    test(
      'encoded safety budget is an application guard, including raw Band8',
      () {
        final t = MakerBinTarget.byId('band8'),
            full = _image(192, 490, color: [0, 0, 0, 255]);
        final input = _scene(
          t.id,
          elements: List.generate(
            10,
            (_) => NativeSceneImage(x: 0, y: 0, image: full),
          ),
        );
        expect(
          input.encodedLength,
          greaterThan(MakerBinTarget.maxPackageBytes),
        );
        expect(input.encodedLength, lessThan(MakerBinTarget.maxDecodedBytes));
        expect(
          () => _compiler.compile(input, targetId: t.id),
          throwsFormatException,
        );
      },
    );
  });

  group('reject original malformed structures before or after normalization', () {
    late Uint8List good;
    setUpAll(
      () =>
          good = _compiler.compile(_scene('band10'), targetId: 'band10').bytes,
    );

    test(
      'header magic flags face/style count and every reserved metadata region',
      () {
        for (final at in [
          0,
          0x10,
          0x1c,
          0x1e,
          4,
          15,
          0x14,
          0x1b,
          0x24,
          0x27,
          0x31,
          0x67,
          0xa4,
          0xa7,
          0xa8,
          0xab,
        ]) {
          _reject(good, (b) => b[at] = b[at] ^ 1);
        }
        _reject(good, (b) => b[0x28] = 65);
        _reject(good, (b) => b[0x68] = 0xff);
        _reject(good, (b) {
          b[0x68] = 0;
          b[0x69] = 65;
        });
        _reject(good, (b) {
          for (var i = 0x68; i < 0xa4; i++) {
            b[i] = 0;
          }
        });
      },
    );

    test('unknown sections, excessive counts and shifted section tables', () {
      for (final type in [1, 4, 5, 6, 8, 9]) {
        _reject(good, (b) => _put32(b, 0xb0 + type * 8, 1));
      }
      for (var type = 0; type < 10; type++) {
        _reject(good, (b) => _put32(b, 0xb4 + type * 8, _table(b, type) + 1));
      }
      _reject(good, (b) => _put32(b, 0xb0, 0xffffffff));
      _reject(good, (b) => _put32(b, 0xc0, 0));
      _reject(good, (b) => _put32(b, 0xe8, 0));
    });

    test('all supported definition tables require exact index type and reserved fields', () {
      for (final type in [0, 2, 3, 7]) {
        final count = _u32(good, 0xb0 + type * 8);
        for (var i = 0; i < count; i++) {
          final at = _def(good, type, i);
          _reject(good, (b) => b[at] = b[at] + 1);
          _reject(good, (b) => b[at + 2] = 1);
          _reject(good, (b) => b[at + 3] = 9);
          _reject(good, (b) => b[at + 4] = 1);
        }
      }
    });

    test('property definitions must be exact ordered nonoverlapping spans', () {
      for (final type in [0, 7]) {
        final count = _u32(good, 0xb0 + type * 8);
        for (var i = 0; i < count; i++) {
          final at = _def(good, type, i);
          _reject(good, (b) => _put32(b, at + 8, _u32(b, at + 8) + 1));
          _reject(good, (b) => _put32(b, at + 12, _u32(b, at + 12) + 1));
        }
        _reject(
          good,
          (b) => _put32(b, _def(b, type, 1) + 8, _property(b, type, 0)),
        );
      }
      _reject(good, (b) => _put32(b, 0x20, _u32(b, 0x20) + 1));
      _reject(good, (b) => _put32(b, 0xac, _u32(b, 0xac) + 1));
    });

    test(
      'type0 painter order references unsupported types and reserved bytes',
      () {
        final count = _u32(good, 0xb0);
        for (var i = 0; i < count; i++) {
          final p = _property(good, 0, i);
          for (var k = 8; k < 16; k++) {
            _reject(good, (b) => b[p + k] = 1);
          }
          _reject(good, (b) => b[p + 3] = 6);
        }
        _reject(good, (b) => b[_property(b, 0, 0)] = 1);
        _reject(good, (b) => b[_property(b, 0, 0) + 4] = 1);
        _reject(good, (b) => b[_property(b, 0, 1)] = 2);
        _reject(good, (b) => b[_property(b, 0, 2)] = 1);
        _reject(good, (b) => _put16(b, _property(b, 0, 1) + 4, 65535));
        _reject(good, (b) => _put16(b, _property(b, 0, 2) + 6, 65535));
      },
    );

    test('every widget validates source digit count flags list order and reserved bytes', () {
      final count = _u32(good, 0xe8);
      for (var i = 0; i < count; i++) {
        final p = _property(good, 7, i);
        for (final k in [4, 5, 6, 7, 12, 14, 15]) {
          _reject(good, (b) => b[p + k] = 1);
        }
        _reject(good, (b) => b[p] = 0xff);
        _reject(good, (b) => b[p + 2] = 1);
        _reject(good, (b) => b[p + 3] = 0x13);
        _reject(good, (b) => b[p + 3] = 0x18);
        _reject(good, (b) => b[p + 8] = 100);
        _reject(good, (b) => b[p + 11] = 2);
      }
      _reject(good, (b) => b[_property(b, 7, 1) + 8] = 0);
      _reject(good, (b) => b[_property(b, 7, 0) + 16] = 1);
      _reject(good, (b) => b[_property(b, 7, 0) + 19] = 2);
      final sources = NativeSources.values.keys.toList();
      _reject(
        good,
        (b) => b[_property(b, 7, sources.indexOf('battery')) + 19] = 3,
      );
      _reject(
        good,
        (b) => b[_property(b, 7, sources.indexOf('steps')) + 16] = 3,
      );
    });

    test(
      'resource offsets sizes gaps duplicate definitions and trailing bytes',
      () {
        for (final type in [2, 3]) {
          final count = _u32(good, 0xb0 + type * 8);
          for (var i = 0; i < count; i++) {
            final at = _def(good, type, i);
            _reject(good, (b) => _put32(b, at + 8, _u32(b, at + 8) + 1));
            _reject(good, (b) => _put32(b, at + 12, _u32(b, at + 12) - 1));
            _reject(good, (b) => _put32(b, at + 12, 0xffffffff));
          }
          _reject(
            good,
            (b) => _put32(b, _def(b, type, 1) + 8, _property(b, type, 0)),
          );
        }
        expect(
          () => _compiler.inspect([...good, 0], targetId: 'band10'),
          throwsFormatException,
        );
      },
    );

    test('preview has exact raw encoding fixed dimensions and length', () {
      final p = _u32(good, 0x20);
      for (final k in [0, 1, 2, 3, 4, 6, 8]) {
        _reject(good, (b) => b[p + k] = b[p + k] ^ 1);
      }
    });

    test(
      'compressed image sign mode reserved BPP dimensions and RLE packets',
      () {
        final at = _property(good, 2, 0);
        for (final k in [0, 1, 2, 3, 4, 6, 8, 12, 16]) {
          _reject(good, (b) => b[at + k] = b[at + k] ^ 1);
        }
        // A palette payload under sign=0 is tolerated by the generic codec,
        // but this compiler's exact subset requires sign=0 with four-byte BGRA.
        _reject(good, (b) => b[at] = 0);
        _reject(good, (b) => b[at + 20] = 0);
      },
    );

    test(
      'digit lists require ten frames exact lengths and all RLE frame headers',
      () {
        final at = _property(good, 3, 0);
        for (final k in [1, 2, 3, 8, 12]) {
          _reject(good, (b) => b[at + k] = b[at + k] ^ 1);
        }
        var frame = at + 52;
        for (var i = 0; i < 10; i++) {
          final frameAt = frame;
          _reject(good, (b) => b[frameAt] = 0);
          _reject(good, (b) => b[frameAt + 4] = b[frameAt + 4] ^ 1);
          frame += _u32(good, at + 12 + i * 4);
        }
      },
    );

    test('unused bytes inside final RLE payload are rejected even with adjusted lengths', () {
      final bad = Uint8List.fromList([...good, 0xff]);
      final index = _u32(bad, 0xc8) - 1, def = _def(bad, 3, index);
      final at = _u32(bad, def + 8);
      _put32(bad, def + 12, _u32(bad, def + 12) + 1);
      _put32(bad, at + 8, _u32(bad, at + 8) + 1);
      _put32(bad, at + 12 + 9 * 4, _u32(bad, at + 12 + 9 * 4) + 1);
      expect(
        () => _compiler.inspect(bad, targetId: 'band10'),
        throwsFormatException,
      );
    });

    test('raw Band8 images reject compressed flags and wrong frame length', () {
      final b = _compiler.compile(_scene('band8'), targetId: 'band8').bytes;
      final image = _property(b, 2, 0), digits = _property(b, 3, 0);
      for (final at in [image, digits]) {
        _reject(b, (copy) => copy[at + 2] = 4, id: 'band8');
        _reject(
          b,
          (copy) => _put32(copy, at + 8, _u32(copy, at + 8) + 4),
          id: 'band8',
        );
      }
    });

    test('truncation invalid bytes and encoded budget fail closed', () {
      for (final length in [
        0,
        1,
        255,
        256,
        _u32(good, 0x20) + 10,
        good.length - 1,
      ]) {
        expect(
          () => _compiler.inspect(good.sublist(0, length), targetId: 'band10'),
          throwsFormatException,
        );
      }
      for (final byte in [-1, 256]) {
        final invalid = good.toList()..[0] = byte;
        expect(
          () => _compiler.inspect(invalid, targetId: 'band10'),
          throwsFormatException,
        );
      }
      expect(
        () => _compiler.inspect(
          Uint8List(MakerBinTarget.maxPackageBytes + 1),
          targetId: 'band10',
        ),
        throwsFormatException,
      );
    });
  });
}
