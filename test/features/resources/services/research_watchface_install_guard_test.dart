import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/device/core/research_watchface_policy.dart';
import 'package:oronbox/src/device/core/watchface_install_policy.dart';
import 'package:oronbox/src/features/resources/services/watchface_bin_import.dart';
import 'package:oronbox/src/device/xiaomi/protocol/watchface_install_payload.dart';
import 'package:oronbox/src/features/devices/controllers/device_manager.dart';
import 'package:oronbox/src/features/maker/compiler/native_candidate_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/resources/services/resource_payload_analyzer.dart';
import 'package:oronbox/src/features/resources/services/resource_install_service.dart';

// No notifier initialization or transport is allowed: the final-service policy
// must reject the research file before consulting any device.
class _NoDevice implements DeviceManager {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Device access forbidden in policy test');
}

void main() {
  final rgba = Uint8List(336 * 480 * 4);
  final scene = NativeSceneInput(
    width: 336,
    height: 480,
    id: '993456789',
    name: 'synthetic research',
    background: NativeRgbaImage(width: 336, height: 480, rgba: rgba),
    preview: NativeRgbaImage(width: 336, height: 480, rgba: rgba),
  );
  late List<Uint8List> candidates;
  setUpAll(() {
    candidates = [
      const NativeSceneCompiler().compile(scene).bytes,
      const NativeCandidateCompiler()
          .compile(
            scene,
            runtimeId: '993456789012',
            runtimeVersionCode: 65536,
            requireIndexedPalette: true,
          )
          .bytes,
    ];
  });
  final analyzer = ResourcePayloadAnalyzer();

  test('filename and actual research profiles reject renamed binaries', () {
    expect(
      () => rejectKnownResearchWatchface([], fileName: 'x.experimental.face'),
      throwsFormatException,
    );
    expect(
      () => rejectKnownResearchWatchface([], fileName: 'x.candidate.bin'),
      throwsFormatException,
    );
    for (final bytes in candidates) {
      expect(
        () => analyzer.analyze(fileName: 'renamed.bin', bytes: bytes),
        throwsFormatException,
      );
      expect(
        () => analyzer.analyze(
          fileName: 'renamed.bin',
          bytes: bytes,
          hint: LocalDeviceInstallType.firmware,
        ),
        throwsFormatException,
      );
      expect(
        () => WatchfaceInstallPayload.prepare(
          bytes,
          requestedId: '998888888888',
          generateId: () => '997777777777',
        ),
        throwsFormatException,
      );
    }
  });

  test('Studio confirmed random-ID preparation does not authorize Maker research bytes', () async {
    const replacement = '991234567890';
    for (final source in candidates) {
      final before = Uint8List.fromList(source);
      final prepared = (await prepareWatchfaceBinBytes(
        source,
        'renamed.bin',
        requestRandomId: (_) async => true,
        generateId: () => replacement,
      ))!;
      expect(extractVelaWatchfaceId(prepared), replacement);
      expect(source, orderedEquals(before));
      expect(
        () => analyzer.analyze(fileName: 'renamed.bin', bytes: prepared),
        throwsFormatException,
      );
      final originalPrepared = Uint8List.fromList(prepared);
      expect(
        () => WatchfaceInstallPayload.prepare(
          prepared,
          requestedId: replacement,
          generateId: () => replacement,
        ),
        throwsFormatException,
      );
      expect(prepared, orderedEquals(originalPrepared));
      expect(source, orderedEquals(before));
    }
  });

  test('actual extracted MWZ bytes receive the same policy', () {
    for (final bytes in candidates) {
      final archive = Archive();
      for (final entry in <String, List<int>>{
        'description.xml': utf8.encode(
          '<WatchFace><name>synthetic</name></WatchFace>',
        ),
        'capability.json': utf8.encode('{}'),
        'resource.bin': bytes,
      }.entries) {
        archive.addFile(
          ArchiveFile(entry.key, entry.value.length, entry.value),
        );
      }
      final wrapped = Uint8List.fromList(ZipEncoder().encode(archive));
      expect(
        () => analyzer.analyze(fileName: 'renamed.mwz', bytes: wrapped),
        throwsFormatException,
      );
    }
  });

  test(
    'force type and manually analyzed payload cannot bypass final service',
    () async {
      final service = ResourceInstallService();
      for (final bytes in candidates) {
        for (final type in LocalDeviceInstallType.values) {
          await expectLater(
            service.installForcedPayload(
              type: type,
              fileName: 'renamed.bin',
              bytes: bytes,
              deviceManager: _NoDevice(),
              onProgress: (_) {},
            ),
            throwsFormatException,
          );
          await expectLater(
            service.installAnalyzedPayload(
              analysis: ResourcePayloadAnalysis(
                type: type,
                platform: ResourcePlatform.vela,
                packageKind: ResourcePackageKind.rawPayload,
                payload: bytes,
                evidence: const ['synthetic'],
              ),
              fileName: 'renamed.bin',
              deviceManager: _NoDevice(),
              forcePlatform: true,
              onProgress: (_) {},
            ),
            throwsFormatException,
          );
        }
      }
    },
  );
}
