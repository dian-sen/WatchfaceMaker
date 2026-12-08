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
import 'package:oronbox/src/features/maker/compiler/native_scene_renderer.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_diagnostics.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_preview_data.dart';

Future<NativeRgbaImage> _decode(Uint8List bytes) async {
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

  test('ten templates are editable schema-2 projects with safe geometry on every listed device', () {
    expect(MakerTemplate.values, hasLength(10));
    expect(MakerTemplate.values.map((t) => t.label).toSet(), hasLength(10));
    for (final profile in MakerDeviceProfiles.all) {
      for (final template in MakerTemplate.values) {
        final p = WatchfaceProject.create(profile: profile, template: template);
        final why = '${profile.id}/${template.name}';
        final reopened = WatchfaceProject.fromJson(
          Map<String, dynamic>.from(p.toJson()),
        );
        expect(reopened.toJson(), p.toJson(), reason: why);
        expect(p.schemaVersion, 2);
        expect(
          p.components.where((c) => c.type == MakerComponentType.background),
          hasLength(1),
        );
        final issues = MakerEditorDiagnostics.inspect(p).where(
          (d) =>
              d.severity == MakerDiagnosticSeverity.error ||
              d.code == 'text_overflow',
        );
        expect(
          issues,
          isEmpty,
          reason: '$why: ${issues.map((d) => d.message).join("; ")}',
        );
        for (final c in p.components) {
          expect(c.rect.x, greaterThanOrEqualTo(0), reason: why);
          expect(c.rect.y, greaterThanOrEqualTo(0), reason: why);
          expect(c.rect.right, lessThanOrEqualTo(profile.width), reason: why);
          expect(c.rect.bottom, lessThanOrEqualTo(profile.height), reason: why);
        }
        if (template == MakerTemplate.blank) {
          expect(p.components, hasLength(1));
        }
        if (template == MakerTemplate.secondsClock) {
          expect(
            p.components
                .firstWhere((c) => c.type == MakerComponentType.time)
                .format,
            'HH:mm:ss',
          );
        }
      }
    }
  });

  for (final profile in [
    MakerDeviceProfiles.band8Pro,
    MakerDeviceProfiles.band9Pro,
    MakerDeviceProfiles.band10,
  ]) {
    test(
      '${profile.id} all ten templates persist and produce actual decoded candidate pixels',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'maker-template-bin-',
        );
        ui.Image? photo;
        try {
          final repository = MakerProjectRepository(rootDirectory: dir);
          final source = image.Image(width: 48, height: 64);
          for (var y = 0; y < source.height; y++) {
            for (var x = 0; x < source.width; x++) {
              source.setPixelRgba(x, y, x * 5, y * 4, (x + y) * 2, 255);
            }
          }
          final png = Uint8List.fromList(image.encodePng(source));
          final codec = await ui.instantiateImageCodec(png);
          try {
            photo = (await codec.getNextFrame()).image;
          } finally {
            codec.dispose();
          }
          const data = MakerPreviewData(
            hour: 23,
            minute: 59,
            second: 59,
            year: 2099,
            month: 12,
            day: 31,
            battery: 100,
            steps: 999999,
          );
          for (final template in MakerTemplate.values) {
            var project = WatchfaceProject.create(
              profile: profile,
              template: template,
              name: template.label,
              now: DateTime.utc(2026, 12, 1),
            );
            final images = <String, ui.Image>{};
            if (template.startsWithPhoto) {
              project = await repository.addImage(project, png);
              final bg = project.components.first;
              project = project.updateComponent(
                bg.copyWith(
                  assetId: project.assets.single.id,
                  crop: const MakerImageCrop(zoom: 1.5, x: .2, y: .8),
                ),
              );
              images[project.assets.single.id] = photo;
            }
            await repository.save(project);
            expect(
              (await repository.load(project.id))!.toJson(),
              project.toJson(),
            );
            final portable = await repository.exportProjectJson(project);
            for (final bytes in [
              portable,
              await repository.exportProject(project),
            ]) {
              final imported = await repository.importProject(bytes);
              expect(
                imported.components.map((c) => c.toJson()).toList(),
                project.components.map((c) => c.toJson()).toList(),
              );
              if (project.assets.isNotEmpty) {
                expect(
                  await repository.readAsset(
                    imported,
                    project.assets.single.id,
                  ),
                  png,
                );
              }
            }
            final result = await MakerBinExportService.build(
              project,
              targetId: profile.id,
              images: images,
              previewData: data,
            );
            final decoded = const MakerBinCompiler()
                .inspect(result.binary.bytes, targetId: profile.id)
                .decodedScene;
            final scene = await MakerSceneRasterizer.rasterize(
              project,
              nativeId: result.binary.inspection.id,
              images: images,
              previewData: data,
            );
            final expected = await NativeSceneRenderer.render(
              scene,
              valueFor: data.sourceValue,
            );
            final actual = await _decode(result.previewPng);
            expect(
              (actual.width, actual.height),
              (profile.width, profile.height),
            );
            expect(
              actual.rgba,
              orderedEquals(expected.rgba),
              reason: template.name,
            );
            expect(
              decoded.numbers.map((n) => n.source),
              scene.numbers.map((n) => n.source),
            );
            final report = jsonDecode(
              utf8.decode(result.reportJson),
            ) as Map<String, dynamic>;
            expect(report['candidateOnly'], isTrue);
            expect(report['deviceValidated'], isFalse);
            expect(
              report['candidate']['sha256'],
              crypto.sha256.convert(result.binary.bytes).toString(),
            );
            final output = Platform.environment['MAKER_TEMPLATE_SAMPLE_DIR'];
            if (output != null) {
              final folder = Directory('$output/${profile.id}/${template.name}')
                ..createSync(recursive: true);
              final prefix = '${folder.path}/${result.binary.fileName}';
              File(prefix).writeAsBytesSync(result.binary.bytes);
              File('$prefix.preview.png').writeAsBytesSync(result.previewPng);
              File('$prefix.embedded.png')
                  .writeAsBytesSync(result.embeddedPreviewPng);
              File('$prefix.report.json').writeAsBytesSync(result.reportJson);
              File('${folder.path}/sample.project.json')
                  .writeAsBytesSync(portable);
            }
          }
        } finally {
          photo?.dispose();
          await dir.delete(recursive: true);
        }
      },
    );
  }
}
