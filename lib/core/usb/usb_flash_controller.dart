import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../ota/firmware_release_service.dart';
import 'usb_flash_errors.dart';
import 'usb_flash_service.dart';

enum UsbFlashStage { idle, detecting, flashing, success, error }

/// USB 刷写状态机：监听 USB 插拔并自动接管检测芯片 → 选择并校验签名固件 ZIP →
/// 经原生 USB 通道写入 app 分区并校验 MD5。
class UsbFlashController extends ChangeNotifier {
  UsbFlashController({UsbFlashTransport? transport})
      : _transport = transport ?? MethodChannelUsbFlashTransport() {
    _transport.setEventHandler(_onNativeEvent);
  }

  final UsbFlashTransport _transport;

  /// 请求打开 USB 刷写页（由根导航监听）；每次新设备插入/接管时递增。
  final ValueNotifier<int> openPageRequest = ValueNotifier<int>(0);

  UsbFlashStage stage = UsbFlashStage.idle;
  bool usbHostAvailable = true;
  bool loadingDevices = false;
  List<UsbDeviceInfo> devices = const <UsbDeviceInfo>[];
  String selectedDeviceId = '';
  UsbChipInfo? chip;
  String firmwareName = '';
  int progress = 0;
  String message = '';
  String errorCode = '';
  String errorMessage = '';
  List<String> logs = const <String>[];

  FirmwareReleasePackage? _package;
  Uint8List? _firmwareBytes;
  DateTime _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastAttachId = '';
  DateTime _lastAttachAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _pageVisible = false;
  bool _disposed = false;

  bool get busy => stage == UsbFlashStage.detecting || stage == UsbFlashStage.flashing;
  bool get hasChip => chip != null;
  bool get hasFirmware => _firmwareBytes != null && _package != null;
  bool get canFlash => !busy && hasChip && hasFirmware && selectedDeviceId.isNotEmpty;
  bool get pageVisible => _pageVisible;
  String get errorText =>
      errorMessage.isNotEmpty ? errorMessage : (errorCode.isEmpty ? '' : usbFlashErrorLabel(errorCode));
  FirmwareManifest? get firmwareManifest => _package?.manifest;
  UsbDeviceInfo? get selectedDevice {
    for (final UsbDeviceInfo device in devices) {
      if (device.id == selectedDeviceId) return device;
    }
    return null;
  }

  @override
  void dispose() {
    _disposed = true;
    _transport.setEventHandler(null);
    openPageRequest.dispose();
    super.dispose();
  }

  void setPageVisible(bool visible) {
    _pageVisible = visible;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _clearFirmware() {
    _package = null;
    _firmwareBytes = null;
    firmwareName = '';
  }

  void _fail(String code, [String message = '']) {
    stage = UsbFlashStage.error;
    errorCode = code;
    errorMessage = message.trim();
  }

  void _resetProgress() {
    progress = 0;
    message = '';
    errorCode = '';
    errorMessage = '';
    logs = const <String>[];
  }

  void _resetForDevice(String id) {
    selectedDeviceId = id;
    chip = null;
    _clearFirmware();
    _resetProgress();
    stage = UsbFlashStage.idle;
  }

  Future<void> refreshDevices() async {
    if (busy || loadingDevices) return;
    loadingDevices = true;
    _notify();
    try {
      final bool host = await _transport.hasUsbHost();
      usbHostAvailable = host;
      final List<UsbDeviceInfo> list = host ? await _transport.listDevices() : const <UsbDeviceInfo>[];
      if (_disposed) return;
      devices = list;
      if (!list.any((UsbDeviceInfo d) => d.id == selectedDeviceId)) {
        _selectDeviceInternal(list.isEmpty ? '' : list.first.id);
      }
    } on UsbFlashException catch (e) {
      if (_disposed) return;
      _fail(e.code, e.message);
    } catch (_) {
      if (_disposed) return;
      _fail('usb_error');
    } finally {
      loadingDevices = false;
      _notify();
    }
  }

  void selectDevice(String id) {
    if (busy || id == selectedDeviceId) return;
    _selectDeviceInternal(id);
    _notify();
  }

  void _selectDeviceInternal(String id) {
    if (id == selectedDeviceId) return;
    _resetForDevice(id);
  }

  /// 读取冷启动时由 USB 插入 intent 带入的设备并自动接管检测。
  Future<void> consumePendingAttach() async {
    if (_disposed || busy) return;
    try {
      final String? deviceId = await _transport.consumeAttachedDevice();
      if (_disposed || deviceId == null || deviceId.isEmpty) return;
      await _autoTakeover(deviceId);
    } on UsbFlashException {
      // 无原生通道或读取失败时忽略，页面仍可手动刷新。
    }
  }

  /// 插入设备后自动接管：切到该设备并直接检测芯片（触发系统 USB 权限申请）。
  Future<void> _autoTakeover(String deviceId) async {
    if (_disposed || busy) return;
    final DateTime now = DateTime.now();
    if (deviceId == _lastAttachId && now.difference(_lastAttachAt) < const Duration(seconds: 2)) {
      return;
    }
    _lastAttachId = deviceId;
    _lastAttachAt = now;
    openPageRequest.value += 1;
    if (devices.every((UsbDeviceInfo d) => d.id != deviceId)) {
      try {
        final List<UsbDeviceInfo> list = await _transport.listDevices();
        if (_disposed) return;
        usbHostAvailable = true;
        devices = list;
      } on UsbFlashException {
        // 列表刷新失败时按现有列表处理。
      }
    }
    if (_disposed || busy) return;
    String targetId = deviceId;
    if (devices.every((UsbDeviceInfo d) => d.id != targetId)) {
      if (devices.length == 1) {
        targetId = devices.first.id;
      } else {
        _notify();
        return;
      }
    }
    _resetForDevice(targetId);
    _notify();
    await detectChip();
  }

  void _handleDetach(String? deviceId) {
    if (_disposed) return;
    final bool isSelected = deviceId == null || deviceId.isEmpty || deviceId == selectedDeviceId;
    if (!isSelected) {
      unawaited(refreshDevices());
      return;
    }
    if (busy) return;
    final List<UsbDeviceInfo> remaining = deviceId == null || deviceId.isEmpty
        ? const <UsbDeviceInfo>[]
        : devices.where((UsbDeviceInfo d) => d.id != deviceId).toList(growable: false);
    devices = remaining;
    _resetForDevice('');
    if (remaining.isNotEmpty) {
      _selectDeviceInternal(remaining.first.id);
    }
    _notify();
    unawaited(refreshDevices());
  }

  Future<void> detectChip() async {
    if (busy) return;
    final String deviceId = selectedDeviceId;
    if (deviceId.isEmpty) {
      _fail('no_device');
      _notify();
      return;
    }
    chip = null;
    _clearFirmware();
    _resetProgress();
    stage = UsbFlashStage.detecting;
    _notify();
    try {
      final UsbChipInfo info = await _transport.detectChip(deviceId);
      if (_disposed) return;
      chip = info;
      stage = UsbFlashStage.idle;
    } on UsbFlashException catch (e) {
      if (_disposed) return;
      _fail(e.code, e.message);
    } catch (_) {
      if (_disposed) return;
      _fail('usb_error');
    }
    _notify();
  }

  /// 选择固件 ZIP（与本地 OTA 相同的签名包），校验签名/完整性/芯片匹配后暂存。
  void selectFirmwareZip(List<int> zipBytes, {required String name}) {
    if (busy) return;
    final UsbChipInfo? currentChip = chip;
    if (currentChip == null) {
      _fail('no_chip');
      _notify();
      return;
    }
    try {
      final FirmwareReleasePackage package = unpackFirmwareZip(
        zipBytes,
        zipName: name,
        expectedBoard: currentChip.chip,
      );
      _package = package;
      _firmwareBytes = package.firmware;
      firmwareName = name;
      _resetProgress();
      stage = UsbFlashStage.idle;
    } on FirmwareReleaseException catch (e) {
      _clearFirmware();
      _resetProgress();
      _fail(e.code);
    } catch (_) {
      _clearFirmware();
      _resetProgress();
      _fail('invalid_package');
    }
    _notify();
  }

  /// 写入前复验签名、全部镜像完整性/镜像头与芯片匹配。
  void _verifyPackageForWrite(FirmwareReleasePackage package, String board) {
    verifyManifestSignature(
      package.manifestBytes,
      package.signature,
      publicKeyHex: kFirmwareSigningPublicKeyHex,
    );
    verifyFirmwareIntegrity(package.manifest, package.firmware);
    verifyFirmwareImage(package.firmware, board);
    verifyImageMetaIntegrity(
      package.manifest.bootloader,
      package.bootloader,
      sizeCode: 'bootloader_size_mismatch',
      checksumCode: 'bootloader_checksum_mismatch',
    );
    verifyBootloaderImage(package.manifest.bootloader, package.bootloader, board);
    verifyImageMetaIntegrity(
      package.manifest.partitionTable,
      package.partitionTable,
      sizeCode: 'partition_table_size_mismatch',
      checksumCode: 'partition_table_checksum_mismatch',
    );
    verifyPartitionTableImage(package.partitionTable);
  }

  Future<void> startFlash() async {
    if (busy) return;
    final String deviceId = selectedDeviceId;
    final UsbChipInfo? chipInfo = chip;
    final FirmwareReleasePackage? package = _package;
    final Uint8List? bytes = _firmwareBytes;
    if (deviceId.isEmpty) {
      _fail('no_device');
      _notify();
      return;
    }
    if (chipInfo == null) {
      _fail('no_chip');
      _notify();
      return;
    }
    if (package == null || bytes == null) {
      _fail('no_firmware');
      _notify();
      return;
    }
    // 写入前复验签名、全部镜像完整性与芯片匹配。
    try {
      _verifyPackageForWrite(package, chipInfo.chip);
    } on FirmwareReleaseException catch (e) {
      _resetProgress();
      _fail(e.code);
      _notify();
      return;
    }

    final Uint8List otaData = Uint8List(kFirmwareOtaDataSize)
      ..fillRange(0, kFirmwareOtaDataSize, 0xFF);
    final List<UsbFlashImage> images = <UsbFlashImage>[
      UsbFlashImage(
        name: package.manifest.bootloader.filename,
        address: kFirmwareBootloaderOffset,
        bytes: package.bootloader,
      ),
      UsbFlashImage(
        name: package.manifest.partitionTable.filename,
        address: kFirmwarePartitionTableOffset,
        bytes: package.partitionTable,
      ),
      UsbFlashImage(
        name: 'otadata.bin',
        address: kFirmwareOtaDataOffset,
        bytes: otaData,
      ),
      UsbFlashImage(
        name: package.manifest.filename,
        address: kFirmwareAppOffset,
        bytes: bytes,
      ),
    ];

    _resetProgress();
    stage = UsbFlashStage.flashing;
    progress = 0;
    _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);
    _notify();
    try {
      await _transport.flash(
        deviceId: deviceId,
        chip: chipInfo.chip,
        images: images,
        flashMode: kFirmwareFlashMode,
        flashFreq: kFirmwareFlashFreq,
        flashSize: kFirmwareFlashSize,
      );
      if (_disposed) return;
      stage = UsbFlashStage.success;
      progress = 100;
      message = '刷写与 MD5 校验通过，设备正在重启。';
    } on UsbFlashException catch (e) {
      if (_disposed) return;
      _fail(e.code, e.message);
    } catch (_) {
      if (_disposed) return;
      _fail('flash_failed');
    }
    _notify();
  }

  Future<void> cancelFlash() async {
    if (stage != UsbFlashStage.flashing) return;
    message = '正在取消…';
    _notify();
    try {
      await _transport.cancelFlash();
    } catch (_) {
      // 取消失败时以原生最终结果为准。
    }
  }

  Future<dynamic> _onNativeEvent(MethodCall call) async {
    if (_disposed) return null;
    switch (call.method) {
      case 'attached':
        final Object? args = call.arguments;
        final Object? rawId = args is Map ? args['deviceId'] : null;
        if (rawId is String && rawId.isNotEmpty) {
          unawaited(_autoTakeover(rawId));
        }
        return null;
      case 'detached':
        final Object? args = call.arguments;
        final Object? rawId = args is Map ? args['deviceId'] : null;
        _handleDetach(rawId is String ? rawId : null);
        return null;
      case 'progress':
        break;
      default:
        return null;
    }
    if (stage != UsbFlashStage.flashing) return null;
    final UsbFlashProgress? event = UsbFlashProgress.fromMap(call.arguments);
    if (event == null) return null;
    final int next = event.percent.clamp(0, 100);
    if (next > progress) progress = next;
    if (event.message.isNotEmpty) {
      message = event.message;
      if (event.recordLog) {
        logs = <String>[...logs, event.message];
      }
    }
    final DateTime now = DateTime.now();
    if (event.recordLog ||
        next >= 100 ||
        now.difference(_lastProgressNotify).inMilliseconds >= 80) {
      _lastProgressNotify = now;
      _notify();
    }
    return null;
  }
}
