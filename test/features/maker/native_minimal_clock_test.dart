import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_inspector.dart';
import 'package:oronbox/src/features/maker/compiler/smart_band_image_codec.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);
  test(
    'minimum clock keeps dynamic hour minute references and image bytes',
    () async {
      for (final profile in MakerDeviceProfiles.all) {
        final template = WatchfaceProject.create(profile: profile);
        final project = template.copyWith(
          name: 'Minimal clock research',
          components: template.components
              .where((c) => c.type != MakerComponentType.date)
              .toList(),
        );
        final scene = await MakerSceneRasterizer.rasterize(
          project,
          nativeId: '123456789',
        );
        final result = const NativeSceneCompiler().compile(scene);
        expect(result.deviceValidated, isFalse);
        expect(result.experimental, isTrue);
        final report = NativeSceneInspector.inspect(result.bytes);
        expect(report.numbers.map((n) => n.source), ['hour', 'minute']);
        final data = ByteData.sublistView(result.bytes);
        final widgetTable = data.getUint32(0xec, Endian.little);
        final listTable = data.getUint32(0xcc, Endian.little);
        final imageTable = data.getUint32(0xc4, Endian.little);
        for (var i = 0; i < 2; i++) {
          final widget = data.getUint32(
            widgetTable + i * 16 + 8,
            Endian.little,
          );
          expect(result.bytes.sublist(widget, widget + 4), [
            i == 0 ? 0x08 : 0x10,
            0x11,
            2,
            0x15,
          ]);
          expect(result.bytes[widget + 8], i);
          expect(result.bytes[widget + 11], 3);
          expect(report.numbers[i].leadingZero, isTrue);
          expect(report.numbers[i].listIndex, i);
          final offset = data.getUint32(listTable + i * 16 + 8, Endian.little);
          final length = data.getUint32(listTable + i * 16 + 12, Endian.little);
          final frames = SmartBandImageCodec.decodeList(
            result.bytes.sublist(offset, offset + length),
          );
          expect(frames.length, 10);
          for (var digit = 0; digit < 10; digit++) {
            expect(frames[digit].rgba, scene.numbers[i].digits[digit].rgba);
          }
        }
        for (var i = 0; i < scene.singles.length; i++) {
          final offset = data.getUint32(imageTable + i * 16 + 8, Endian.little);
          final length = data.getUint32(
            imageTable + i * 16 + 12,
            Endian.little,
          );
          final image = SmartBandImageCodec.decodeImage(
            result.bytes.sublist(offset, offset + length),
          );
          expect(image.rgba, scene.singles[i].rgba);
        }
        expect(data.getUint16(0x1c, Endian.little), 1);
        expect(data.getUint16(0x1e, Endian.little), 1);
        final directory = Platform.environment['MAKER_MINIMAL_RESEARCH_DIR'];
        if (directory != null) {
          final out = Directory(directory)..createSync(recursive: true);
          File('${out.path}/${profile.id}-minimal.experimental.face')
              .writeAsBytesSync(result.bytes);
        }
      }
    },
  );
}
