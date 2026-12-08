import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/compiler/maker_project_scene_adapter.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_renderer.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_preview_data.dart';

WatchfaceProject secondsProject(MakerDeviceProfile profile) {
  var project = WatchfaceProject.create(
    profile: profile,
    template: MakerTemplate.blank,
    id: 'seconds-sample',
    name: 'Seconds sample',
    now: DateTime.utc(2026, 11, 30),
  );
  for (final spec in [
    (MakerComponentType.time, 'clock', 'HH:mm:ss', 56.0),
    (MakerComponentType.seconds, 'seconds', '', 156.0),
  ]) {
    project = project.addComponent(
      MakerComponent.create(type: spec.$1, profile: profile).copyWith(
        id: spec.$2,
        format: spec.$3,
        rect: MakerRect(
          x: 12,
          y: spec.$4,
          width: profile.width - 24,
          height: 48,
        ),
        style: const MakerStyle(fontSize: 24, color: 0xffb8f283),
      ),
    );
  }
  return project;
}

Future<Uint8List> rgba(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  try {
    final frame = await codec.getNextFrame();
    try {
      final bytes = (await frame.image.toByteData())!;
      return Uint8List.fromList(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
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

  test(
    'second samples keep leading zero, clock format and valid boundaries',
    () {
      expect(const MakerPreviewData().second, 0);
      final p = secondsProject(MakerDeviceProfiles.band9Pro);
      final clock = p.components.firstWhere((c) => c.id == 'clock');
      final seconds = p.components.firstWhere((c) => c.id == 'seconds');
      for (final value in [0, 8, 9, 58, 59]) {
        final data = MakerPreviewData(hour: 23, minute: 59, second: value);
        data.validate();
        expect(data.sourceValue('second'), value);
        final label = value.toString().padLeft(2, '0');
        expect(data.dateTime.second, value);
        expect(data.text(MakerComponentType.seconds), label);
        expect(seconds.displayText(now: data.dateTime), label);
        expect(clock.displayText(now: data.dateTime), '23:59:$label');
        expect(
          clock.copyWith(format: 'HH:mm').displayText(now: data.dateTime),
          '23:59',
        );
      }
      for (final value in [-1, 60]) {
        expect(
          () => MakerPreviewData(second: value).validate(),
          throwsFormatException,
        );
      }
      expect(
        () => const MakerPreviewData().sourceValue('unknown'),
        throwsArgumentError,
      );
      final definition = NativeSources.values['second']!;
      expect(definition.code, '1811');
      expect(definition.digits, 2);
      expect(definition.maximum, 59);
    },
  );

  test('seconds and formatted clocks survive copy, history, save and portable imports', () async {
    final directory = await Directory.systemTemp.createTemp('maker-seconds-');
    try {
      final original = secondsProject(MakerDeviceProfiles.band9Pro);
      final history = ProjectHistory(original);
      final copied = history.apply(
        original.duplicateComponent('seconds', newId: 'seconds-copy'),
      );
      expect(copied.components.last.type, MakerComponentType.seconds);
      expect(history.undo(), same(original));
      expect(history.redo(), same(copied));
      final repository = MakerProjectRepository(rootDirectory: directory);
      await repository.save(copied);
      final reopened = (await repository.load(copied.id))!;
      expect(reopened.toJson(), copied.toJson());
      for (final bytes in [
        await repository.exportProject(copied),
        await repository.exportProjectJson(copied),
      ]) {
        final imported = await repository.importProject(bytes);
        expect(
          imported.components.map((c) => c.toJson()).toList(),
          copied.components.map((c) => c.toJson()).toList(),
        );
      }
      final seconds = copied.components.last;
      expect(
        () => MakerComponent.fromJson({...seconds.toJson(), 'format': 'ss'}),
        throwsFormatException,
      );
      final oldClock = copied.components
          .firstWhere((c) => c.id == 'clock')
          .copyWith(format: 'HH:mm');
      expect(MakerComponent.fromJson(oldClock.toJson()).format, 'HH:mm');
      expect(MakerProjectSceneAdapter.sources(oldClock), ['hour', 'minute']);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test(
    'invalid seconds are rejected before rasterization and decoded rendering',
    () async {
      final p = secondsProject(MakerDeviceProfiles.band8Pro);
      final scene = await MakerSceneRasterizer.rasterize(
        p,
        nativeId: '123456789',
      );
      for (final value in [-1, 60]) {
        final data = MakerPreviewData(second: value);
        await expectLater(
          MakerSceneRasterizer.rasterize(
            p,
            nativeId: '123456789',
            previewData: data,
          ),
          throwsFormatException,
        );
        await expectLater(
          NativeSceneRenderer.render(scene, valueFor: data.sourceValue),
          throwsFormatException,
        );
      }
    },
  );

  for (final profile in [
    MakerDeviceProfiles.band8Pro,
    MakerDeviceProfiles.band9Pro,
    MakerDeviceProfiles.band10,
  ]) {
    test(
      '${profile.id} BIN retains two dynamic second widgets and exact decoded pixels',
      () async {
        final project = secondsProject(profile);
        final result = await MakerBinExportService.build(
          project,
          targetId: profile.id,
          images: const {},
          previewData: const MakerPreviewData(second: 8),
        );
        final hash = crypto.sha256.convert(result.binary.bytes).toString();
        final report =
            jsonDecode(utf8.decode(result.reportJson)) as Map<String, dynamic>;
        final inspection = const MakerBinCompiler().inspect(
          result.binary.bytes,
          targetId: profile.id,
        );
        final decoded = inspection.decodedScene;
        final bytes = ByteData.sublistView(result.binary.bytes);
        final numberTable = bytes.getUint32(0xb4 + 7 * 8, Endian.little);
        for (final index in [2, 3]) {
          final property = bytes.getUint32(
            numberTable + index * 16 + 8,
            Endian.little,
          );
          expect(result.binary.bytes.sublist(property, property + 3), [
            0x18,
            0x11,
            2,
          ]);
          expect(result.binary.bytes[property + 3] & 4, 4);
        }
        final second = decoded.numbers.last;
        expect(
          () => NativeSceneNumber(
            x: second.x,
            y: second.y,
            source: 'second',
            digits: second.digits,
            unit: second.digits.first,
          ),
          throwsFormatException,
        );
        expect(inspection.numbers.map((n) => n.source), [
          'hour',
          'minute',
          'second',
          'second',
        ]);
        expect(
          decoded.numbers
              .where((n) => n.source == 'second')
              .map((n) => n.count),
          [2, 2],
        );
        expect(
          decoded.numbers
              .where((n) => n.source == 'second')
              .every((n) => n.leadingZero && n.unit == null),
          isTrue,
        );
        expect(decoded.elements.whereType<NativeSceneImage>(), hasLength(2));
        expect(result.binary.sha256Hex, hash);
        expect(report['candidateOnly'], isTrue);
        expect(report['deviceValidated'], isFalse);
        expect(report['previewSample']['second'], 8);
        expect(
          report['numericWidgets']
              .where((dynamic n) => n['source'] == 'second')
              .length,
          2,
        );
        final originalEmbedded = Uint8List.fromList(result.embeddedPreviewPng);
        final previews = <int, Uint8List>{};
        final pixelHashes = <String>{};
        for (final value in [0, 8, 9, 58, 59]) {
          final data = MakerPreviewData(second: value);
          final png = await result.renderPreview(data);
          final actual = await rgba(png);
          final expected = await NativeSceneRenderer.render(
            decoded,
            valueFor: data.sourceValue,
          );
          expect(actual, orderedEquals(expected.rgba));
          pixelHashes.add(crypto.sha256.convert(actual).toString());
          previews[value] = png;
        }
        expect(pixelHashes, hasLength(5));
        expect(previews[8], orderedEquals(result.previewPng));
        expect(crypto.sha256.convert(result.binary.bytes).toString(), hash);
        expect(result.embeddedPreviewPng, orderedEquals(originalEmbedded));
        final output = Platform.environment['MAKER_SECONDS_SAMPLE_DIR'];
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
          for (final entry in previews.entries) {
            File('$prefix.second-${entry.key.toString().padLeft(2, '0')}.png')
                .writeAsBytesSync(entry.value);
          }
        }
      },
    );
  }
}
