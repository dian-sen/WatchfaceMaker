import 'dart:typed_data';

import 'package:oronbox/src/features/maker/compiler/native_candidate_inspector.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_inspector.dart';

/// These exact structural profiles are still research-only, regardless of name
/// or an ID override. This is deliberately conservative and is NOT a general
/// n67 compatibility classifier or proof of provenance. Unknown bytes still
/// need their own validation; failure to match here is never an install permit.
void rejectKnownResearchWatchface(List<int> input, {String? fileName}) {
  final name = (fileName ?? '').toLowerCase();
  if (name.endsWith('.experimental.face') || name.endsWith('.candidate.bin')) {
    throw const FormatException(
      'Research watchface cannot enter an install queue',
    );
  }
  if (input.length < 0x100 || input.length > 16 * 1024 * 1024) return;
  if (input[0] != 0x5a ||
      input[1] != 0xa5 ||
      input[2] != 0x34 ||
      input[3] != 0x12) {
    return;
  }
  final bytes = input is Uint8List ? input : Uint8List.fromList(input);
  var knownResearch = false;
  try {
    NativeCandidateInspector.inspect(bytes);
    knownResearch = true;
  } on FormatException {
    // The legacy Maker subset is a different exact structural profile.
  }
  if (!knownResearch) {
    try {
      NativeSceneInspector.inspect(bytes);
      knownResearch = true;
    } on FormatException {
      // Unknown runtime formats are NOT certified by this negative check.
    }
  }
  if (knownResearch) {
    throw const FormatException(
      'Unverified Maker research runtime is not installable',
    );
  }
}
