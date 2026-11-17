import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/maker_native_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_inspector.dart';

NativeRgbaImage raster(int w, int h, int color) => NativeRgbaImage(
  width: w,
  height: h,
  rgba: List.generate(w * h * 4, (i) => i % 4 == 3 ? 255 : color),
);
NativeFaceInput input(int w, int h) => NativeFaceInput(
  nativeWidth: w,
  nativeHeight: h,
  id: '123456789',
  name: 'Research',
  background: raster(w, h, 23),
  preview: raster(w, h, 42),
  digits: List.generate(10, (i) => raster(12, 20, i)),
  hourX: 12,
  hourY: 40,
  minuteX: 40,
  minuteY: 40,
);
void main() {
  test('two canvas candidates bind real dynamic hour and minute', () {
    for (final size in [(192, 490), (336, 480)]) {
      final result = const MakerNativeCompiler().compile(
        input(size.$1, size.$2),
      );
      final report = NativeFaceInspector.inspect(result.bytes);
      expect(report.nativeWidth, size.$1);
      expect(report.nativeHeight, size.$2);
      expect(report.widgets.map((w) => w.source), ['0811', '1011']);
      expect(result.deviceValidated, false);
      expect(() => result.bytes[0] = 0, throwsUnsupportedError);
    }
  });
  test(
    'mutated pointers, reserved fields and truncated resources fail closed',
    () {
      final original = const MakerNativeCompiler()
          .compile(input(192, 490))
          .bytes;
      for (final at in [0, 4, 16, 28, 32, 176, 264, 312, 420, 424, 432]) {
        final changed = Uint8List.fromList(original);
        changed[at] ^= 1;
        expect(
          () => NativeFaceInspector.inspect(changed),
          throwsFormatException,
          reason: 'offset $at',
        );
      }
      expect(
        () => NativeFaceInspector.inspect(
          Uint8List.sublistView(original, 0, original.length - 1),
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'invalid raster, metadata and unknown script parameters are rejected',
    () {
      expect(
        () => NativeRgbaImage(width: 2, height: 2, rgba: [1]),
        throwsFormatException,
      );
      expect(
        () => NativeFaceInput.fromMap({'script': 'main.lua'}),
        throwsFormatException,
      );
      expect(
        () => NativeFaceInspector.inspect(const []),
        throwsFormatException,
      );
    },
  );
  test('RGBA to BGRA channels match independent golden bytes', () {
    final result = const MakerNativeCompiler().compile(input(192, 490));
    final at = result.inspection.backgroundOffset;
    expect(result.bytes.sublist(at, at + 12), [
      0,
      0,
      0,
      0,
      192,
      0,
      234,
      1,
      0,
      190,
      5,
      0,
    ]);
    expect(result.bytes.sublist(at + 12, at + 16), [23, 23, 23, 255]);
  });
  test('write explicit research fixture outside installer', () {
    final path = Platform.environment['MAKER_CANDIDATE_OUT'];
    if (path != null) {
      File(path).writeAsBytesSync(
        const MakerNativeCompiler().compile(input(192, 490)).bytes,
      );
    }
  });
}
