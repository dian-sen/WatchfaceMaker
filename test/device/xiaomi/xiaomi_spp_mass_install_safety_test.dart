import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/device/core/device_state.dart';
import 'package:oronbox/src/device/core/entity.dart';
import 'package:oronbox/src/device/core/event_bus.dart';
import 'package:oronbox/src/device/core/transport.dart';
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear.pb.dart'
    as pb;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_mass.pb.dart'
    as mass;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_common.pbenum.dart'
    as common;
import 'package:oronbox/src/device/xiaomi/protocol/packet/mass_packet.dart';
import 'package:oronbox/src/device/xiaomi/systems/mass_system.dart';
import 'package:oronbox/src/device/xiaomi/systems/xiaomi_device_component.dart';

class _NoRadio implements Transport {
  @override
  String get deviceId => 'synthetic-spp';
  @override
  String get deviceName => 'Synthetic';
  @override
  Stream<bool> get connectionState => const Stream.empty();
  @override
  Stream<Uint8List> get incomingData => const Stream.empty();
  @override
  Future<void> send(Uint8List bytes) async =>
      throw StateError('Radio forbidden');
  @override
  Future<void> dispose() async {}
}

class _Component extends XiaomiDeviceComponent {
  _Component() : super(transport: _NoRadio(), sppV1: true);
  final requests = <pb.WearPacket>[];
  final chunks = <Uint8List>[];
  late mass.PrepareResponse reply;
  void Function()? onReply, onChunk;
  @override
  Future<void> sendPbPacket(
    pb.WearPacket packet, {
    bool waitForAck = false,
  }) async {
    requests.add(packet.deepCopy());
    onReply?.call();
    requestPool.onPacket(
      pb.WearPacket(
        type: pb.WearPacket_Type.MASS,
        id: mass.Mass_MassID.PREPARE.value,
        mass: mass.Mass(prepareResponse: reply),
      ),
    );
  }

  @override
  Future<void> sendSppV1MassChunk(Uint8List chunk) async {
    chunks.add(Uint8List.fromList(chunk));
    onChunk?.call();
  }
}

void main() {
  late _Component component;
  late XiaomiMassSystem system;
  late DeviceEntity entity;
  late DeviceEventBus bus;
  late Uint8List bytes;
  late bool valid;
  setUp(() {
    bytes = Uint8List.fromList(List.generate(1000, (i) => i & 255));
    valid = true;
    component = _Component()
      ..reply = mass.PrepareResponse(
        dataId: md5.convert(bytes).bytes,
        prepareStatus: common.PrepareStatus.READY,
        expectedSliceLength: 64,
      );
    bus = DeviceEventBus();
    entity = DeviceEntity(
      id: 'synthetic-spp',
      kind: 'xiaomi',
      transport: component.transport,
      eventBus: bus,
    );
    entity.set<XiaomiDeviceComponent>(component);
    system = XiaomiMassSystem();
    entity.registerSystem(system);
  });
  tearDown(() async {
    component.requestPool.clear();
    await entity.dispose();
    bus.dispose();
  });
  Future<void> send({MassDataType type = MassDataType.watchface}) =>
      system.sendFile(
        fileData: bytes,
        dataType: type,
        validateTransfer: () {
          if (!valid) throw const ProtocolException('Target switched');
        },
      );

  test('real SPP preparation and framed chunks use final snapshot', () async {
    final source = Uint8List.fromList(bytes);
    component.onReply = () => bytes.fillRange(0, bytes.length, 0);
    await send();
    final req = component.requests.single.mass.prepareRequest;
    expect(req.dataLength, source.length);
    expect(req.dataId, md5.convert(source).bytes);
    final framed = MassPacket.build(
      source,
      MassDataType.watchface,
    ).encodeWithCrc32();
    final actual = BytesBuilder();
    for (var i = 0; i < component.chunks.length; i++) {
      final chunk = component.chunks[i];
      expect(chunk[0] | chunk[1] << 8, component.chunks.length);
      expect(chunk[2] | chunk[3] << 8, i + 1);
      actual.add(chunk.sublist(4));
    }
    expect(actual.takeBytes(), framed);
  });
  test('wrong or absent digest prevents every SPP chunk', () async {
    component.reply.dataId = List.filled(16, 42);
    await expectLater(send(), throwsA(isA<ProtocolException>()));
    expect(component.chunks, isEmpty);
    component.reply.clearDataId();
    await expectLater(send(), throwsA(isA<ProtocolException>()));
    expect(component.chunks, isEmpty);
  });
  test('absent READY and overlong resume are rejected', () async {
    component.reply.clearPrepareStatus();
    await expectLater(send(), throwsA(isA<ProtocolException>()));
    component.reply.prepareStatus = common.PrepareStatus.READY;
    component.reply.remainedDataLength = bytes.length + 1;
    await expectLater(send(), throwsA(isA<ProtocolException>()));
    expect(component.chunks, isEmpty);
  });
  test(
    'target changes at prepare or first chunk prevent remaining sends',
    () async {
      component.onReply = () => valid = false;
      await expectLater(send(), throwsA(isA<ProtocolException>()));
      expect(component.chunks, isEmpty);
      valid = true;
      component.onReply = null;
      component.onChunk = () => valid = false;
      await expectLater(send(), throwsA(isA<ProtocolException>()));
      expect(component.chunks, hasLength(1));
    },
  );
  test(
    '16-bit part overflow rejects before sending a truncated file',
    () async {
      bytes = Uint8List(70000);
      component.reply.dataId = md5.convert(bytes).bytes;
      component.reply.expectedSliceLength = 5;
      await expectLater(send(), throwsA(isA<ProtocolException>()));
      expect(component.chunks, isEmpty);
    },
  );
  test('non-watchface legacy READY-without-digest remains unchanged', () async {
    component.reply.clearDataId();
    await send(type: MassDataType.thirdPartyApp);
    expect(component.chunks, isNotEmpty);
  });
}
