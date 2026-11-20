import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/device/core/entity.dart';
import 'package:oronbox/src/device/core/event_bus.dart';
import 'package:oronbox/src/device/core/transport.dart';
import 'package:oronbox/src/device/core/device_state.dart';
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear.pb.dart'
    as pb;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_watch_face.pb.dart'
    as wf;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_common.pbenum.dart'
    as common;
import 'package:oronbox/src/device/xiaomi/protocol/packet/mass_packet.dart';
import 'package:oronbox/src/device/xiaomi/protocol/transport/mass_transfer.dart';
import 'package:oronbox/src/device/xiaomi/systems/xiaomi_device_component.dart';
import 'package:oronbox/src/device/xiaomi/systems/install_system.dart';
import 'package:oronbox/src/device/xiaomi/systems/info_system.dart';
import 'package:oronbox/src/device/xiaomi/systems/mass_system.dart';

import 'package:oronbox/src/features/resources/services/watchface_bin_import.dart';
import 'package:oronbox/src/features/resources/services/resource_payload_analyzer.dart';
import 'package:oronbox/src/device/core/watchface_install_policy.dart';
import 'package:oronbox/src/device/xiaomi/protocol/watchface_install_payload.dart';

// No radio or plugin calls. Public fixtures contain no personal identifiers or
// artwork; optional local fixture tests read user samples without publishing them.
Uint8List fixture() => Uint8List(0x80)
  ..setAll(0, [0x5a, 0xa5, 0x34, 0x12, 3, 2, 1])
  ..setAll(0x28, ascii.encode('993456789012'));
const effectiveId = '991234567890';

class _Transport implements Transport {
  String id = 'device-a';
  final states = StreamController<bool>.broadcast(sync: true);
  @override
  String get deviceId => id;
  @override
  String get deviceName => 'Synthetic band';
  @override
  Stream<Uint8List> get incomingData => const Stream.empty();
  @override
  Stream<bool> get connectionState => states.stream;
  @override
  Future<void> send(Uint8List bytes) async =>
      throw StateError('Radio forbidden');
  @override
  Future<void> dispose() async {
    await states.close();
  }
}

class _Component extends XiaomiDeviceComponent {
  _Component(_Transport transport) : super(transport: transport, sppV1: true);
  final requests = <pb.WearPacket>[];
  Future<void> Function(pb.WearPacket)? handler;
  @override
  Future<void> sendPbPacket(
    pb.WearPacket packet, {
    bool waitForAck = false,
  }) async {
    requests.add(packet.deepCopy());
    await handler?.call(packet);
  }

  void emit(pb.WearPacket packet) => requestPool.onPacket(packet);
}

class _Mass extends XiaomiMassSystem {
  @override
  bool isActiveTransfer(void Function() guard) => false;
  final captured = <Uint8List>[];
  Future<void> Function(Uint8List, void Function()?)? action;
  int? slice;
  @override
  Future<void> sendFile({
    required Uint8List fileData,
    required MassDataType dataType,
    int? expectedSliceLength,
    void Function()? validateTransfer,
    void Function(SendMassCallbackData)? onProgress,
  }) async {
    expect(dataType, MassDataType.watchface);
    validateTransfer?.call();
    captured.add(Uint8List.fromList(fileData));
    slice = expectedSliceLength;
    await action?.call(fileData, validateTransfer);
    validateTransfer?.call();
  }
}

pb.WearPacket response(wf.WatchFace face, wf.WatchFace_WatchFaceID id) =>
    pb.WearPacket(
      type: pb.WearPacket_Type.WATCH_FACE,
      id: id.value,
      watchFace: face,
    );
pb.WearPacket result({String id = effectiveId, wf.InstallResult_Code? code}) =>
    response(
      wf.WatchFace(
        installResult: wf.InstallResult(
          id: id,
          code: code ?? wf.InstallResult_Code.INSTALL_SUCCESS,
        ),
      ),
      wf.WatchFace_WatchFaceID.REPORT_INSTALL_RESULT,
    );

class _Rig {
  final transport = _Transport();
  final bus = DeviceEventBus();
  final mass = _Mass();
  final install = XiaomiInstallSystem(
    watchfacePrepareTimeout: const Duration(milliseconds: 70),
    watchfaceResultTimeout: const Duration(milliseconds: 70),
    watchfaceTransferTimeout: const Duration(milliseconds: 70),
  );
  late final entity = DeviceEntity(
    id: 'device-a',
    kind: 'xiaomi',
    transport: transport,
    eventBus: bus,
  );
  late final component = _Component(transport);
  final events = <DeviceEvent>[];
  late final StreamSubscription<DeviceEvent> subscription;
  wf.WatchFace? prepareReply;
  bool listContainsId = true;
  int listFetches = 0;
  void Function()? beforePrepareReply;
  bool ignorePrepare = false;

  _Rig() {
    entity.set<XiaomiDeviceComponent>(component);
    entity.registerSystem(mass);
    entity.registerSystem(XiaomiInfoSystem());
    entity.registerSystem(install);
    subscription = bus.stream.listen(events.add);
    component.handler = (packet) async {
      if (packet.id ==
          wf.WatchFace_WatchFaceID.PREPARE_INSTALL_WATCH_FACE.value) {
        beforePrepareReply?.call();
        if (!ignorePrepare) {
          component.emit(
            response(
              prepareReply ??
                  wf.WatchFace(prepareStatus: common.PrepareStatus.READY),
              wf.WatchFace_WatchFaceID.PREPARE_INSTALL_WATCH_FACE,
            ),
          );
        }
      } else if (packet.id ==
          wf.WatchFace_WatchFaceID.GET_INSTALLED_LIST.value) {
        listFetches++;
        component.emit(
          response(
            wf.WatchFace(
              watchFaceList: wf.WatchFaceItem_List(
                list: [
                  if (listContainsId)
                    wf.WatchFaceItem(id: effectiveId, name: 'Synthetic'),
                ],
              ),
            ),
            wf.WatchFace_WatchFaceID.GET_INSTALLED_LIST,
          ),
        );
      }
    };
    mass.action = (_, _) async => component.emit(result());
  }
  Future<void> run([Uint8List? bytes, void Function()? guard]) =>
      install.installWatchface(
        bytes ?? fixture(),
        watchfaceId: effectiveId,
        validateTarget: guard,
      );
  Future<void> close() async {
    component.requestPool.clear();
    component.sar.stop();
    await subscription.cancel();
    await entity.dispose();
    bus.dispose();
  }
}

void main() {
  late _Rig rig;
  setUp(() => rig = _Rig());
  tearDown(() => rig.close());

  test('PREPARE and MASS describe immutable final ID-overridden bytes and actual version', () async {
    final source = fixture();
    final before = Uint8List.fromList(source);
    rig.beforePrepareReply = () => source.fillRange(0, source.length, 0);
    await rig.run(source);
    final prepare = rig.component.requests.first.watchFace.prepareInfo;
    final sent = rig.mass.captured.single;
    expect(prepare.id, effectiveId);
    expect(prepare.versionCode.toInt(), 0x010203);
    expect(prepare.size, sent.length);
    expect(sent.sublist(0, 7), before.sublist(0, 7));
    expect(ascii.decode(sent.sublist(0x28, 0x34)), effectiveId);
    expect(md5.convert(sent), isNot(md5.convert(source)));
    expect(rig.listFetches, 1);
    await Future<void>.delayed(Duration.zero);
    expect(rig.events.whereType<InstallCompleted>(), hasLength(1));
  });

  test(
    'missing READY refuses upload rather than accepting proto default',
    () async {
      rig.prepareReply = wf.WatchFace();
      await expectLater(rig.run(), throwsA(isA<ProtocolException>()));
      expect(rig.mass.captured, isEmpty);
    },
  );

  test('structured READY must match ID and permits a bounded slice', () async {
    rig.prepareReply = wf.WatchFace(
      prepareReply: wf.PrepareReply(
        id: effectiveId,
        prepareStatus: common.PrepareStatus.READY,
        expectedSliceLength: 128,
      ),
    );
    await rig.run();
    expect(rig.mass.slice, 128);
  });

  test('structured wrong ID refuses upload', () async {
    rig.prepareReply = wf.WatchFace(
      prepareReply: wf.PrepareReply(
        id: 'other',
        prepareStatus: common.PrepareStatus.READY,
      ),
    );
    await expectLater(rig.run(), throwsA(isA<ProtocolException>()));
    expect(rig.mass.captured, isEmpty);
  });

  test('missing prepare times out without sending MASS', () async {
    rig.ignorePrepare = true;
    await expectLater(rig.run(), throwsA(isA<ProtocolException>()));
    expect(rig.mass.captured, isEmpty);
  });

  test('wrong result ID and missing code cannot report completion', () async {
    rig.mass.action = (_, _) async {
      rig.component.emit(result(id: 'stale-face'));
      rig.component.emit(
        response(
          wf.WatchFace(installResult: wf.InstallResult(id: effectiveId)),
          wf.WatchFace_WatchFaceID.REPORT_INSTALL_RESULT,
        ),
      );
    };
    await expectLater(rig.run(), throwsA(isA<TimeoutException>()));
    expect(rig.listFetches, 0);
    await Future<void>.delayed(Duration.zero);
    expect(rig.events.whereType<InstallCompleted>(), isEmpty);
    expect(rig.component.requestPool.onPacketListeners, isEmpty);
  });

  test(
    'transfer timeout closes late sends and releases result listener',
    () async {
      final release = Completer<void>();
      Future<void>? late;
      rig.mass.action = (_, guard) {
        late = () async {
          await release.future;
          guard?.call();
        }();
        return late!;
      };
      await expectLater(rig.run(), throwsA(isA<TimeoutException>()));
      expect(rig.listFetches, 0);
      expect(rig.component.requestPool.onPacketListeners, isEmpty);
      final lateRejected = expectLater(
        late!,
        throwsA(isA<ProtocolException>()),
      );
      release.complete();
      await lateRejected;
      await Future<void>.delayed(Duration.zero);
      expect(rig.events.whereType<InstallCompleted>(), isEmpty);
    },
  );

  test('result success still requires a fresh installed-list match', () async {
    rig.listContainsId = false;
    await expectLater(rig.run(), throwsA(isA<ProtocolException>()));
    expect(rig.listFetches, 1);
    await Future<void>.delayed(Duration.zero);
    expect(rig.events.whereType<InstallCompleted>(), isEmpty);
  });

  test('target switch after prepare prevents upload', () async {
    rig.beforePrepareReply = () => rig.transport.id = 'device-b';
    await expectLater(rig.run(), throwsA(isA<ProtocolException>()));
    expect(rig.mass.captured, isEmpty);
  });

  test(
    'disconnect during transfer prevents success and fresh-list request',
    () async {
      rig.mass.action = (_, guard) async {
        rig.transport.states.add(false);
        guard?.call();
      };
      await expectLater(rig.run(), throwsA(isA<ProtocolException>()));
      expect(rig.listFetches, 0);
      await Future<void>.delayed(Duration.zero);
      expect(rig.events.whereType<InstallCompleted>(), isEmpty);
    },
  );

  Future<void> replayStudioRoute(
    Uint8List source, {
    String? originalSha256,
  }) async {
    final original = Uint8List.fromList(source);
    final originalId = extractVelaWatchfaceId(source)!;
    if (originalSha256 != null) {
      expect(sha256.convert(source).toString(), originalSha256);
    }
    expect(
      () => WatchfaceInstallPayload.prepare(
        source,
        requestedId: effectiveId,
        generateId: () => effectiveId,
      ),
      throwsA(isA<WatchfaceInstallBlockedException>()),
    );
    var confirmations = 0;
    final prepared = (await prepareWatchfaceBinBytes(
      source,
      '$originalId.bin',
      requestRandomId: (id) async {
        confirmations++;
        expect(id, originalId);
        return true;
      },
      // Deterministic, synthetic ID for an in-memory replay ONLY. It has not
      // been checked against a real device and is not cleared for upload.
      generateId: () => effectiveId,
    ))!;
    expect(confirmations, 1);
    expect(originalId.length, 12);
    expect(extractVelaWatchfaceId(prepared), effectiveId);
    expect(source, orderedEquals(original));
    expect(prepared.sublist(0, 0x28), orderedEquals(original.sublist(0, 0x28)));
    expect(prepared.sublist(0x34), orderedEquals(original.sublist(0x34)));
    expect(prepared.length, original.length);
    final analysis = ResourcePayloadAnalyzer().analyze(
      fileName: '$originalId.bin',
      bytes: prepared,
    )!;
    expect(analysis.identifier, effectiveId);
    final finalPayload = WatchfaceInstallPayload.prepare(
      prepared,
      requestedId: analysis.identifier!,
      generateId: () => throw StateError('Unexpected second ID'),
    );
    expect(finalPayload.bytes, orderedEquals(prepared));
    expect(finalPayload.sha256Hex, sha256.convert(prepared).toString());
    expect(finalPayload.md5Bytes, md5.convert(prepared).bytes);
    await rig.run(prepared);
    expect(rig.mass.captured.single, orderedEquals(prepared));
    final request = rig.component.requests.first.watchFace.prepareInfo;
    expect(request.id, effectiveId);
    expect(request.size, prepared.length);
    expect(request.versionCode.toInt(), finalPayload.versionCode);
    expect(rig.listFetches, 1);
    await Future<void>.delayed(Duration.zero);
    expect(rig.events.whereType<InstallCompleted>(), hasLength(1));
    expect(source, orderedEquals(original));
  }

  test(
    'Studio confirmed ID preparation is preserved by final-byte installer',
    () async {
      final source = Uint8List(0x148)
        ..setAll(0, [0x5a, 0xa5, 0x34, 0x12, 0, 0, 1])
        ..setAll(0x28, ascii.encode('120912345678'));
      await replayStudioRoute(source);
    },
  );

  final privateRoot = Platform.environment['BAND9PRO_FIXTURE_DIR'];
  const hashes = [
    '2e74a97caca911403b742a68896578074dc8568999c7ab046b96e9bbe79d1a08',
    'cd1733f3b5c83d29b67967e0cf9a4d4ee78f44d2caca31aaf2c5c4cd970870b7',
  ];
  for (var i = 0; i < hashes.length; i++) {
    test(
      'private Studio historical sample ${i + 1} replays without radio or file rewrite',
      () async {
        final file = File('$privateRoot/sample${i + 1}/resource.bin');
        final source = file.readAsBytesSync();
        await replayStudioRoute(source, originalSha256: hashes[i]);
        expect(sha256.convert(file.readAsBytesSync()).toString(), hashes[i]);
      },
      skip: privateRoot == null
          ? 'private Studio control not configured'
          : false,
    );
  }

  test('external pinned-target guard runs before any packet', () async {
    await expectLater(
      rig.run(null, () => throw StateError('selected target changed')),
      throwsStateError,
    );
    expect(rig.component.requests, isEmpty);
    expect(rig.mass.captured, isEmpty);
  });
}
