import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_candidate_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_candidate_preflight.dart';
import 'package:oronbox/src/features/maker/compiler/smart_band_image_codec.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);
  test(
    'compile an isolated compressed n67 two-number research candidate',
    () async {
      final template = WatchfaceProject.create(
        profile: MakerDeviceProfiles.band9Pro,
        name: 'Band 9 Pro minimal clock research',
      );
      final project = template.copyWith(
        components: template.components
            .where((c) => c.type != MakerComponentType.date)
            .toList(),
      );
      final scene = await MakerSceneRasterizer.rasterize(
        project,
        nativeId: '123456789',
      );
      final result = const NativeCandidateCompiler().compile(
        scene,
        compress: true,
        runtimeId: '993456789012',
        runtimeVersionCode: 65536,
        requireIndexedPalette: true,
        listLengthConvention: SmartBandListLengthConvention.excludesTable,
      );
      expect(result.deviceValidated, isFalse);
      expect(result.experimental, isTrue);
      expect(result.inspection.width, 336);
      expect(result.inspection.height, 480);
      expect(result.inspection.id, '993456789012');
      expect(result.inspection.runtimeVersionCode, 65536);
      expect(
        result.inspection.resources.every(
          (r) => result.bytes[r.offset] == 0x10,
        ),
        isTrue,
      );
      expect(result.inspection.numbers.map((n) => n.source), [
        'hour',
        'minute',
      ]);
      expect(result.inspection.numbers.every((n) => n.leadingZero), isTrue);
      expect(result.inspection.numbers.every((n) => n.digits == 2), isTrue);
      final sourceImages = <List<NativeRgbaImage>>[
        [scene.preview],
        for (final single in scene.singles) [single],
        for (final number in scene.numbers) number.digits,
      ];
      expect(result.inspection.resources.length, sourceImages.length);
      for (var i = 0; i < sourceImages.length; i++) {
        final actual = result.inspection.resources[i].frames;
        expect(actual.length, sourceImages[i].length);
        for (var j = 0; j < actual.length; j++) {
          expect(actual[j].rgba, orderedEquals(sourceImages[i][j].rgba));
        }
      }
      final preflight = NativeCandidatePreflight.inspect(
        result.bytes,
        requestId: result.inspection.id,
        requestVersionCode: result.inspection.runtimeVersionCode,
        requestSize: result.bytes.length,
        requestSha256: sha256.convert(result.bytes).toString(),
        targetModel: 'M2401B1',
        targetFirmware: '3.1.190',
      );
      expect(preflight.transportMetadataConsistent, isTrue);
      expect(preflight.deviceInstallAvailable, isFalse);
      final manifest = <String, Object?>{
        'profile': project.profile.id,
        'width': scene.width,
        'height': scene.height,
        'runtimeId': result.inspection.id,
        'runtimeVersionCode': result.inspection.runtimeVersionCode,
        'requireIndexedPalette': true,
        'sourceFrameSha256': [
          for (final frames in sourceImages)
            [for (final image in frames) sha256.convert(image.rgba).toString()],
        ],
        'preflightConsistent': preflight.transportMetadataConsistent,
        'deviceInstallAvailable': preflight.deviceInstallAvailable,
        'unresolvedGates': preflight.unresolvedGates,
        'inputHourMinute': scene.numbers
            .map(
              (n) => {
                'source': n.source,
                'count': n.count,
                'leadingZero': n.leadingZero,
                'alignment': n.align,
                'x': n.x,
                'y': n.y,
              },
            )
            .toList(),
        'numbers': result.inspection.numbers
            .map(
              (n) => {
                'source': n.source,
                'digits': n.digits,
                'leadingZero': n.leadingZero,
                'alignment': n.alignment,
                'x': n.x,
                'y': n.y,
                'listIndex': n.listIndex,
              },
            )
            .toList(),
        'resources': result.inspection.resources
            .map(
              (r) => {
                'type': r.type,
                'id': r.index,
                'offset': r.offset,
                'length': r.length,
                'sign': result.bytes[r.offset],
                'compressed': r.compressed,
                'width': r.frames.first.width,
                'height': r.frames.first.height,
                'frameCount': r.frames.length,
                'frameSha256': r.frames
                    .map((f) => sha256.convert(f.rgba).toString())
                    .toList(),
              },
            )
            .toList(),
        'sha256': sha256.convert(result.bytes).toString(),
        'bytes': result.bytes.length,
        'deviceValidated': result.deviceValidated,
        'fileName': result.fileName,
      };
      final directory = Platform.environment['MAKER_N67_CANDIDATE_DIR'];
      if (directory != null) {
        final out = Directory(directory)..createSync(recursive: true);
        File('${out.path}/band9pro-minimal.named.candidate.bin')
            .writeAsBytesSync(result.bytes);
        File('${out.path}/band9pro-minimal.expected.json').writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(manifest),
        );
      }
    },
  );
}
