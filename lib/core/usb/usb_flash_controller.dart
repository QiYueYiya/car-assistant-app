import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../ota/firmware_release_service.dart';
import 'usb_flash_errors.dart';
import 'usb_flash_service.dart';

/// 刷写 app 分区地址与分区容量（与固件 `min_spiffs.csv` 的 app0 保持一致）。
const int kUsbFlashAppOffset = 0x10000;
const int kUsbFlashAppPartitionSize = 0x1E0000;

enum UsbFlashStage { idle, detecting, flashing, success, error }

/// USB 刷写状态机：枚举 USB 串口设备 → 检测芯片 → 选择并校验签名固件 ZIP →
/// 经原生 USB 通道写入 app 分区并校验 MD5。
class UsbFlashController extends ChangeNotifier {
  UsbFlashController({UsbFlashTransport? transport})
      : _transport = transport ?? MethodChannelUsbFlashTransport() {
    _transport.setEventHandler(_onNativeEvent);
  }

  final UsbFlashTransport _transport;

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
  bool _disposed = false;

  bool get busy => stage == UsbFlashStage.detecting || stage == UsbFlashStage.flashing;
  bool get hasChip => chip != null;
  bool get hasFirmware => _firmwareBytes != null && _package != null;
  bool get canFlash => !busy && hasChip && hasFirmware && selectedDeviceId.isNotEmpty;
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
    super.dispose();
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
    selectedDeviceId = id;
    chip = null;
    _clearFirmware();
    _resetProgress();
    if (stage != UsbFlashStage.idle) stage = UsbFlashStage.idle;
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
    message = '正在检测芯片型号（首次连接请允许 USB 权限）…';
    _notify();
    try {
      final UsbChipInfo info = await _transport.detectChip(deviceId);
      if (_disposed) return;
      chip = info;
      stage = UsbFlashStage.idle;
      message = '';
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
      _verifyImageChip(package.firmware, currentChip.chip);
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

  void _verifyImageChip(Uint8List image, String board) {
    final int expectedChipId = switch (board) {
      'esp32c3' => 5,
      'esp32s3' => 9,
      _ => -1,
    };
    if (expectedChipId < 0) {
      throw const FirmwareReleaseException('unsupported_board');
    }
    if (image.length < 24 || image[0] != 0xE9) {
      throw const FirmwareReleaseException('firmware_image_invalid');
    }
    final int chipId = image[12] | (image[13] << 8);
    if (chipId != expectedChipId) {
      throw const FirmwareReleaseException('firmware_image_invalid');
    }
    if (image.length > kUsbFlashAppPartitionSize) {
      throw const FirmwareReleaseException('firmware_too_large');
    }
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
    // 写入前复验签名、固件完整性、镜像头与芯片匹配。
    try {
      verifyManifestSignature(
        package.manifestBytes,
        package.signature,
        publicKeyHex: kFirmwareSigningPublicKeyHex,
      );
      verifyFirmwareIntegrity(package.manifest, bytes);
      _verifyImageChip(bytes, chipInfo.chip);
    } on FirmwareReleaseException catch (e) {
      _resetProgress();
      _fail(e.code);
      _notify();
      return;
    }

    _resetProgress();
    stage = UsbFlashStage.flashing;
    progress = 0;
    message = '正在校验固件文件…';
    _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);
    _notify();
    try {
      await _transport.flash(
        deviceId: deviceId,
        chip: chipInfo.chip,
        imageName: package.manifest.filename,
        address: kUsbFlashAppOffset,
        bytes: bytes,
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
    if (_disposed || call.method != 'progress') return null;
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
