import 'dart:async';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/commands/command_protocol.dart';
import 'package:oronbox/src/core/storage/managed_temporary_files.dart';
import 'package:oronbox/src/core/models/bt_models.dart';
import 'package:oronbox/src/device/core/device_state.dart' as proto;
import 'package:oronbox/src/features/devices/controllers/device_manager.dart';
import 'package:oronbox/src/features/resources/services/install_queue_notifier.dart';
import 'package:oronbox/src/features/resources/services/resource_install_service.dart';
import 'package:oronbox/src/host/application_host_provider.dart';

const a = MiWearState(
  name: 'Synthetic A',
  addr: 'AA:BB:CC:DD:EE:01',
  connectType: 'ble',
);
const b = MiWearState(
  name: 'Synthetic B',
  addr: 'AA:BB:CC:DD:EE:02',
  connectType: 'ble',
);

class _Devices extends LocalDeviceManager {
  @override
  DeviceManagerState build() => const DeviceManagerState();
  void select(MiWearState? target) =>
      state = DeviceManagerState(currentDevice: target);
}

class _Host implements OronBoxCommandBus {
  final commands = <OronBoxCommand>[];
  final stagedPaths = <String>[];
  @override
  Stream<CommandEvent> get events => const Stream.empty();
  @override
  Future<CommandResult> execute(OronBoxCommand c) async {
    commands.add(c);
    if (c.method == 'task.enqueue') {
      final command = c.params['command'];
      if (command is Map) {
        final params = command['params'];
        final path = params is Map ? params['path'] : null;
        if (path is String) stagedPaths.add(path);
      }
    }
    return CommandResult.success(
      c.method == 'queue.list' ? [] : 'synthetic-task',
    );
  }

  @override
  Future<void> close() async {}
}

class _Delayed extends XFile {
  _Delayed() : super.fromData(Uint8List(0));
  final gate = Completer<Uint8List>();
  @override
  String get name => 'custom.bin';
  @override
  Future<Uint8List> readAsBytes() => gate.future;
}

Uint8List payload() {
  final out = Uint8List(256)..setAll(0, [0x5a, 0xa5, 0x34, 0x12]);
  out.setAll(0x28, '993456789012'.codeUnits);
  return out;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late ProviderContainer container;
  late _Host host;
  late _Devices devices;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('maker-target-only-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => root.path,
    );
    host = _Host();
    devices = _Devices();
    container = ProviderContainer(
      overrides: [
        applicationHostProvider.overrideWithValue(host),
        deviceManagerProvider.overrideWith(() => devices),
      ],
    );
    container.read(deviceManagerProvider);
  });
  tearDown(() async {
    container.dispose();
    // The fake command bus accepts task.enqueue but has no worker to consume
    // the staged install. Release the consumer leases before deleting the root.
    for (final path in host.stagedPaths) {
      await ManagedTemporaryFiles.release(path);
    }
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    await root.delete(recursive: true);
  });
  test('queue pins selected target before asynchronous file read', () async {
    devices.select(a);
    final f = _Delayed();
    final pending = container
        .read(installQueueProvider.notifier)
        .enqueueLocalFile(f);
    devices.select(b);
    f.gate.complete(payload());
    await pending;
    final command = host.commands.singleWhere(
      (c) => c.method == 'task.enqueue',
    );
    expect((command.params['command'] as Map)['params']['device'], a.addr);
    expect(
      (command.params['command'] as Map)['params']['device'],
      isNot(b.addr),
    );
  });
  test(
    'watchface with no selected target cannot fall back to paired device',
    () async {
      devices.select(null);
      await expectLater(
        container
            .read(installQueueProvider.notifier)
            .enqueueLocalFile(XFile.fromData(payload(), name: 'custom.bin')),
        throwsA(isA<proto.ProtocolException>()),
      );
      expect(host.commands.where((c) => c.method == 'task.enqueue'), isEmpty);
    },
  );
  test('confirmed watchface captures same target before await', () async {
    devices.select(a);
    final f = _Delayed();
    final pending = container
        .read(installQueueProvider.notifier)
        .enqueueConfirmedLocalFile(
          f,
          type: LocalDeviceInstallType.watchface,
          installMode: ResourceInstallMode.automatic,
        );
    devices.select(b);
    f.gate.complete(payload());
    await pending;
    final command = host.commands.singleWhere(
      (c) => c.method == 'task.enqueue',
    );
    expect((command.params['command'] as Map)['params']['device'], a.addr);
  });
}
