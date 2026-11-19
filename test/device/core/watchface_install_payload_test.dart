import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/device/core/watchface_install_policy.dart';
import 'package:oronbox/src/device/xiaomi/protocol/watchface_install_payload.dart';

Uint8List fixture(String id) => Uint8List(0x100)
  ..setAll(0, [0x5a, 0xa5, 0x34, 0x12, 3, 2, 1])
  ..setAll(0x28, ascii.encode(id));

void main() {
  WatchfaceInstallPayload prepare(
    Uint8List bytes, {
    String id = '991234567890',
  }) => WatchfaceInstallPayload.prepare(
    bytes,
    requestedId: id,
    generateId: () => '998888888888',
  );

  test(
    'immutable snapshot binds effective bytes not mutable caller buffer',
    () {
      final input = fixture('993456789012');
      final before = Uint8List.fromList(input);
      final payload = prepare(input);
      expect(input, before);
      expect(payload.id, '991234567890');
      expect(ascii.decode(payload.bytes.sublist(0x28, 0x34)), payload.id);
      expect(payload.versionCode, 66051);
      expect(payload.sha256Hex, sha256.convert(payload.bytes).toString());
      expect(payload.md5Bytes, md5.convert(payload.bytes).bytes);
      expect(payload.sha256Hex, isNot(sha256.convert(input).toString()));
      input.fillRange(0, input.length, 0);
      expect(payload.bytes[0], 0x5a);
      expect(() => payload.bytes[0] = 0, throwsUnsupportedError);
      expect(() => payload.md5Bytes[0] = 0, throwsUnsupportedError);
    },
  );

  test('short effective ID clears stale longer ID bytes', () {
    final payload = prepare(fixture('993456789012'), id: '987654321');
    expect(payload.bytes.sublist(0x31, 0x34), [0, 0, 0]);
    expect(extractVelaWatchfaceId(payload.bytes), '987654321');
  });

  test('fallback preserves embedded ID or generates only when needed', () {
    expect(prepare(fixture('993456789012'), id: '').id, '993456789012');
    expect(prepare(fixture('000000000000'), id: '').id, '998888888888');
  });

  test('restricted source or override refuses normalization', () {
    expect(
      () => prepare(fixture('120917344232')),
      throwsA(isA<WatchfaceInstallBlockedException>()),
    );
    expect(
      () => prepare(fixture('993456789012'), id: '120917344232'),
      throwsA(isA<WatchfaceInstallBlockedException>()),
    );
    expect(
      () => WatchfaceInstallPayload.prepare(
        fixture('000000000000'),
        requestedId: '',
        generateId: () => '120917344232',
      ),
      throwsA(isA<WatchfaceInstallBlockedException>()),
    );
  });

  test('bad magic truncated and oversized buffers rejected before copying', () {
    expect(() => prepare(Uint8List(4)), throwsFormatException);
    expect(() => prepare(Uint8List(0x34)), throwsFormatException);
    expect(
      () => prepare(Uint8List(16 * 1024 * 1024 + 1)),
      throwsFormatException,
    );
  });
}
