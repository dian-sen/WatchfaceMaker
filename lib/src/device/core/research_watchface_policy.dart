import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:oronbox/src/core/storage/data_archive.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_candidate_inspector.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_inspector.dart';

/// These exact structural profiles are still research-only, regardless of name
/// or an ID override, including the already supported root MWZ container.
/// This is NOT a general device classifier or proof of provenance. Unknown
/// bytes still need their own validation; failure to match here is never an
/// install permit.
void rejectKnownResearchWatchface(List<int> input, {String? fileName}) {
  final name = (fileName ?? '').toLowerCase();
  if (name.endsWith('.experimental.face') || name.endsWith('.candidate.bin')) {
    throw const FormatException(
      'Research watchface cannot enter an install queue',
    );
  }
  final wrappedRuntime = _supportedMwzRuntime(input);
  if (wrappedRuntime != null) {
    // The extracted resource has Vela magic, so this is a single bounded layer,
    // not a recursive search through arbitrary third-party ZIP/RPK assets.
    rejectKnownResearchWatchface(wrappedRuntime);
    return;
  }
  if (input.length < 0x100 || input.length > 16 * 1024 * 1024) return;
  if (input[0] != 0x5a ||
      input[1] != 0xa5 ||
      input[2] != 0x34 ||
      input[3] != 0x12) {
    return;
  }
  if (input is! Uint8List && input.any((byte) => byte < 0 || byte > 255)) {
    return;
  }
  final bytes = input is Uint8List ? input : Uint8List.fromList(input);
  bool matchesResearch(Uint8List candidate) {
    try {
      NativeCandidateInspector.inspect(candidate);
      return true;
    } on FormatException {
      // The legacy Maker subset is a different exact structural profile.
    }
    try {
      NativeSceneInspector.inspect(candidate);
      return true;
    } on FormatException {
      // Model-specific compressed candidates use another exact profile.
    }
    for (final target in MakerBinTarget.all.where(
      (target) => target.canRecognize,
    )) {
      try {
        MakerBinInspector.inspect(candidate, targetId: target.id);
        return true;
      } on FormatException {
        // Different model, unsupported component, or malformed resource.
      }
    }
    return false;
  }

  var knownResearch = matchesResearch(bytes);
  if (!knownResearch) {
    final idField = bytes.sublist(0x28, 0x68);
    final end = idField.indexOf(0);
    final wellFormedId =
        (end == 9 || end == 12) &&
        idField.take(end).every((b) => b >= 48 && b <= 57) &&
        idField.skip(end).every((b) => b == 0);
    if (wellFormedId) {
      // Studio can replace a legacy nine-digit ID with twelve digits. Use a
      // scratch identity only for negative recognition; never modify input,
      // version, properties, resources or any actual transmitted bytes.
      final scratch = Uint8List.fromList(bytes);
      scratch.fillRange(0x28, 0x68, 0);
      scratch.setAll(0x28, '991234567'.codeUnits);
      knownResearch = matchesResearch(scratch);
    }
  }
  if (knownResearch) {
    throw const FormatException(
      'Unverified Maker research runtime is not installable',
    );
  }
}

// Match the same root MWZ shape as ResourcePayloadAnalyzer. Merely carrying a
// resource.bin asset in an ordinary ZIP/RPK is deliberately insufficient.
Uint8List? _supportedMwzRuntime(List<int> input) {
  const maxBytes = 128 * 1024 * 1024;
  const maxFiles = 4096;
  if (input.length < 4 ||
      input.length > maxBytes ||
      input[0] != 0x50 ||
      input[1] != 0x4b ||
      input[2] != 0x03 ||
      input[3] != 0x04) {
    return null;
  }
  if (input is! Uint8List && input.any((byte) => byte < 0 || byte > 255)) {
    return null;
  }
  final bytes = input is Uint8List ? input : Uint8List.fromList(input);
  try {
    // Inspect names cheaply before doing any bounded decompression. Generic
    // application/firmware archives do not enter the research-runtime parser.
    final directory = ZipDirectory()..read(InputMemoryStream(bytes));
    if (directory.fileHeaders.length > maxFiles) return null;
    final names = directory.fileHeaders
        .map((header) => header.filename)
        .toSet();
    const requiredNames = [
      'description.xml',
      'capability.json',
      'resource.bin',
    ];
    if (!requiredNames.every(names.contains)) return null;
    validateDataArchive(bytes, maxBytes: maxBytes, maxFiles: maxFiles);
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = {
      for (final entry in archive)
        if (entry.isFile) entry.name.replaceAll('\\', '/'): entry,
    };
    if (!requiredNames.every(files.containsKey)) return null;
    final runtime = Uint8List.fromList(
      files['resource.bin']!.content as List<int>,
    );
    if (runtime.length < 4 ||
        runtime.length > 16 * 1024 * 1024 ||
        runtime[0] != 0x5a ||
        runtime[1] != 0xa5 ||
        runtime[2] != 0x34 ||
        runtime[3] != 0x12) {
      return null;
    }
    return runtime;
  } catch (_) {
    // Unknown/invalid containers remain the install parser's responsibility;
    // they must not be falsely attributed to this exact research subset.
    return null;
  }
}
