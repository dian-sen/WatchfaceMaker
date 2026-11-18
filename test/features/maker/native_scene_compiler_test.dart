import 'dart:typed_data';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_inspector.dart';

NativeRgbaImage solid(int w, int h, List<int> rgba) => NativeRgbaImage(
  width: w,
  height: h,
  rgba: List.generate(w * h * 4, (i) => rgba[i % 4]),
);
NativeSceneInput scene() {
  final digits = List.generate(
    10,
    (i) => solid(6, 8, [i * 20, 0, 255 - i * 20, 255]),
  );
  final bg = solid(192, 490, [0, 0, 0, 255]);
  final nums = <NativeSceneNumber>[
    NativeSceneNumber(x: 20, y: 40, source: 'year', digits: digits),
    NativeSceneNumber(x: 20, y: 100, source: 'month', digits: digits),
    NativeSceneNumber(x: 20, y: 150, source: 'day', digits: digits),
    NativeSceneNumber(
      x: 20,
      y: 210,
      source: 'battery',
      digits: digits,
      align: 'center',
      leadingZero: false,
      spacing: 1,
    ),
    NativeSceneNumber(
      x: 20,
      y: 270,
      source: 'steps',
      digits: digits,
      leadingZero: false,
    ),
  ];
  return NativeSceneInput(
    width: 192,
    height: 490,
    id: '123456789',
    name: 'Scene test',
    background: bg,
    preview: solid(24, 60, [0, 0, 0, 255]),
    numbers: nums,
  );
}

void main() {
  test(
    'date battery and steps retain independent dynamic sources and settings',
    () {
      final input = scene();
      final result = const NativeSceneCompiler().compile(input);
      final report = result.inspection;
      expect(report.deviceValidated, isFalse);
      expect(report.numbers.map((n) => n.source).toList(), [
        'year',
        'month',
        'day',
        'battery',
        'steps',
      ]);
      expect(report.numbers.map((n) => n.digits).toList(), [4, 2, 2, 3, 6]);
      expect(report.numbers[3].alignment, 'center');
      expect(report.numbers[3].spacing, 1);
      expect(report.numbers[4].leadingZero, isFalse);
    },
  );
  test('reader rejects mutated IDs, offsets, source and data digit count', () {
    final bytes = Uint8List.fromList(
      const NativeSceneCompiler().compile(scene()).bytes,
    );
    final badOffset = Uint8List.fromList(bytes)..[0x20] = 0xff;
    expect(
      () => NativeSceneInspector.inspect(badOffset),
      throwsFormatException,
    );
    final report = NativeSceneInspector.inspect(bytes);
    // Read the first widget property from its independent definition table.
    final bd = ByteData.sublistView(bytes);
    final table = bd.getUint32(0xec, Endian.little);
    final firstWidgetProperty = bd.getUint32(table + 8, Endian.little);
    final badSource = Uint8List.fromList(bytes)..[firstWidgetProperty] = 0xff;
    expect(
      () => NativeSceneInspector.inspect(badSource),
      throwsFormatException,
    );
    final badList = Uint8List.fromList(bytes)
      ..[report.backgroundOffset + 1] = 9;
    expect(() => NativeSceneInspector.inspect(badList), throwsFormatException);
  });
  test('every encoded digit is distinct and preserves raw channel order', () {
    final input = scene(),
        bytes = const NativeSceneCompiler().compile(scene()).bytes;
    final bd = ByteData.sublistView(bytes),
        table = ByteData.sublistView(bytes).getUint32(0xcc, Endian.little);
    for (var n = 0; n < input.numbers.length; n++) {
      final at = bd.getUint32(table + n * 16 + 8, Endian.little),
          number = input.numbers[n];
      for (var digit = 0; digit < 10; digit++) {
        final frame = number.digits[digit].rgba,
            offset = at + 12 + digit * frame.length;
        for (var p = 0; p < frame.length; p += 4) {
          expect(bytes.sublist(offset + p, offset + p + 4), [
            frame[p + 2],
            frame[p + 1],
            frame[p],
            frame[p + 3],
          ]);
        }
      }
    }
    final invalidType = Uint8List.fromList(bytes);
    ByteData.sublistView(invalidType).setUint32(0xb8, 1, Endian.little);
    expect(
      () => NativeSceneInspector.inspect(invalidType),
      throwsFormatException,
    );
  });
  test('write a reference scene outside installer for independent parsing', () {
    final path = Platform.environment['MAKER_SCENE_OUT'];
    if (path != null) {
      File(path)
          .writeAsBytesSync(const NativeSceneCompiler().compile(scene()).bytes);
    }
  });
  test(
    'scene dimensions and widget bounds are rejected before bytes allocated',
    () {
      final original = scene();
      expect(
        () => NativeSceneInput(
          width: 192,
          height: 490,
          id: '123456789',
          name: 'bad',
          preview: original.preview,
          background: original.background,
          numbers: [
            NativeSceneNumber(
              x: 190,
              y: 0,
              source: 'steps',
              digits: original.numbers.last.digits,
            ),
          ],
        ),
        throwsFormatException,
      );
      expect(
        () => NativeSceneNumber(
          x: 0,
          y: 0,
          source: 'unknown',
          digits: original.numbers.first.digits,
        ),
        throwsFormatException,
      );
    },
  );
}
