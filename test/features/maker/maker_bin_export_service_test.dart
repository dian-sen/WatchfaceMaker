import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';

WatchfaceProject sampleProject(MakerDeviceProfile profile) {
  var project = WatchfaceProject.create(
    profile: profile,
    template: MakerTemplate.blank,
    name: 'Maker sample',
    now: DateTime.utc(2026, 6, 18),
  );
  final specs = [
    (MakerComponentType.time, 50.0, 40.0, 'HH:mm', ''),
    (MakerComponentType.date, 150.0, 18.0, 'yyyy-MM-dd', ''),
    (MakerComponentType.battery, 230.0, 24.0, '', ''),
    (MakerComponentType.steps, 300.0, 22.0, '', ''),
    (MakerComponentType.text, 380.0, 16.0, '', 'MAKER'),
  ];
  for (final spec in specs) {
    project = project.addComponent(
      MakerComponent.create(
        type: spec.$1,
        profile: profile,
        layer: project.components.length,
      ).copyWith(
        rect: MakerRect(
          x: 12,
          y: spec.$2,
          width: profile.width - 24,
          height: 60,
        ),
        style: MakerStyle(fontSize: spec.$3, color: 0xffb8f283),
        format: spec.$4,
        text: spec.$5,
      ),
    );
  }
  return project;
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
      '${profile.id} build reads the actual BIN and sizes its preview',
      () async {
        final project = sampleProject(profile);
        final result = await MakerBinExportService.build(
          project,
          targetId: profile.id,
          images: const <String, ui.Image>{},
        );
        final inspection = const MakerBinCompiler().inspect(
          result.binary.bytes,
          targetId: profile.id,
        );
        expect(
          result.binary.sha256Hex,
          crypto.sha256.convert(result.binary.bytes).toString(),
        );
        expect(result.binary.deviceValidated, isFalse);
        expect(inspection.decodedScene.width, profile.width);
        expect(inspection.decodedScene.height, profile.height);
        expect(
          inspection.decodedScene.preview.width,
          inspection.target.previewWidth,
        );
        expect(
          inspection.decodedScene.preview.height,
          inspection.target.previewHeight,
        );
        final report =
            jsonDecode(utf8.decode(result.reportJson)) as Map<String, dynamic>;
        expect(report['candidateOnly'], isTrue);
        expect(report['deviceValidated'], isFalse);
        expect(report['target']['id'], profile.id);
        expect(report['candidate']['sha256'], result.binary.sha256Hex);
        for (final pair in [
          (result.previewPng, profile.width, profile.height),
          (
            result.embeddedPreviewPng,
            inspection.target.previewWidth,
            inspection.target.previewHeight,
          ),
        ]) {
          final codec = await ui.instantiateImageCodec(pair.$1);
          final frame = await codec.getNextFrame();
          expect(frame.image.width, pair.$2);
          expect(frame.image.height, pair.$3);
          frame.image.dispose();
          codec.dispose();
        }
        expect(inspection.numbers.map((number) => number.source), [
          'hour',
          'minute',
          'year',
          'month',
          'day',
          'battery',
          'steps',
        ]);
        final output = Platform.environment['MAKER_BIN_SAMPLE_DIR'];
        if (output != null) {
          final directory = Directory('$output/${profile.id}')
            ..createSync(recursive: true);
          final prefix = '${directory.path}/${result.binary.fileName}';
          File(prefix).writeAsBytesSync(result.binary.bytes);
          File('$prefix.preview.png').writeAsBytesSync(result.previewPng);
          File('$prefix.embedded.png')
              .writeAsBytesSync(result.embeddedPreviewPng);
          File('$prefix.report.json').writeAsBytesSync(result.reportJson);
          File('${directory.path}/sample.project.json').writeAsStringSync(
            const JsonEncoder.withIndent('  ').convert(project.toJson()),
          );
        }
        final same = await result.renderPreview(result.previewData);
        expect(same, orderedEquals(result.previewPng));
      },
    );
  }

  test('does not permit target mismatch or unsupported models', () async {
    final p = WatchfaceProject.create(profile: MakerDeviceProfiles.band8Pro);
    await expectLater(
      MakerBinExportService.build(p, targetId: 'band10', images: const {}),
      throwsFormatException,
    );
    await expectLater(
      MakerBinExportService.build(
        WatchfaceProject.create(profile: MakerDeviceProfiles.band9),
        targetId: 'band9',
        images: const {},
      ),
      throwsFormatException,
    );
  });

  test(
    'dynamic decoded preview changes while candidate bytes stay immutable',
    () async {
      final p = WatchfaceProject.create(profile: MakerDeviceProfiles.band8Pro);
      final result = await MakerBinExportService.build(
        p,
        targetId: 'band8pro',
        images: const {},
      );
      final originalHash = result.binary.sha256Hex;
      final png = await result.renderPreview(
        const MakerPreviewData(
          hour: 23,
          minute: 59,
          year: 2025,
          month: 12,
          day: 31,
          battery: 100,
          steps: 999999,
        ),
      );
      expect(png, isNot(orderedEquals(result.previewPng)));
      expect(
        crypto.sha256.convert(result.binary.bytes).toString(),
        originalHash,
      );
      await expectLater(
        result.renderPreview(const MakerPreviewData(hour: 24)),
        throwsFormatException,
      );
    },
  );
}
