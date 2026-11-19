// Offline consistency evidence only. Never authorizes a Bluetooth upload.
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'native_candidate_inspector.dart';

final class NativeCandidatePreflightReport {
  NativeCandidatePreflightReport._({
    required this.runtimeId,
    required this.runtimeVersionCode,
    required this.byteLength,
    required this.sha256Hex,
    required List<String> inconsistencies,
  }) : inconsistencies = List.unmodifiable(inconsistencies);

  final String runtimeId, sha256Hex;
  final int runtimeVersionCode, byteLength;
  final List<String> inconsistencies;
  bool get transportMetadataConsistent => inconsistencies.isEmpty;
  // Consistent metadata is not firmware acceptance or informed device consent.
  bool get deviceInstallAvailable => false;
  bool get deviceValidated => false;
  List<String> get unresolvedGates => const [
    'exact_target_and_test_id_absence_unverified',
    'accepted_nonrestricted_local_import_control_missing',
    'runtime_grammar_and_firmware_acceptance_unverified',
    'restore_route_not_validated',
    'single_attempt_consent_not_bound_to_actual_payload',
  ];
}

abstract final class NativeCandidatePreflight {
  /// Compare ORIGINAL candidate bytes to proposed transport metadata. Does not
  /// normalize IDs, edit bytes, queue operations, connect, or send anything.
  static NativeCandidatePreflightReport inspect(
    List<int> input, {
    required String requestId,
    required int requestVersionCode,
    required int requestSize,
    required String requestSha256,
    required String targetModel,
    required String targetFirmware,
  }) {
    final runtime = NativeCandidateInspector.inspect(input);
    final bytes = Uint8List.fromList(input);
    final digest = sha256.convert(bytes).toString();
    final errors = <String>[];
    if (requestId != runtime.id) errors.add('runtime_request_id_mismatch');
    if (requestVersionCode != runtime.runtimeVersionCode) {
      errors.add('runtime_request_version_mismatch');
    }
    if (requestSize != bytes.length) {
      errors.add('runtime_request_size_mismatch');
    }
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(requestSha256) ||
        requestSha256 != digest) {
      errors.add('runtime_request_sha256_mismatch');
    }
    if (targetModel != 'M2401B1' || targetFirmware != '3.1.190') {
      errors.add('outside_observed_model_firmware_scope');
    }
    return NativeCandidatePreflightReport._(
      runtimeId: runtime.id,
      runtimeVersionCode: runtime.runtimeVersionCode,
      byteLength: bytes.length,
      sha256Hex: digest,
      inconsistencies: errors,
    );
  }
}
