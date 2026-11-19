import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/device/core/device_state.dart';
import 'package:oronbox/src/device/xiaomi/protocol/commands/xiaomi_request_pool.dart';
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear.pb.dart'
    as pb;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_mass.pb.dart'
    as mass;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_common.pbenum.dart'
    as common;
import 'package:oronbox/src/device/xiaomi/protocol/packet/mass_packet.dart';
import 'package:oronbox/src/device/xiaomi/protocol/transport/mass_transfer.dart';
import 'package:oronbox/src/device/xiaomi/protocol/transport/xiaomi_sar_controller.dart';

// Real MASS preparation/fragmentation, fake SAR: never touches Bluetooth.
class _Sar extends XiaomiSarController {
  _Sar()
    : super(
        onSend: (_) async => throw StateError('Radio forbidden'),
        onData: (_) {},
      );
  final batches = <List<Uint8List>>[];
  final acked = <int>{};
  void Function()? onBatch;
  int next = 0;
  int aborts = 0;
  @override
  int get txWindowSize => 1;
  @override
  List<int> enqueueBatch(List<Uint8List> payloads) {
    batches.add(payloads.map(Uint8List.fromList).toList());
    final seqs = [for (final _ in payloads) next++];
    acked.addAll(seqs);
    onBatch?.call();
    return seqs;
  }

  @override
  bool isAcked(int seq) => acked.contains(seq);
  @override
  void markAckConsumed(int seq) => acked.remove(seq);
  @override
  void abortPendingTransmissions([Object? reason]) {
    aborts++;
    super.abortPendingTransmissions(reason);
  }
}

void main() {
  late _Sar sar;
  late XiaomiRequestPool pool;
  late MassTransfer transfer;
  late Uint8List bytes;
  late mass.PrepareResponse reply;
  late List<pb.WearPacket> requests;
  late bool targetValid;
  setUp(() {
    sar = _Sar();
    bytes = Uint8List.fromList(List.generate(1024, (i) => i & 255));
    reply = mass.PrepareResponse(
      dataId: md5.convert(bytes).bytes,
      prepareStatus: common.PrepareStatus.READY,
      expectedSliceLength: 64,
    );
    requests = [];
    targetValid = true;
    pool = XiaomiRequestPool(
      sendPacket: (packet) async {
        requests.add(packet.deepCopy());
        pool.onPacket(
          pb.WearPacket(
            type: pb.WearPacket_Type.MASS,
            id: mass.Mass_MassID.PREPARE.value,
            mass: mass.Mass(prepareResponse: reply),
          ),
        );
      },
    );
    transfer = MassTransfer(
      sendPbPacket: (_) async => throw StateError('No extra packet expected'),
      sar: sar,
      requestPool: pool,
      deviceAddr: 'synthetic-device',
      config: const MassConfig(maxBatchParts: 1),
    );
  });
  tearDown(() {
    pool.clear();
    sar.stop();
  });
  Future<void> send() => transfer.sendFileWithKnownSliceLength(
    fileData: bytes,
    dataType: MassDataType.watchface,
    validateTransfer: () {
      if (!targetValid) {
        throw const ProtocolException('Synthetic target switched');
      }
    },
  );

  test(
    'MASS prepare describes exact bytes and acknowledged chunks finish',
    () async {
      await send();
      final info = requests.single.mass.prepareRequest;
      expect(info.dataId, md5.convert(bytes).bytes);
      expect(info.dataLength, bytes.length);
      expect(sar.batches.length, greaterThan(1));
      expect(sar.aborts, 0);
    },
  );
  test('wrong MD5 refuses every fragment', () async {
    reply.dataId = List.filled(16, 7);
    await expectLater(send(), throwsA(isA<ProtocolException>()));
    expect(sar.batches, isEmpty);
  });
  test('missing status cannot use protobuf default READY', () async {
    reply.clearPrepareStatus();
    await expectLater(send(), throwsA(isA<ProtocolException>()));
    expect(sar.batches, isEmpty);
  });
  test('missing digest refuses every fragment', () async {
    reply.clearDataId();
    await expectLater(send(), throwsA(isA<ProtocolException>()));
    expect(sar.batches, isEmpty);
  });
  test('resume beyond final bytes is rejected instead of clamped', () async {
    reply.remainedDataLength = bytes.length + 1;
    await expectLater(send(), throwsA(isA<ProtocolException>()));
    expect(sar.batches, isEmpty);
  });
  test(
    '16-bit MASS part overflow rejects instead of truncating final bytes',
    () async {
      bytes = Uint8List(70000);
      reply.dataId = md5.convert(bytes).bytes;
      reply.expectedSliceLength = 7;
      await expectLater(send(), throwsA(isA<ProtocolException>()));
      expect(sar.batches, isEmpty);
    },
  );
  test(
    'non-watchface status and digest legacy behavior is unchanged',
    () async {
      reply.clearDataId();
      await transfer.sendFileWithKnownSliceLength(
        fileData: bytes,
        dataType: MassDataType.thirdPartyApp,
      );
      expect(sar.batches, isNotEmpty);
    },
  );
  test('target changed during PREPARE sends no fragments', () async {
    targetValid = false;
    await expectLater(send(), throwsA(isA<ProtocolException>()));
    expect(requests, isEmpty);
    expect(sar.batches, isEmpty);
  });
  test('target change after first fragment stops later batches', () async {
    sar.onBatch = () => targetValid = false;
    await expectLater(send(), throwsA(isA<ProtocolException>()));
    expect(sar.batches, hasLength(1));
    expect(sar.aborts, 1);
  });
}
