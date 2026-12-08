import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_renderer.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_preview_data.dart';

MakerRect _expectedRect(
  MakerRect r,
  MakerDeviceProfile p,
  MakerCanvasAlignment alignment,
) => switch (alignment) {
  MakerCanvasAlignment.left => r.copyWith(x: 0),
  MakerCanvasAlignment.horizontalCenter => r.copyWith(
    x: (p.width - r.width) / 2,
  ),
  MakerCanvasAlignment.right => r.copyWith(x: p.width - r.width),
  MakerCanvasAlignment.top => r.copyWith(y: 0),
  MakerCanvasAlignment.verticalCenter => r.copyWith(
    y: (p.height - r.height) / 2,
  ),
  MakerCanvasAlignment.bottom => r.copyWith(y: p.height - r.height),
};

Future<NativeRgbaImage> _decodePng(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    try {
      final data = (await frame.image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      ))!;
      return NativeRgbaImage(
        width: frame.image.width,
        height: frame.image.height,
        rgba: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  for (final profile in [
    MakerDeviceProfiles.band8Pro,
    MakerDeviceProfiles.band9Pro,
    MakerDeviceProfiles.band10,
  ]) {
    test(
      '${profile.id} six alignments preserve cropped photo, text and dynamic BIN pixels',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'maker-align-bin-',
        );
        ui.Image? decodedPhoto;
        try {
          final repository = MakerProjectRepository(rootDirectory: directory);
          final source = image.Image(width: 32, height: 24);
          for (var y = 0; y < source.height; y++) {
            for (var x = 0; x < source.width; x++) {
              source.setPixelRgba(x, y, x * 8, y * 10, (x + y) * 4, 255);
            }
          }
          final png = Uint8List.fromList(image.encodePng(source));
          var original = await repository.addImage(
            WatchfaceProject.create(
              profile: profile,
              template: MakerTemplate.blank,
              id: 'alignment-${profile.id}',
              name: 'Alignment sample',
              now: DateTime.utc(2026, 11, 30),
            ),
            png,
            fileName: 'gradient.png',
          );
          final asset = original.assets.single;
          final codec = await ui.instantiateImageCodec(png);
          try {
            decodedPhoto = (await codec.getNextFrame()).image;
          } finally {
            codec.dispose();
          }
          final images = {asset.id: decodedPhoto};
          final components = [
            MakerComponent(
              id: 'photo',
              type: MakerComponentType.image,
              layer: 1,
              assetId: asset.id,
              rect: MakerRect(
                x: 10.5,
                y: 80.5,
                width: profile.width - 10.5,
                height: 100.5,
              ),
              crop: const MakerImageCrop(zoom: 1.5, x: .2, y: .8),
            ),
            MakerComponent(
              id: 'label',
              type: MakerComponentType.text,
              layer: 2,
              rect: MakerRect(
                x: 10.5,
                y: 20.5,
                width: profile.width - 10.5,
                height: 32.5,
              ),
              text: 'ALIGN',
              style: const MakerStyle(
                fontSize: 16.25,
                alignment: 'right',
                color: 0xffb8f283,
              ),
            ),
            const MakerComponent(
              id: 'battery',
              type: MakerComponentType.battery,
              layer: 3,
              rect: MakerRect(x: 10.5, y: 240.5, width: 90.5, height: 32.5),
              style: MakerStyle(
                fontSize: 18.25,
                alignment: 'right',
                color: 0xfff2bf83,
              ),
            ),
          ];
          for (final component in components) {
            original = original.addComponent(component);
          }
          const data = MakerPreviewData(battery: 100, second: 59);
          final originalJson = jsonEncode(original.toJson());
          for (final alignment in MakerCanvasAlignment.values) {
            var aligned = original;
            for (final component in components) {
              aligned = aligned.alignComponent(
                component.id,
                alignment: alignment,
              );
              final actual = aligned.components.firstWhere(
                (c) => c.id == component.id,
              );
              expect(actual.toJson(), {
                ...component.toJson(),
                'rect': _expectedRect(
                  component.rect,
                  profile,
                  alignment,
                ).toJson(),
              });
            }
            expect(jsonEncode(original.toJson()), originalJson);
            final result = await MakerBinExportService.build(
              aligned,
              targetId: profile.id,
              images: images,
              previewData: data,
            );
            final decoded = const MakerBinCompiler()
                .inspect(result.binary.bytes, targetId: profile.id)
                .decodedScene;
            expect(decoded.elements, hasLength(3));
            final statics = decoded.elements
                .whereType<NativeSceneImage>()
                .toList();
            expect(statics, hasLength(2));
            for (var i = 0; i < statics.length; i++) {
              final r = _expectedRect(components[i].rect, profile, alignment);
              final resource = statics[i];
              expect(
                (
                  resource.x,
                  resource.y,
                  resource.image.width,
                  resource.image.height,
                ),
                (
                  r.x.round(),
                  r.y.round(),
                  r.right.round() - r.x.round(),
                  r.bottom.round() - r.y.round(),
                ),
              );
              expect(
                resource.x + resource.image.width,
                lessThanOrEqualTo(profile.width),
              );
              expect(
                resource.y + resource.image.height,
                lessThanOrEqualTo(profile.height),
              );
            }
            final battery = decoded.numbers.single;
            final r = _expectedRect(components.last.rect, profile, alignment);
            expect(battery.source, 'battery');
            expect(battery.align, 'right');
            expect(battery.leadingZero, isFalse);
            expect(battery.x, r.right.round());
            expect(
              battery.y,
              r.y.round() +
                  ((r.bottom.round() - r.y.round() - battery.height) / 2)
                      .round(),
            );
            expect(battery.left, greaterThanOrEqualTo(0));
            expect(
              battery.y + battery.height,
              lessThanOrEqualTo(profile.height),
            );
            // Compare the actual BIN preview with the source scene, including crop
            // pixels and dynamic sprites. This is an internal round trip only.
            final scene = await MakerSceneRasterizer.rasterize(
              aligned,
              nativeId: result.binary.inspection.id,
              images: images,
              previewData: data,
            );
            final expected = await NativeSceneRenderer.render(
              scene,
              valueFor: data.sourceValue,
            );
            final actual = await _decodePng(result.previewPng);
            expect(
              (actual.width, actual.height),
              (profile.width, profile.height),
            );
            expect(actual.rgba, orderedEquals(expected.rgba));
            final report = jsonDecode(
              utf8.decode(result.reportJson),
            ) as Map<String, dynamic>;
            expect(report['candidateOnly'], isTrue);
            expect(report['deviceValidated'], isFalse);
            expect(
              report['candidate']['sha256'],
              crypto.sha256.convert(result.binary.bytes).toString(),
            );
            final portable = await repository.exportProjectJson(aligned);
            final reopened = await repository.importProject(portable);
            expect(
              reopened.components.map((c) => c.toJson()).toList(),
              aligned.components.map((c) => c.toJson()).toList(),
            );
            expect(
              await repository.readAsset(reopened, reopened.assets.single.id),
              png,
            );
            final output = Platform.environment['MAKER_ALIGNMENT_SAMPLE_DIR'];
            if (output != null) {
              final samples = Directory(
                '$output/${profile.id}/${alignment.name}',
              )..createSync(recursive: true);
              final prefix = '${samples.path}/${result.binary.fileName}';
              File(prefix).writeAsBytesSync(result.binary.bytes);
              File('$prefix.preview.png').writeAsBytesSync(result.previewPng);
              File('$prefix.embedded.png')
                  .writeAsBytesSync(result.embeddedPreviewPng);
              File('$prefix.report.json').writeAsBytesSync(result.reportJson);
              File('${samples.path}/sample.project.json')
                  .writeAsBytesSync(portable);
            }
          }
        } finally {
          decodedPhoto?.dispose();
          await directory.delete(recursive: true);
        }
      },
    );
  }

  test('alignment keeps subpixel editing sizes without weakening native export limits', () async {
    final project =
        WatchfaceProject.create(
          profile: MakerDeviceProfiles.band10,
          template: MakerTemplate.blank,
        ).addComponent(
          const MakerComponent(
            id: 'tiny',
            type: MakerComponentType.text,
            text: 'I',
            rect: MakerRect(x: 2, y: 3, width: .5, height: 20),
            style: MakerStyle(fontSize: 8),
          ),
        );
    for (final alignment in MakerCanvasAlignment.values) {
      final aligned = project.alignComponent('tiny', alignment: alignment);
      expect(aligned.components.last.rect.width, .5);
      await expectLater(
        MakerSceneRasterizer.rasterize(aligned, nativeId: '123456789'),
        throwsFormatException,
      );
    }
  });
}
