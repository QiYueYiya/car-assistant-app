import 'package:flutter/services.dart';

const String kUsbFlashMethodChannel = 'top.qiyueyi.carassistant/usb_flash';
const String kUsbFlashEventChannel = 'top.qiyueyi.carassistant/usb_flash_events';

/// USB 刷写异常：`code` 为稳定原因码，`message` 为可直接展示的中文提示（可为空）。
class UsbFlashException implements Exception {
  const UsbFlashException(this.code, [this.message = '']);

  final String code;
  final String message;

  @override
  String toString() => 'UsbFlashException($code)';
}

/// Android 侧枚举到的 USB 串口设备。
class UsbDeviceInfo {
  const UsbDeviceInfo({
    required this.id,
    required this.displayName,
    required this.vendorId,
    required this.productId,
    required this.serialNumber,
    required this.driverKind,
    required this.summary,
    required this.isNativeUsb,
    required this.likelyEsp,
  });

  final String id;
  final String displayName;
  final int vendorId;
  final int productId;
  final String? serialNumber;
  final String driverKind;
  final String summary;
  final bool isNativeUsb;
  final bool likelyEsp;

  static UsbDeviceInfo fromMap(Map<Object?, Object?> map) {
    return UsbDeviceInfo(
      id: (map['id'] as String?) ?? '',
      displayName: (map['displayName'] as String?) ?? '',
      vendorId: (map['vendorId'] as num?)?.toInt() ?? 0,
      productId: (map['productId'] as num?)?.toInt() ?? 0,
      serialNumber: map['serialNumber'] as String?,
      driverKind: (map['driverKind'] as String?) ?? '',
      summary: (map['summary'] as String?) ?? '',
      isNativeUsb: map['isNativeUsb'] == true,
      likelyEsp: map['likelyEsp'] == true,
    );
  }
}

/// 检测到的 ESP32 芯片信息。
class UsbChipInfo {
  const UsbChipInfo({
    required this.chip,
    required this.displayName,
    required this.mac,
    required this.secureDownloadMode,
  });

  final String chip;
  final String displayName;
  final String? mac;
  final bool secureDownloadMode;

  static UsbChipInfo fromMap(Map<Object?, Object?> map) {
    return UsbChipInfo(
      chip: (map['chip'] as String?) ?? '',
      displayName: (map['displayName'] as String?) ?? '',
      mac: (map['mac'] as String?)?.trim(),
      secureDownloadMode: map['secureDownloadMode'] == true,
    );
  }
}

/// 刷写进度事件（由原生侧回传）。
class UsbFlashProgress {
  const UsbFlashProgress({
    required this.phase,
    required this.percent,
    required this.message,
    required this.recordLog,
  });

  final String phase;
  final int percent;
  final String message;
  final bool recordLog;

  static UsbFlashProgress? fromMap(Object? raw) {
    if (raw is! Map) return null;
    return UsbFlashProgress(
      phase: (raw['phase'] as String?) ?? '',
      percent: (raw['percent'] as num?)?.toInt() ?? 0,
      message: (raw['message'] as String?) ?? '',
      recordLog: raw['recordLog'] == true,
    );
  }
}

/// 待写入 Flash 的单个镜像（名称、偏移与字节内容）。
class UsbFlashImage {
  const UsbFlashImage({
    required this.name,
    required this.address,
    required this.bytes,
  });

  final String name;
  final int address;
  final Uint8List bytes;
}

/// 平台通道抽象，便于测试注入。
abstract class UsbFlashTransport {
  Future<bool> hasUsbHost();

  Future<List<UsbDeviceInfo>> listDevices();

  Future<UsbChipInfo> detectChip(String deviceId);

  Future<String?> consumeAttachedDevice();

  Future<void> flash({
    required String deviceId,
    required String chip,
    required List<UsbFlashImage> images,
    required String flashMode,
    required String flashFreq,
    required String flashSize,
  });

  Future<void> cancelFlash();

  void setEventHandler(Future<dynamic> Function(MethodCall call)? handler);
}

/// 默认实现：通过 MethodChannel 调用 Android USB 刷写桥。
class MethodChannelUsbFlashTransport implements UsbFlashTransport {
  MethodChannelUsbFlashTransport()
      : _method = const MethodChannel(kUsbFlashMethodChannel),
        _events = const MethodChannel(kUsbFlashEventChannel);

  final MethodChannel _method;
  final MethodChannel _events;

  @override
  void setEventHandler(Future<dynamic> Function(MethodCall call)? handler) {
    _events.setMethodCallHandler(handler);
  }

  @override
  Future<bool> hasUsbHost() async {
    final Object? value = await _invoke<bool>('hasUsbHost');
    return value == true;
  }

  @override
  Future<List<UsbDeviceInfo>> listDevices() async {
    final Object? raw = await _invoke<Object?>('listDevices');
    if (raw is! List) return const <UsbDeviceInfo>[];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map((Map<Object?, Object?> map) => UsbDeviceInfo.fromMap(map))
        .where((UsbDeviceInfo device) => device.id.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<UsbChipInfo> detectChip(String deviceId) async {
    final Object? raw = await _invoke<Object?>(
      'detectChip',
      <String, Object?>{'deviceId': deviceId},
    );
    if (raw is! Map) {
      throw const UsbFlashException('usb_error', '芯片检测失败，请重试。');
    }
    final UsbChipInfo info = UsbChipInfo.fromMap(raw.cast<Object?, Object?>());
    if (info.chip.isEmpty) {
      throw const UsbFlashException('usb_error', '芯片检测失败，请重试。');
    }
    return info;
  }

  @override
  Future<String?> consumeAttachedDevice() async {
    try {
      final Object? id = await _invoke<Object?>('consumeAttachedDevice');
      return id is String && id.isNotEmpty ? id : null;
    } on UsbFlashException {
      return null;
    }
  }

  @override
  Future<void> flash({
    required String deviceId,
    required String chip,
    required List<UsbFlashImage> images,
    required String flashMode,
    required String flashFreq,
    required String flashSize,
  }) async {
    await _invoke<Object?>('flash', <String, Object?>{
      'deviceId': deviceId,
      'chip': chip,
      'flashMode': flashMode,
      'flashFreq': flashFreq,
      'flashSize': flashSize,
      'images': <Map<String, Object?>>[
        for (final UsbFlashImage image in images)
          <String, Object?>{
            'name': image.name,
            'address': image.address,
            'bytes': image.bytes,
          },
      ],
    });
  }

  @override
  Future<void> cancelFlash() async {
    try {
      await _method.invokeMethod<Object?>('cancelFlash');
    } on MissingPluginException {
      // 无原生通道时忽略取消。
    } on PlatformException {
      // 取消请求失败不阻断状态恢复。
    }
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _method.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw UsbFlashException(e.code, e.message ?? '');
    } on MissingPluginException {
      throw const UsbFlashException('usb_unsupported', '当前设备不支持 USB 刷写。');
    }
  }
}
