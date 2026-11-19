import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/native_candidate_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_candidate_preflight.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';

void main() {
  NativeSceneInput scene() {
    NativeRgbaImage image(int w, int h) =>
        NativeRgbaImage(width: w, height: h, rgba: Uint8List(w * h * 4));
    return NativeSceneInput(
      width: 336,
      height: 480,
      id: '123456789',
      name: 'Offline only',
      background: image(336, 480),
      preview: image(2, 2),
    );
  }

  final candidate = const NativeCandidateCompiler().compile(
    scene(),
    runtimeId: '993456789012',
    runtimeVersionCode: 65536,
    requireIndexedPalette: true,
  );
  NativeCandidatePreflightReport check({
    String? id,
    int? version,
    int? size,
    String? hash,
    String model = 'M2401B1',
    String firmware = '3.1.190',
  }) => NativeCandidatePreflight.inspect(
    candidate.bytes,
    requestId: id ?? candidate.inspection.id,
    requestVersionCode: version ?? candidate.inspection.runtimeVersionCode,
    requestSize: size ?? candidate.bytes.length,
    requestSha256: hash ?? sha256.convert(candidate.bytes).toString(),
    targetModel: model,
    targetFirmware: firmware,
  );

  test(
    'consistent bytes and observed target still never authorize installation',
    () {
      final before = Uint8List.fromList(candidate.bytes);
      final report = check();
      expect(report.transportMetadataConsistent, isTrue);
      expect(report.runtimeId, '993456789012');
      expect(report.runtimeVersionCode, 65536);
      expect(report.deviceInstallAvailable, isFalse);
      expect(report.deviceValidated, isFalse);
      expect(report.unresolvedGates, isNotEmpty);
      expect(candidate.bytes, before);
    },
  );
  test(
    'proposed ID rewriting, version, size and hash mismatches are independent',
    () {
      expect(check(id: '993456789013').inconsistencies, [
        'runtime_request_id_mismatch',
      ]);
      expect(check(version: 0).inconsistencies, [
        'runtime_request_version_mismatch',
      ]);
      expect(check(size: candidate.bytes.length + 1).inconsistencies, [
        'runtime_request_size_mismatch',
      ]);
      expect(check(hash: 'a' * 64).inconsistencies, [
        'runtime_request_sha256_mismatch',
      ]);
      final combined = check(
        id: 'other',
        version: 0,
        size: 0,
        hash: 'invalid',
        model: 'n66',
      );
      expect(combined.inconsistencies, hasLength(5));
      expect(combined.deviceInstallAvailable, isFalse);
    },
  );
  test(
    'firmware scope is observation only and other versions are not certified',
    () {
      for (final firmware in ['', '3.1.191', '3.1.190 ']) {
        expect(check(firmware: firmware).inconsistencies, [
          'outside_observed_model_firmware_scope',
        ]);
      }
      expect(check(model: 'M2401B1NFC').transportMetadataConsistent, isFalse);
    },
  );
  test('old zero-version research file differs from fixed prepare 65536', () {
    final old = const NativeCandidateCompiler().compile(scene());
    final report = NativeCandidatePreflight.inspect(
      old.bytes,
      requestId: old.inspection.id,
      requestVersionCode: 65536,
      requestSize: old.bytes.length,
      requestSha256: sha256.convert(old.bytes).toString(),
      targetModel: 'M2401B1',
      targetFirmware: '3.1.190',
    );
    expect(report.inconsistencies, ['runtime_request_version_mismatch']);
    expect(report.deviceInstallAvailable, isFalse);
  });
}
