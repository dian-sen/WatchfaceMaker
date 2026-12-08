import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/device/core/research_watchface_policy.dart';
import 'package:oronbox/src/device/core/watchface_install_policy.dart';
import 'package:oronbox/src/features/resources/services/watchface_bin_import.dart';
import 'package:oronbox/src/device/xiaomi/protocol/watchface_install_payload.dart';
import 'package:oronbox/src/features/devices/controllers/device_manager.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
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

NativeRgbaImage _makerImage(int w, int h, {bool rich = false, int seed = 0}) =>
    NativeRgbaImage(
      width: w,
      height: h,
      rgba: List.generate(w * h * 4, (i) {
        final p = i ~/ 4;
        return switch (i % 4) {
          0 => ((rich ? p : 32) + seed) & 255,
          1 => ((rich ? p ~/ 256 : 64) + seed) & 255,
          2 => ((rich ? p * 11 : 96) + seed) & 255,
          _ => p % 3 == 0 ? 0 : 255,
        };
      }),
    );

NativeSceneInput _makerScene(MakerBinTarget target, {required bool rich}) {
  final size = rich ? 17 : 5;
  return NativeSceneInput(
    width: target.width,
    height: target.height,
    id: '883456789',
    name: 'model research',
    preview: _makerImage(target.previewWidth, target.previewHeight),
    background: _makerImage(target.width, target.height),
    elements: [
      NativeSceneImage(x: 3, y: 3, image: _makerImage(size, size, rich: rich)),
      NativeSceneNumber(
        x: 80,
        y: 50,
        source: 'hour',
        align: 'center',
        digits: List.generate(
          10,
          (i) => _makerImage(size, size, rich: rich, seed: i),
        ),
      ),
    ],
  );
}

Uint8List _zip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _mwz(Uint8List runtime) => _zip({
  'description.xml': utf8.encode(
    '<WatchFace><name>synthetic</name></WatchFace>',
  ),
  'capability.json': utf8.encode('{}'),
  'resource.bin': runtime,
});

// Deliberately unknown to the exact Maker readers: common magic/metadata alone
// must never label a third-party payload as ours or grant it installation.
Uint8List _otherVelaProfile() {
  final bytes = Uint8List(0x100)..setAll(0, [0x5a, 0xa5, 0x34, 0x12]);
  bytes.setAll(4, [3, 2, 1]);
  ByteData.sublistView(bytes).setUint32(0x10, 0x900, Endian.little);
  bytes.setAll(0x28, ascii.encode('881234567'));
  bytes.setAll(0x68, ascii.encode('community profile'));
  return bytes;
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
      for (final target in MakerBinTarget.all.where(
        (target) => target.canExport,
      ))
        for (final rich in [false, true])
          const MakerBinCompiler()
              .compile(_makerScene(target, rich: rich), targetId: target.id)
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
      final wrappedPrepared = _mwz(prepared);
      expect(
        () => rejectKnownResearchWatchface(wrappedPrepared),
        throwsFormatException,
      );
      expect(
        () => analyzer.analyze(fileName: 'renamed.zip', bytes: wrappedPrepared),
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
      final wrapped = _mwz(bytes);
      final before = Uint8List.fromList(wrapped);
      for (final name in [
        'renamed.mwz',
        'ordinary.zip',
        'community.bin',
        'no_extension',
      ]) {
        expect(
          () => rejectKnownResearchWatchface(wrapped, fileName: name),
          throwsFormatException,
        );
        expect(
          () => analyzer.analyze(fileName: name, bytes: wrapped),
          throwsFormatException,
        );
      }
      expect(wrapped, orderedEquals(before));
    }
  });

  test(
    'ordinary Vela metadata is not classified as an exact Maker profile',
    () {
      for (final id in ['881234567', '881234567890']) {
        final bytes = _otherVelaProfile();
        bytes.fillRange(0x28, 0x68, 0);
        bytes.setAll(0x28, ascii.encode(id));
        final before = Uint8List.fromList(bytes);
        expect(
          () => rejectKnownResearchWatchface(bytes, fileName: 'community.bin'),
          returnsNormally,
        );
        final analysis = analyzer.analyze(
          fileName: 'community.face',
          bytes: bytes,
        );
        expect(analysis?.type, LocalDeviceInstallType.watchface);
        expect(analysis?.payload, same(bytes));
        expect(bytes, orderedEquals(before));
      }
    },
  );

  test('ordinary MWZ preserves a non-Maker resource without research classification', () {
    final runtime = _otherVelaProfile(), wrapped = _mwz(_otherVelaProfile());
    final before = Uint8List.fromList(wrapped);
    expect(
      () => rejectKnownResearchWatchface(wrapped, fileName: 'community.mwz'),
      returnsNormally,
    );
    final analysis = analyzer.analyze(
      fileName: 'community.zip',
      bytes: wrapped,
    );
    expect(analysis?.type, LocalDeviceInstallType.watchface);
    expect(analysis?.packageKind, ResourcePackageKind.velaWatchfaceProject);
    expect(analysis?.payload, orderedEquals(runtime));
    expect(wrapped, orderedEquals(before));
  });

  test('ordinary RPK assets are not recursively mistaken for a root MWZ', () {
    final rpk = _zip({
      'manifest.json': utf8.encode(
        jsonEncode({'package': 'org.community.demo'}),
      ),
      'resource.bin': candidates.last,
      'assets/resource.bin': candidates.last,
    });
    expect(
      () => rejectKnownResearchWatchface(rpk, fileName: 'community.rpk'),
      returnsNormally,
    );
    final analysis = analyzer.analyze(fileName: 'community.rpk', bytes: rpk);
    expect(analysis?.type, LocalDeviceInstallType.app);
    expect(analysis?.payload, same(rpk));
  });

  test(
    'incomplete and malformed ZIPs remain unknown to this negative policy',
    () {
      final incomplete = _zip({
        'description.xml': utf8.encode('<WatchFace/>'),
        'resource.bin': candidates.last,
      });
      final malformed = Uint8List(0x100)..setAll(0, [0x50, 0x4b, 0x03, 0x04]);
      for (final bytes in [incomplete, malformed]) {
        expect(
          () => rejectKnownResearchWatchface(bytes, fileName: 'unknown.zip'),
          returnsNormally,
        );
        expect(analyzer.analyze(fileName: 'unknown.zip', bytes: bytes), isNull);
      }
    },
  );

  test(
    'non-byte List values are not coerced into a recognized Maker binary',
    () {
      final invalid = candidates.last.toList()..[0x14] = 256;
      expect(
        () => rejectKnownResearchWatchface(invalid, fileName: 'unknown.bin'),
        returnsNormally,
      );
    },
  );

  test(
    'force type and manually analyzed payload cannot bypass final service',
    () async {
      final service = ResourceInstallService();
      for (final bytes in [...candidates, ...candidates.map(_mwz)]) {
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
          for (final platform in ResourcePlatform.values) {
            await expectLater(
              service.installAnalyzedPayload(
                analysis: ResourcePayloadAnalysis(
                  type: type,
                  platform: platform,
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
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
