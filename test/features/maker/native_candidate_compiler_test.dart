import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/native_candidate_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_candidate_inspector.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_inspector.dart';
import 'package:oronbox/src/features/maker/compiler/smart_band_image_codec.dart';

NativeRgbaImage _image(int w, int h, int seed, {bool trueColor = false}) {
  final rgba = Uint8List(w * h * 4);
  for (var pixel = 0; pixel < w * h; pixel++) {
    final at = pixel * 4;
    rgba[at] = trueColor ? pixel & 255 : ((pixel ~/ w + seed) % 2) * 191;
    rgba[at + 1] = trueColor ? (pixel >> 8) & 255 : seed;
    rgba[at + 2] = 255 - seed;
    rgba[at + 3] = pixel % 3 == 0 ? 0 : 255;
  }
  return NativeRgbaImage(width: w, height: h, rgba: rgba);
}

NativeSceneInput _scene({String name = '自造 clock candidate'}) {
  final digits = List.generate(10, (n) => _image(18, 20, n, trueColor: true));
  final smallDigits = List.generate(10, (n) => _image(10, 20, 20 + n));
  return NativeSceneInput(
    width: 336,
    height: 480,
    id: '123456789',
    name: name,
    preview: _image(32, 40, 31, trueColor: true),
    background: _image(336, 480, 2),
    elements: [
      NativeSceneNumber(
        x: 30,
        y: 100,
        source: 'hour',
        digits: digits,
        spacing: 2,
      ),
      NativeSceneImage(x: 100, y: 100, image: _image(4, 20, 5)),
      NativeSceneNumber(
        x: 180,
        y: 100,
        source: 'minute',
        digits: smallDigits,
        align: 'right',
        leadingZero: false,
      ),
      NativeSceneImage(
        x: 20,
        y: 200,
        image: _image(20, 20, 10, trueColor: true),
      ),
    ],
  );
}

int _u32(Uint8List bytes, int at) =>
    ByteData.sublistView(bytes).getUint32(at, Endian.little);
void _put32(Uint8List bytes, int at, int value) =>
    ByteData.sublistView(bytes).setUint32(at, value, Endian.little);
int _table(Uint8List bytes, int type) => _u32(bytes, 0xb4 + type * 8);
int _property(Uint8List bytes, int type, [int index = 0]) =>
    _u32(bytes, _table(bytes, type) + index * 16 + 8);

void _pixels(NativeCandidateReport report, NativeSceneInput scene) {
  void sameImage(SmartBandImage actual, NativeRgbaImage expected) {
    expect(actual.width, expected.width);
    expect(actual.height, expected.height);
    expect(actual.rgba, orderedEquals(expected.rgba));
  }

  final preview = report.resources.singleWhere((r) => r.type == -1);
  sameImage(preview.frames.single, scene.preview);
  final singles = report.resources.where((r) => r.type == 2).toList();
  expect(singles, hasLength(3));
  for (var i = 0; i < singles.length; i++) {
    sameImage(singles[i].frames.single, scene.singles[i]);
  }
  final lists = report.resources.where((r) => r.type == 3).toList();
  expect(lists, hasLength(2));
  for (var n = 0; n < lists.length; n++) {
    expect(lists[n].frames, hasLength(10));
    for (var d = 0; d < 10; d++) {
      sameImage(lists[n].frames[d], scene.numbers[n].digits[d]);
    }
  }
}

// Hand-assembled fixture: does not invoke either compiler or the image codec.
// It also covers raw BGRA beginning with RLE magic, which must stay raw.
Uint8List _manualCandidate() {
  const property = 0x168, preview = 0x178, background = 0x18c;
  const backgroundLength = 12 + 336 * 480 * 4;
  final bytes = Uint8List(background + backgroundLength);
  final data = ByteData.sublistView(bytes);
  void u16(int at, int value) => data.setUint16(at, value, Endian.little);
  void u32(int at, int value) => data.setUint32(at, value, Endian.little);
  u32(0, 0x1234a55a);
  u32(0x10, 0x800);
  u16(0x1c, 1);
  u16(0x1e, 1);
  u32(0x20, preview);
  u32(0xac, preview);
  bytes.setAll(0x28, ascii.encode('987654321'));
  bytes.setAll(0x68, ascii.encode('Manual'));
  bytes.setAll(0x100, ascii.encode('Manual'));
  var table = 0x148;
  for (var type = 0; type < 10; type++) {
    final count = type == 0 || type == 2 ? 1 : 0;
    u32(0xb0 + type * 8, count);
    u32(0xb4 + type * 8, table);
    table += count * 16;
  }
  u32(0x150, property);
  u32(0x154, 16);
  bytes[0x15b] = 2;
  u32(0x160, background);
  u32(0x164, backgroundLength);
  bytes[property + 3] = 2;
  u16(preview + 4, 2);
  u16(preview + 6, 1);
  u32(preview + 8, 8);
  bytes.setAll(preview + 12, [0xe0, 0x21, 0xa5, 0x5a, 1, 2, 3, 4]);
  u16(background + 4, 336);
  u16(background + 6, 480);
  u32(background + 8, backgroundLength - 12);
  return bytes;
}

void main() {
  final scene = _scene();
  late NativeCandidateResult compressed;
  setUpAll(() {
    compressed = const NativeCandidateCompiler().compile(scene);
  });

  test('independent hand-assembled named fixture and raw magic are parsed', () {
    final bytes = _manualCandidate();
    final report = NativeCandidateInspector.inspect(bytes);
    expect(report.id, '987654321');
    expect(report.name, 'Manual');
    expect(report.numbers, isEmpty);
    expect(report.resources.first.frames.single.rgba, [
      0xa5,
      0x21,
      0xe0,
      0x5a,
      3,
      2,
      1,
      4,
    ]);
    expect(report.resources.last.frames.single.rgba, everyElement(0));
    _put32(bytes, 0x164, _u32(bytes, 0x164) - 1);
    expect(
      () => NativeCandidateInspector.inspect(bytes),
      throwsFormatException,
    );
  });

  test('named RLE candidate uses actual byte extents and conservative headers', () {
    final result = compressed, bytes = result.bytes, report = result.inspection;
    expect(result.experimental, isTrue);
    expect(result.deviceValidated, isFalse);
    expect(report.deviceValidated, isFalse);
    expect(result.format, contains('candidate'));
    expect(result.fileName, endsWith('.candidate.bin'));
    expect(() => bytes[0] = 0, throwsUnsupportedError);
    expect(_u32(bytes, 0x10), 0x800);
    expect(ByteData.sublistView(bytes).getUint16(0x1c, Endian.little), 1);
    expect(ByteData.sublistView(bytes).getUint16(0x1e, Endian.little), 1);
    final encodedName = utf8.encode(scene.name);
    expect(bytes.sublist(0x100, 0x100 + encodedName.length), encodedName);
    expect(bytes.sublist(0x100 + encodedName.length, 0x148), everyElement(0));
    expect(_table(bytes, 0), 0x148);
    expect(_u32(bytes, 0x20), report.previewOffset);
    expect(_u32(bytes, 0xac), report.previewOffset);
    var cursor = report.previewOffset;
    for (final r in report.resources) {
      expect(r.offset, cursor);
      expect(r.compressed, isTrue);
      if (r.type >= 0) {
        final d = _table(bytes, r.type) + r.index * 16;
        expect(_u32(bytes, d + 8), r.offset);
        expect(_u32(bytes, d + 12), r.length);
      }
      cursor += r.length;
      if (r.type == 3) {
        expect(
          r.listLengthConvention,
          SmartBandListLengthConvention.excludesTable,
        );
        expect(r.length, 12 + 40 + _u32(bytes, r.offset + 8));
      }
    }
    expect(cursor, bytes.length);
    expect(report.backgroundOffset, isNot(scene.backgroundOffset));
    expect(report.numbers.map((n) => n.source), ['hour', 'minute']);
    expect(report.numbers.map((n) => n.leadingZero), [true, false]);
    expect(report.numbers.map((n) => n.alignment), ['left', 'right']);
    expect(report.numbers.first.spacing, 2);
    // Covers indexed RLE2 and true-color RLE1, including transparent RGB bytes.
    expect(bytes[report.resources.first.offset], 0);
    expect(bytes[report.backgroundOffset], 0x10);
    _pixels(NativeCandidateInspector.inspect(bytes), scene);
  });

  test('uncompressed candidate preserves every preview/single/digit pixel', () {
    final result = const NativeCandidateCompiler().compile(
      scene,
      compress: false,
    );
    expect(result.inspection.resources.every((r) => !r.compressed), isTrue);
    for (final r in result.inspection.resources) {
      final indexed = result.bytes[r.offset] == 0x10;
      final frame = r.frames.first;
      expect(
        r.length,
        12 +
            r.frames.length *
                (indexed
                    ? 1024 + frame.width * frame.height
                    : frame.width * frame.height * 4),
      );
      expect(r.listLengthConvention, isNull);
    }
    _pixels(NativeCandidateInspector.inspect(result.bytes), scene);
  });

  test('both explicit compressed list length dialects decode identically', () {
    final includes = const NativeCandidateCompiler().compile(
      scene,
      listLengthConvention: SmartBandListLengthConvention.includesTable,
    );
    _pixels(includes.inspection, scene);
    final expected = Uint8List.fromList(compressed.bytes);
    for (final r in includes.inspection.resources.where((r) => r.type == 3)) {
      expect(
        r.listLengthConvention,
        SmartBandListLengthConvention.includesTable,
      );
      expect(r.length, 12 + _u32(includes.bytes, r.offset + 8));
      _put32(expected, r.offset + 8, _u32(expected, r.offset + 8) + 40);
    }
    expect(includes.bytes, orderedEquals(expected));
  });

  test('60-byte UTF-8 name fits with explicit NUL and unknown tail zeros', () {
    final input = _scene(name: List.filled(20, '表').join());
    final result = const NativeCandidateCompiler().compile(input);
    expect(result.inspection.name, input.name);
    expect(result.bytes.sublist(0x13c, 0x148), everyElement(0));
  });

  test(
    'strict reader rejects malformed names, pointers, extents and semantics',
    () {
      void reject(String label, void Function(Uint8List) mutate) {
        final bytes = Uint8List.fromList(compressed.bytes);
        mutate(bytes);
        expect(
          () => NativeCandidateInspector.inspect(bytes),
          throwsFormatException,
          reason: label,
        );
      }

      reject('magic', (b) {
        b[0] ^= 1;
      });
      reject('flags', (b) {
        b[0x11] = 0;
      });
      reject('face count', (b) {
        b[0x1c] = 2;
      });
      reject('style count', (b) {
        b[0x1e] = 3;
      });
      reject('invalid named UTF8', (b) {
        b[0x100] = 0xff;
      });
      reject('invalid main UTF8', (b) {
        b[0x68] = 0xff;
      });
      reject('nonzero unknown name tail', (b) {
        b[0x147] = 1;
      });
      reject('mismatched name', (b) {
        b[0x100 + utf8.encode('自造 ').length] = 0x41;
      });
      reject('name not NUL terminated', (b) {
        b.fillRange(0x100, 0x140, 0x41);
      });
      reject('name exceeds 60 bytes', (b) {
        b.fillRange(0x100, 0x13d, 0x41);
      });
      reject('name nonzero padding', (b) {
        b[0x13f] = 1;
      });
      reject('legacy definitions pointer', (b) {
        _put32(b, 0xb4, 0x100);
      });
      reject('empty-section offset', (b) {
        _put32(b, 0xbc, 0);
      });
      reject('large count before allocation', (b) {
        _put32(b, 0xb0, 0xffffffff);
      });
      reject('unsupported section', (b) {
        _put32(b, 0xb8, 1);
      });
      reject('face preview mismatch', (b) {
        _put32(b, 0xac, _u32(b, 0xac) + 1);
      });
      reject('both preview pointers invalid', (b) {
        _put32(b, 0x20, 0xffffffff);
        _put32(b, 0xac, 0xffffffff);
      });
      reject('property definition offset', (b) {
        _put32(b, _table(b, 0) + 8, 0);
      });
      reject('property definition length', (b) {
        _put32(b, _table(b, 0) + 12, 20);
      });
      reject('definition index', (b) {
        b[_table(b, 2)] = 1;
      });
      reject('definition reserved', (b) {
        b[_table(b, 2) + 4] = 1;
      });
      reject('definition type', (b) {
        b[_table(b, 2) + 3] = 3;
      });
      reject('image definition extent', (b) {
        final at = _table(b, 2) + 12;
        _put32(b, at, _u32(b, at) - 1);
      });
      reject('resource alias', (b) {
        _put32(b, _table(b, 2) + 24, _property(b, 2));
      });
      reject('resource overlap', (b) {
        _put32(b, _table(b, 2) + 24, _property(b, 2) + 1);
      });
      reject('preview length', (b) {
        _put32(b, _u32(b, 0x20) + 8, 0xffffffff);
      });
      reject('image dimensions', (b) {
        b[_property(b, 2) + 4] = 0;
        b[_property(b, 2) + 5] = 0;
      });
      reject('image sign', (b) {
        b[_property(b, 2)] = 3;
      });
      reject('single compression mode', (b) {
        b[_property(b, 2) + 1] = 8;
      });
      reject('single reserved mode', (b) {
        b[_property(b, 2) + 2] = 4;
      });
      reject('list compression mode', (b) {
        b[_property(b, 3) + 2] = 8;
      });
      reject('list count', (b) {
        b[_property(b, 3) + 1] = 9;
      });
      reject('list declared extent', (b) {
        final at = _property(b, 3) + 8;
        _put32(b, at, _u32(b, at) + 1);
      });
      reject('list frame length', (b) {
        _put32(b, _property(b, 3) + 12, 0xffffffff);
      });
      reject('RLE magic', (b) {
        b[_property(b, 3) + 52] ^= 1;
      });
      reject('RLE output allocation', (b) {
        _put32(b, _property(b, 3) + 56, 0xfffffff4);
      });
      reject('zero RLE packet', (b) {
        b[_property(b, 3) + 60] = 0;
      });
      reject('missing reference', (b) {
        b[_property(b, 0, 1)] = 255;
      });
      reject('24-bit reference', (b) {
        b[_property(b, 0, 1) + 2] = 1;
      });
      reject('out-of-order static ref', (b) {
        b[_property(b, 0, 2)] = 2;
      });
      reject('bad x', (b) {
        b[_property(b, 0, 1) + 5] = 255;
      });
      reject('bad y', (b) {
        b[_property(b, 0, 1) + 7] = 255;
      });
      reject('source', (b) {
        b[_property(b, 7)] = 255;
      });
      reject('source digit count', (b) {
        b[_property(b, 7) + 2] = 3;
      });
      reject('number leadingZero/flags high bits', (b) {
        b[_property(b, 7) + 3] |= 8;
      });
      reject('number alignment', (b) {
        b[_property(b, 7) + 3] |= 3;
      });
      reject('number ref type', (b) {
        b[_property(b, 7) + 11] = 2;
      });
      reject('number list ref', (b) {
        b[_property(b, 7) + 8] = 1;
      });
      reject('unit ref', (b) {
        final at = _property(b, 7);
        b[at + 16] = 255;
        b[at + 19] = 2;
      });
      reject('widget reserved', (b) {
        b[_property(b, 7) + 4] = 1;
      });
      reject('element reserved', (b) {
        b[_property(b, 0) + 8] = 1;
      });
      expect(
        () => NativeCandidateInspector.inspect([...compressed.bytes, 0]),
        throwsFormatException,
      );
      expect(
        () => NativeCandidateInspector.inspect(
          compressed.bytes.sublist(0, compressed.bytes.length - 1),
        ),
        throwsFormatException,
      );
      expect(
        () =>
            NativeCandidateInspector.inspect([-1, ...compressed.bytes.skip(1)]),
        throwsFormatException,
      );
      expect(
        () => NativeCandidateInspector.inspect(
          Uint8List(NativeFaceLimits.maxPackageBytes + 1),
        ),
        throwsFormatException,
      );
    },
  );

  test('raw palette overlong or unconsumed payload is rejected', () {
    final bytes = Uint8List.fromList(
      const NativeCandidateCompiler().compile(scene, compress: false).bytes,
    );
    final last = _table(bytes, 3) + 16;
    final offset = _u32(bytes, last + 8), length = _u32(bytes, last + 12);
    final enlarged = Uint8List.fromList([...bytes, 0]);
    _put32(enlarged, last + 12, length + 1);
    _put32(enlarged, offset + 8, _u32(bytes, offset + 8) + 1);
    expect(
      () => NativeCandidateInspector.inspect(enlarged),
      throwsFormatException,
    );
  });

  test(
    'original semantic bytes are checked, not normalized into valid flags',
    () {
      final changed = Uint8List.fromList(compressed.bytes);
      final first = _property(changed, 7);
      changed[first + 3] ^=
          4; // Both leading-zero states are legal and reported.
      final report = NativeCandidateInspector.inspect(changed);
      expect(report.numbers.first.leadingZero, isFalse);
      expect(compressed.inspection.numbers.first.leadingZero, isTrue);
    },
  );

  test('a bounded compressed file cannot inflate past aggregate decode budget', () {
    // Reuse one highly-compressible *synthetic source*, encoded as distinct
    // sequential blocks. No resource aliasing is involved in this budget test.
    final solid = NativeRgbaImage(
      width: 336,
      height: 480,
      rgba: Uint8List(336 * 480 * 4),
    );
    final large = NativeSceneInput(
      width: 336,
      height: 480,
      id: '123456789',
      name: 'budget',
      background: solid,
      preview: _image(1, 1, 1),
      elements: List.generate(
        10,
        (_) => NativeSceneImage(x: 0, y: 0, image: solid),
      ),
    );
    final valid = const NativeCandidateCompiler().compile(large);
    expect(valid.bytes.length, lessThan(100000));
    final hostile = Uint8List.fromList(valid.bytes);
    for (var i = 0; i < 11; i++) {
      final at = _property(hostile, 2, i);
      // Shape is still individually legal, but total canonical bytes >8 MiB.
      ByteData.sublistView(hostile).setUint16(at + 6, 600, Endian.little);
      _put32(hostile, at + 16, ((1024 + 336 * 600) << 4) | 1);
    }
    expect(
      () => NativeCandidateInspector.inspect(hostile),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message.toString(),
          'message',
          contains('decoded/canonical budget'),
        ),
      ),
    );
  });

  test('full runtime ID and version are explicit research metadata', () {
    final result = const NativeCandidateCompiler().compile(
      scene,
      runtimeId: '993456789012',
      runtimeVersionCode: 65536,
    );
    expect(result.inspection.id, '993456789012');
    expect(result.inspection.runtimeVersionCode, 65536);
    expect(ascii.decode(result.bytes.sublist(0x28, 0x34)), '993456789012');
    expect(result.bytes[0x34], 0);
    expect(result.bytes.sublist(4, 8), [0, 0, 1, 0]);
    expect(result.deviceValidated, isFalse);
    _pixels(result.inspection, scene);
    expect(compressed.inspection.id, '123456789');
    expect(compressed.inspection.runtimeVersionCode, 0);
    final malformed = Uint8List.fromList(result.bytes)..[0x34] = 65;
    expect(
      () => NativeCandidateInspector.inspect(malformed),
      throwsFormatException,
    );
    for (final id in [
      '120917344232',
      '120917344',
      '1234567890',
      '1234567890123',
      '99345678901a',
    ]) {
      expect(
        () => const NativeCandidateCompiler().compile(scene, runtimeId: id),
        throwsFormatException,
      );
    }
    for (final version in [-1, 0x1000000]) {
      expect(
        () => const NativeCandidateCompiler().compile(
          scene,
          runtimeVersionCode: version,
        ),
        throwsFormatException,
      );
    }
    final restricted = Uint8List.fromList(result.bytes)
      ..setAll(0x28, ascii.encode('120917344232'));
    expect(
      () => NativeCandidateInspector.inspect(restricted),
      throwsFormatException,
    );
  });

  test('palette-only research mode refuses true-color fallback', () {
    expect(
      () => const NativeCandidateCompiler().compile(
        scene,
        requireIndexedPalette: true,
      ),
      throwsFormatException,
    );
    final paletteScene = NativeSceneInput(
      width: 336,
      height: 480,
      id: '123456789',
      name: 'palette',
      background: _image(336, 480, 2),
      preview: _image(12, 16, 3),
    );
    final result = const NativeCandidateCompiler().compile(
      paletteScene,
      requireIndexedPalette: true,
    );
    expect(
      result.inspection.resources.every((r) => result.bytes[r.offset] == 0x10),
      isTrue,
    );
    expect(result.deviceValidated, isFalse);
  });

  test('legacy compiler output remains unchanged and unnamed', () {
    final before = const NativeSceneCompiler().compile(scene);
    const NativeCandidateCompiler().compile(scene);
    const NativeCandidateCompiler().compile(scene, compress: false);
    final after = const NativeSceneCompiler().compile(scene);
    // SHA-256 captured from the unchanged main383777f legacy compiler.
    expect(
      sha256.convert(before.bytes).toString(),
      'a4554caec140f69a10c299c2d968b47f0918c022717213d2219434fab6c7ffce',
    );
    expect(after.bytes, orderedEquals(before.bytes));
    expect(after.bytes.length, scene.encodedLength);
    expect(_table(after.bytes, 0), 0x100);
    expect(after.format, 'band10-reference-uncompressed-bgra');
    expect(after.fileName, '123456789.experimental.face');
    expect(
      NativeSceneInspector.inspect(after.bytes).numbers.map((n) => n.source),
      ['hour', 'minute'],
    );
    expect(
      () => NativeCandidateInspector.inspect(after.bytes),
      throwsFormatException,
    );
    expect(
      () => NativeSceneInspector.inspect(compressed.bytes),
      throwsFormatException,
    );
  });

  test(
    'candidate rejects canvases outside its explicit 336x480 research slice',
    () {
      final other = NativeSceneInput(
        width: 1,
        height: 1,
        id: '123456789',
        name: 'other',
        background: _image(1, 1, 0),
        preview: _image(1, 1, 0),
      );
      expect(
        () => const NativeCandidateCompiler().compile(other),
        throwsFormatException,
      );
    },
  );
}
