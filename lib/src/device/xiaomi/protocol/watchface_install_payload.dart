import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:oronbox/src/device/core/watchface_install_policy.dart';
import 'package:oronbox/src/device/core/research_watchface_policy.dart';

/// Immutable snapshot of the FINAL runtime bytes, after the legacy ID override.
/// This binds protocol metadata, not firmware compatibility or user consent.
final class WatchfaceInstallPayload {
  WatchfaceInstallPayload._(this.bytes, this.id, this.versionCode)
    : sha256Hex = sha256.convert(bytes).toString(),
      md5Bytes = Uint8List.fromList(md5.convert(bytes).bytes)
          .asUnmodifiableView();

  final Uint8List bytes, md5Bytes;
  final String id, sha256Hex;
  final int versionCode;

  factory WatchfaceInstallPayload.prepare(
    List<int> source, {
    required String requestedId,
    required String Function() generateId,
  }) {
    if (source.length < 0x34 ||
        source.length > 16 * 1024 * 1024 ||
        source[0] != 0x5a ||
        source[1] != 0xa5 ||
        source[2] != 0x34 ||
        source[3] != 0x12) {
      throw const FormatException('Invalid bounded Vela watchface header');
    }
    final blocked = restrictedWatchfaceIdFor(
      payload: source,
      identifier: requestedId,
    );
    if (blocked != null) throw WatchfaceInstallBlockedException(blocked);
    rejectKnownResearchWatchface(source);
    final embedded = extractVelaWatchfaceId(source);
    final id = _valid(requestedId)
        ? requestedId
        : _valid(embedded)
        ? embedded!
        : generateId();
    if (!_valid(id)) {
      throw const FormatException('Invalid effective watchface ID');
    }
    if (isRestrictedWatchfaceId(id)) throw WatchfaceInstallBlockedException(id);
    final copy = Uint8List.fromList(source);
    copy.fillRange(0x28, 0x34, 0);
    copy.setAll(0x28, id.codeUnits);
    final version = copy[4] | copy[5] << 8 | copy[6] << 16;
    return WatchfaceInstallPayload._(copy.asUnmodifiableView(), id, version);
  }

  static bool _valid(String? id) =>
      id != null &&
      RegExp(r'^[a-zA-Z0-9_-]{1,12}$').hasMatch(id) &&
      !RegExp(r'^0+$').hasMatch(id);
}
