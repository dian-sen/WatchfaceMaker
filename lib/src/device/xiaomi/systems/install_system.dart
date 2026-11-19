import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:fixnum/fixnum.dart';
import 'package:oronbox/src/core/logging/logging_service.dart';
import 'package:oronbox/src/device/core/event_bus.dart';

import '../protocol/watchface_install_payload.dart';

import 'package:oronbox/src/device/xiaomi/systems/info_system.dart';
import 'package:oronbox/src/device/xiaomi/systems/mass_system.dart';
import 'package:oronbox/src/device/xiaomi/systems/xiaomi_system.dart';
import 'package:oronbox/src/device/core/device_state.dart';
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear.pb.dart'
    as pb;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_common.pbenum.dart'
    as pb_common;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_notification.pb.dart'
    as pb_notification;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_system.pb.dart'
    as pb_system;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_thirdparty_app.pb.dart'
    as pb_thirdparty;
import 'package:oronbox/src/device/xiaomi/protocol/generated/wear_watch_face.pb.dart'
    as pb_watchface;
import 'package:oronbox/src/device/xiaomi/protocol/packet/mass_packet.dart';
import 'package:oronbox/src/device/xiaomi/protocol/transport/mass_transfer.dart';

class XiaomiInstallSystem extends XiaomiPbSystem {
  XiaomiInstallSystem({
    this.watchfacePrepareTimeout = const Duration(seconds: 10),
    this.watchfaceResultTimeout = const Duration(seconds: 60),
    this.watchfaceTransferTimeout = const Duration(minutes: 3),
  });
  final Duration watchfacePrepareTimeout,
      watchfaceResultTimeout,
      watchfaceTransferTimeout;
  static final _log = getLogger('XiaomiInstallSystem');
  final _inProgress = <MassDataType>{};

  XiaomiMassSystem get _massSystem => entity.system<XiaomiMassSystem>()!;
  XiaomiInfoSystem get _infoSystem => entity.system<XiaomiInfoSystem>()!;

  Future<void> installApp(
    Uint8List packageBytes, {
    String? packageName,
    void Function(double progress)? onProgress,
  }) async {
    return _runInstall(
      dataType: MassDataType.thirdPartyApp,
      fileData: packageBytes,
      onProgress: onProgress,
      run: () async {
        final name = packageName ?? 'com.oronbox.unknown';
        const versionCode = 114514;

        final prepareRet = await component.requestPool.request<pb.WearPacket>(
          packet: pb.WearPacket(
            type: pb.WearPacket_Type.THIRDPARTY_APP,
            id: pb_thirdparty
                .ThirdpartyApp_ThirdpartyAppID
                .PREPARE_INSTALL_APP
                .value,
            thirdpartyApp: pb_thirdparty.ThirdpartyApp(
              installRequest: pb_thirdparty.AppInstaller_Request(
                packageName: name,
                versionCode: versionCode,
                packageSize: packageBytes.length,
              ),
            ),
          ),
          typeMatcher: (p) =>
              p.whichPayload() == pb.WearPacket_Payload.thirdpartyApp &&
              p.id ==
                  pb_thirdparty
                      .ThirdpartyApp_ThirdpartyAppID
                      .PREPARE_INSTALL_APP
                      .value,
          responseMapper: (p) => p,
        );

        final status = prepareRet.thirdpartyApp.installResponse.prepareStatus;
        if (status != pb_common.PrepareStatus.READY) {
          throw ProtocolException('App prepare not READY: $status');
        }

        final result = await _sendMassAndWaitResult(
          dataType: MassDataType.thirdPartyApp,
          fileData: packageBytes,
          onProgress: onProgress,
          resultType: pb.WearPacket_Type.THIRDPARTY_APP.value,
          resultId: pb_thirdparty
              .ThirdpartyApp_ThirdpartyAppID
              .REPORT_INSTALL_RESULT
              .value,
          timeout: const Duration(seconds: 60),
        );

        final code = result!.thirdpartyApp.installResult.code;
        _log.info('[${entity.id}] app install result: $code');
        if (code != pb_thirdparty.AppInstaller_Result_Code.INSTALL_SUCCESS) {
          final error = ProtocolException('App install failed: $code');
          component.sar.abortPendingTransmissions(error);
          throw error;
        }
      },
    );
  }

  Future<void> installWatchface(
    Uint8List watchfaceBytes, {
    required String watchfaceId,
    void Function(double progress)? onProgress,
    void Function()? validateTarget,
  }) async {
    // Snapshot before the first await. Digests and PREPARE describe these exact
    // bytes, not the caller buffer or the pre-normalization export.
    final payload = WatchfaceInstallPayload.prepare(
      watchfaceBytes,
      requestedId: watchfaceId,
      generateId: _generateWatchfaceId,
    );
    final target = entity;
    final transport = target.transport;
    final transportId = transport.deviceId;
    var disconnected = false;
    void validate() {
      if (disconnected ||
          target.isDisposed ||
          !identical(entity, target) ||
          !identical(component.transport, transport) ||
          transport.deviceId != transportId ||
          transportId != target.id) {
        throw const ProtocolException(
          'Watchface target changed or disconnected',
        );
      }
      validateTarget?.call();
    }

    validate();
    final connection = transport.connectionState.listen(
      (connected) {
        if (!connected) disconnected = true;
      },
      onError: (Object _) {
        disconnected = true;
      },
      onDone: () {
        disconnected = true;
      },
    );
    try {
      await _runInstall(
        dataType: MassDataType.watchface,
        fileData: payload.bytes,
        onProgress: onProgress,
        refreshPostInstall: false,
        run: () async {
          validate();
          final prepare = await component.requestPool.request<pb.WearPacket>(
            packet: pb.WearPacket(
              type: pb.WearPacket_Type.WATCH_FACE,
              id: pb_watchface
                  .WatchFace_WatchFaceID
                  .PREPARE_INSTALL_WATCH_FACE
                  .value,
              watchFace: pb_watchface.WatchFace(
                prepareInfo: pb_watchface.PrepareInfo(
                  id: payload.id,
                  size: payload.bytes.length,
                  versionCode: Int64(payload.versionCode),
                ),
              ),
            ),
            typeMatcher: (p) =>
                p.type == pb.WearPacket_Type.WATCH_FACE &&
                p.whichPayload() == pb.WearPacket_Payload.watchFace &&
                p.id ==
                    pb_watchface
                        .WatchFace_WatchFaceID
                        .PREPARE_INSTALL_WATCH_FACE
                        .value,
            responseMapper: (p) => p,
            timeout: watchfacePrepareTimeout,
          );
          validate();
          final face = prepare.watchFace;
          int? sliceLength;
          if (face.hasPrepareReply()) {
            final reply = face.prepareReply;
            if (!reply.hasId() ||
                reply.id != payload.id ||
                !reply.hasPrepareStatus() ||
                reply.prepareStatus != pb_common.PrepareStatus.READY ||
                reply.hasSelectCompressMode() &&
                    reply.selectCompressMode != 0) {
              throw const ProtocolException(
                'Invalid or uncorrelated watchface prepare reply',
              );
            }
            if (reply.hasExpectedSliceLength()) {
              sliceLength = reply.expectedSliceLength;
              if (sliceLength <= 6 || sliceLength > 65535) {
                throw const ProtocolException('Invalid watchface slice length');
              }
            }
          } else if (!face.hasPrepareStatus() ||
              face.prepareStatus != pb_common.PrepareStatus.READY) {
            throw const ProtocolException(
              'Explicit watchface prepare READY required',
            );
          }
          final result = await _sendMassAndWaitResult(
            dataType: MassDataType.watchface,
            fileData: payload.bytes,
            onProgress: onProgress,
            validateTransfer: validate,
            expectedSliceLength: sliceLength,
            resultType: pb.WearPacket_Type.WATCH_FACE.value,
            resultId:
                pb_watchface.WatchFace_WatchFaceID.REPORT_INSTALL_RESULT.value,
            resultMatcher: (p) =>
                p.whichPayload() == pb.WearPacket_Payload.watchFace &&
                p.watchFace.hasInstallResult() &&
                p.watchFace.installResult.hasId() &&
                p.watchFace.installResult.id == payload.id &&
                p.watchFace.installResult.hasCode(),
            timeout: watchfaceResultTimeout,
          );
          validate();
          final code = result!.watchFace.installResult.code;
          if (code != pb_watchface.InstallResult_Code.INSTALL_SUCCESS &&
              code != pb_watchface.InstallResult_Code.INSTALL_USED) {
            throw ProtocolException('Watchface install failed: $code');
          }
          // A transfer ACK/result is not a fresh installed-list observation.
          final installed = await _infoSystem.fetchInstalledWatchfaces();
          validate();
          if (!installed.any((item) => item.id == payload.id)) {
            throw const ProtocolException(
              'Installed watchface absent from fresh list',
            );
          }
        },
      );
    } finally {
      await connection.cancel();
    }
  }

  Future<void> installFirmware(
    Uint8List firmwareBytes, {
    void Function(double progress)? onProgress,
  }) async {
    return _runInstall(
      dataType: MassDataType.firmware,
      fileData: firmwareBytes,
      onProgress: onProgress,
      run: () async {
        final fileMd5 = _calcMd5(firmwareBytes);

        final prepareRet = await component.requestPool.request<pb.WearPacket>(
          packet: pb.WearPacket(
            type: pb.WearPacket_Type.SYSTEM,
            id: pb_system.System_SystemID.PREPARE_OTA.value,
            system: pb_system.System(
              prepareOtaRequest: pb_system.PrepareOta_Request(
                force: true,
                type: pb_system.PrepareOta_Type.ALL,
                firmwareVersion: '99.99.99',
                fileMd5: _toHexString(fileMd5),
                changeLog: 'OronBox Firmware Update',
                fileUrl: '',
              ),
            ),
          ),
          typeMatcher: (p) =>
              p.whichPayload() == pb.WearPacket_Payload.system &&
              p.id == pb_system.System_SystemID.PREPARE_OTA.value,
          responseMapper: (p) => p,
        );

        final status = prepareRet.system.prepareOtaResponse.prepareStatus;
        if (status != pb_common.PrepareStatus.READY) {
          throw ProtocolException('Firmware prepare not READY: $status');
        }

        final result = await _sendMassAndWaitResult(
          dataType: MassDataType.firmware,
          fileData: firmwareBytes,
          onProgress: onProgress,
          resultType: pb.WearPacket_Type.SYSTEM.value,
          resultId: pb_system.System_SystemID.PREPARE_OTA.value,
          timeout: const Duration(seconds: 30),
          allowMissingResult: true,
        );
        if (result == null) return;

        final resp = result.system.prepareOtaResponse;
        final resultStatus = resp.prepareStatus;
        _log.info('[${entity.id}] firmware install result: $resultStatus');
        if (resultStatus != pb_common.PrepareStatus.READY) {
          throw ProtocolException('Firmware install failed: $resultStatus');
        }
      },
    );
  }

  Future<void> installNotificationIcon(
    Uint8List iconBytes, {
    required String packageName,
    void Function(double progress)? onProgress,
  }) async {
    return _runInstall(
      dataType: MassDataType.notificationIcon,
      fileData: iconBytes,
      onProgress: onProgress,
      run: () async {
        final prepareRet = await component.requestPool
            .request<pb_notification.Notification>(
              packet: pb.WearPacket(
                type: pb.WearPacket_Type.NOTIFICATION,
                id: pb_notification
                    .Notification_NotificationID
                    .PREPARE_APP_ICON
                    .value,
                notification: pb_notification.Notification(
                  appIconRequest: pb_notification.PrepareAppIcon_Request(
                    packageName: packageName,
                  ),
                ),
              ),
              typeMatcher: (p) =>
                  p.whichPayload() == pb.WearPacket_Payload.notification &&
                  p.id ==
                      pb_notification
                          .Notification_NotificationID
                          .PREPARE_APP_ICON
                          .value,
              responseMapper: (p) => p.notification,
            );

        final status = prepareRet.appIconResponse.prepareStatus;
        if (status != pb_common.PrepareStatus.READY) {
          throw ProtocolException(
            'Notification icon prepare not READY: $status',
          );
        }

        final expectedSliceLength =
            prepareRet.appIconResponse.hasExpectedSliceLength()
            ? prepareRet.appIconResponse.expectedSliceLength
            : null;

        await _massSystem.sendFile(
          fileData: iconBytes,
          dataType: MassDataType.notificationIcon,
          expectedSliceLength: expectedSliceLength,
          onProgress: (data) => _emitProgress(data, onProgress),
        );
      },
    );
  }

  Future<void> _runInstall({
    required MassDataType dataType,
    required Uint8List fileData,
    required void Function(double progress)? onProgress,
    required Future<void> Function() run,
    bool refreshPostInstall = true,
  }) async {
    if (_inProgress.contains(dataType)) {
      throw StateError('install already in progress for $dataType');
    }
    _inProgress.add(dataType);

    _log.info(
      '[${entity.id}] start install $dataType, ${fileData.length} bytes',
    );
    entity.emit(InstallPrepared(deviceId: entity.id));

    try {
      await run();
      _log.info('[${entity.id}] install $dataType completed');
      entity.emit(InstallCompleted(deviceId: entity.id));
      if (refreshPostInstall) await _refreshPostInstallState(dataType);
    } catch (e, st) {
      _log.severe('[${entity.id}] install $dataType failed', e, st);
      entity.emit(InstallFailed(deviceId: entity.id, error: e.toString()));
      rethrow;
    } finally {
      _inProgress.remove(dataType);
    }
  }

  static String _generateWatchfaceId() {
    final random = Random.secure();
    final length = 9 + random.nextInt(4);
    final buffer = StringBuffer(1 + random.nextInt(9));
    for (var i = 1; i < length; i++) {
      buffer.write(random.nextInt(10));
    }
    final id = buffer.toString();
    _log.info('[watchface] generated missing watchface id: $id');
    return id;
  }

  @override
  void onWearPacket(pb.WearPacket packet) {
    // Install results are waited via _waitProto; nothing to handle here.
  }

  Future<void> _refreshPostInstallState(MassDataType dataType) async {
    try {
      switch (dataType) {
        case MassDataType.gnssAgpsOnline:
        case MassDataType.gnssAgpsOffline:
        case MassDataType.gnssBeidouOnline:
        case MassDataType.gnssBeidouOffline:
        case MassDataType.gnssGalileoOnline:
        case MassDataType.gnssGalileoOffline:
        case MassDataType.watchface:
          await _infoSystem.fetchInstalledWatchfaces();
        case MassDataType.thirdPartyApp:
          await _infoSystem.fetchInstalledApps();
        case MassDataType.firmware:
        case MassDataType.notificationIcon:
        case MassDataType.music:
        case MassDataType.audioRecord:
        case MassDataType.watchfaceImage:
        case MassDataType.watchfaceFont:
          break;
      }
    } catch (e, st) {
      _log.warning('[${entity.id}] post-install refresh failed', e, st);
    }
  }

  void _emitProgress(
    SendMassCallbackData data,
    void Function(double progress)? onProgress,
  ) {
    _log.fine(
      '[${entity.id}] install progress ${data.currentPartNum}/${data.totalParts}',
    );
    entity.emit(
      InstallProgress(
        deviceId: entity.id,
        progress: data.progress,
        totalParts: data.totalParts,
        currentPart: data.currentPartNum,
      ),
    );
    onProgress?.call(data.progress);
  }

  Future<pb.WearPacket?> _sendMassAndWaitResult({
    required MassDataType dataType,
    required Uint8List fileData,
    required void Function(double progress)? onProgress,
    required int resultType,
    required int resultId,
    required Duration timeout,
    bool allowMissingResult = false,
    bool Function(pb.WearPacket)? resultMatcher,
    void Function()? validateTransfer,
    int? expectedSliceLength,
  }) async {
    final resultWaiter = _listenProto(resultType, resultId, resultMatcher);
    var transferOpen = true;
    void validate() {
      if (!transferOpen) {
        throw const ProtocolException(
          'Watchface transfer has expired or closed',
        );
      }
      validateTransfer?.call();
    }

    final guardedWatchface = dataType == MassDataType.watchface;
    try {
      final sending = _massSystem.sendFile(
        fileData: fileData,
        dataType: dataType,
        onProgress: (data) => _emitProgress(data, onProgress),
        validateTransfer: guardedWatchface ? validate : validateTransfer,
        expectedSliceLength: expectedSliceLength,
      );
      if (guardedWatchface) {
        await sending.timeout(
          watchfaceTransferTimeout,
          onTimeout: () {
            transferOpen = false;
            final error = TimeoutException(
              'Watchface MASS transfer timed out',
              watchfaceTransferTimeout,
            );
            // A queued watchface must never abort a different active transfer.
            if (_massSystem.isActiveTransfer(validate)) {
              component.sar.abortPendingTransmissions(error);
            }
            throw error;
          },
        );
        validate();
      } else {
        await sending;
      }

      try {
        return await resultWaiter.wait(timeout);
      } on TimeoutException {
        if (!allowMissingResult) rethrow;
        _log.info(
          '[${entity.id}] $dataType payload sent; install result message missing because the device may be rebooting',
        );
        return null;
      }
    } finally {
      transferOpen = false;
      resultWaiter.dispose();
    }
  }

  _ProtoWaiter _listenProto(
    int expectType,
    int expectId,
    bool Function(pb.WearPacket)? matcher,
  ) {
    return _ProtoWaiter(
      expectType: expectType,
      matcher: matcher,
      expectId: expectId,
      listeners: component.requestPool.onPacketListeners,
    );
  }

  static Uint8List _calcMd5(Uint8List data) {
    return Uint8List.fromList(crypto.md5.convert(data).bytes);
  }

  static String _toHexString(Uint8List data) {
    return data.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}

class _ProtoWaiter {
  _ProtoWaiter({
    required this.expectType,
    this.matcher,
    required this.expectId,
    required this.listeners,
  }) {
    listeners.add(_onPacket);
  }

  final int expectType;
  final bool Function(pb.WearPacket)? matcher;
  final int expectId;
  final List<void Function(pb.WearPacket packet)> listeners;
  final _completer = Completer<pb.WearPacket>();
  var _disposed = false;

  Future<pb.WearPacket> wait(Duration timeout) async {
    try {
      return await _completer.future.timeout(timeout);
    } on TimeoutException {
      throw TimeoutException(
        'Timeout waiting for proto type=$expectType id=$expectId',
        timeout,
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    listeners.remove(_onPacket);
  }

  void _onPacket(pb.WearPacket packet) {
    if (packet.type.value == expectType &&
        packet.id == expectId &&
        (matcher?.call(packet) ?? true)) {
      if (!_completer.isCompleted) {
        _completer.complete(packet);
      }
    }
  }
}
