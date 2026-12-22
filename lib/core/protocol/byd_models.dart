import 'byd_protocol.dart';

/// 链路状态（对应开发指南 6.1）。
enum BydLinkState { idle, locating, connecting, discovering, subscribing, handshaking, ready, error }

/// 扫描到的设备。
class DiscoveredDevice {
  const DiscoveredDevice({required this.name, required this.mac, required this.rssi});

  final String name;
  final String mac;
  final int rssi;
}

/// 设备信息（system.info）。
class BydSystemInfo {
  const BydSystemInfo({
    required this.protocolVersion,
    required this.firmwareVersion,
    required this.deviceName,
    required this.capabilities,
    required this.maxFramePayload,
    required this.maxMessage,
    required this.maxImageSize,
    required this.sha256,
    required this.partition,
    this.board = '',
  });

  final int protocolVersion;
  final String firmwareVersion;
  final String deviceName;
  final int capabilities;
  final int maxFramePayload;
  final int maxMessage;
  final int maxImageSize;
  final bool sha256;
  final String partition;

  /// 设备类型（`esp32c3` / `esp32s3`），用于选择 GitHub Release 固件包。
  final String board;

  factory BydSystemInfo.fromTlv(TlvReader tlv) => BydSystemInfo(
        protocolVersion: tlv.u8(0x01) ?? 0,
        firmwareVersion: tlv.string(0x02) ?? '',
        deviceName: tlv.string(0x03) ?? '',
        capabilities: tlv.u32(0x04) ?? 0,
        maxFramePayload: tlv.u16(0x05) ?? 8,
        maxMessage: tlv.u16(0x06) ?? 2048,
        maxImageSize: tlv.u32(0x07) ?? 0,
        sha256: tlv.boolean(0x08) ?? false,
        partition: tlv.string(0x09) ?? '',
        board: (tlv.string(0x0A) ?? '').trim().toLowerCase(),
      );
}

/// 蓝牙状态（ble.get_status）。
class BydBleStatus {
  const BydBleStatus({
    required this.name,
    required this.online,
    required this.hidReady,
    required this.appSessions,
    required this.rssi,
    required this.bonds,
    required this.maxBonds,
    required this.pairingWindow,
    required this.remainingSeconds,
    required this.otaBusy,
  });

  final String name;
  final bool online;
  final bool hidReady;
  final int appSessions;
  final int rssi;
  final int bonds;
  final int maxBonds;
  final bool pairingWindow;
  final int remainingSeconds;
  final bool otaBusy;

  factory BydBleStatus.fromTlv(TlvReader tlv) => BydBleStatus(
        name: tlv.string(0x01) ?? '',
        online: (tlv.u8(0x09) ?? 0) != 0,
        hidReady: (tlv.u8(0x0A) ?? 0) != 0,
        appSessions: tlv.u8(0x0B) ?? 0,
        rssi: tlv.i8(0x0C) ?? 0,
        bonds: tlv.u8(0x07) ?? 0,
        maxBonds: tlv.u8(0x08) ?? 3,
        pairingWindow: tlv.boolean(0x05) ?? false,
        remainingSeconds: tlv.i32(0x06) ?? 0,
        otaBusy: tlv.boolean(0x0D) ?? false,
      );
}

/// 控车结果块（control.get_result / 0x8001）。
class BydControlResult {
  const BydControlResult({
    required this.available,
    this.command = 0,
    this.result = '',
    this.reason = '',
    this.rejectCode = 0,
    this.verdict = '',
    this.lockState = '',
    this.elapsedMs = 0,
    this.acAttempted = false,
    this.acResult = 'none',
  });

  final bool available;
  final int command;
  final String result;
  final String reason;
  final int rejectCode;
  final String verdict;
  final String lockState;
  final int elapsedMs;
  final bool acAttempted;
  final String acResult;

  bool get ok => available && (result == 'ok' || result == 'OK' || result == 'success');

  factory BydControlResult.fromTlv(TlvReader tlv) => BydControlResult(
        available: tlv.boolean(0x10) ?? false,
        command: tlv.u8(0x11) ?? 0,
        result: tlv.string(0x12) ?? '',
        reason: tlv.string(0x13) ?? '',
        rejectCode: tlv.u8(0x14) ?? 0,
        verdict: tlv.string(0x15) ?? '',
        lockState: tlv.string(0x16) ?? '',
        elapsedMs: tlv.u32(0x17) ?? 0,
        acAttempted: tlv.boolean(0x18) ?? false,
        acResult: tlv.string(0x19) ?? 'none',
      );
}

/// 自动化配置（AutoConfig 15 字段；原 0x03 已移除，0x0E 为总开关，0x10 为锁车联动间隔）。
class BydAutoConfig {
  const BydAutoConfig({
    required this.autoUnlock,
    required this.autoLock,
    required this.autoEnabled,
    required this.unlockAc,
    required this.lockPowerOff,
    required this.lockCloseWindows,
    required this.powerCmd,
    required this.windowCmd,
    required this.near,
    required this.far,
    required this.cooldown,
    required this.timeout,
    required this.nearSamples,
    required this.farSamples,
    required this.lockStepMs,
  });

  final bool autoUnlock;
  final bool autoLock;
  final bool autoEnabled;
  final bool unlockAc;
  final bool lockPowerOff;
  final bool lockCloseWindows;
  final int powerCmd;
  final int windowCmd;
  final int near;
  final int far;
  final int cooldown;
  final int timeout;
  final int nearSamples;
  final int farSamples;
  final int lockStepMs;

  static const BydAutoConfig defaults = BydAutoConfig(
    autoUnlock: false,
    autoLock: false,
    autoEnabled: false,
    unlockAc: false,
    lockPowerOff: false,
    lockCloseWindows: false,
    powerCmd: 0x08,
    windowCmd: 0x0C,
    near: -85,
    far: -90,
    cooldown: 30,
    timeout: 45,
    nearSamples: 1,
    farSamples: 3,
    lockStepMs: 1000,
  );

  factory BydAutoConfig.fromTlv(TlvReader tlv) => BydAutoConfig(
        autoUnlock: tlv.boolean(0x01) ?? false,
        autoLock: tlv.boolean(0x02) ?? false,
        autoEnabled: tlv.boolean(0x0E) ?? false,
        unlockAc: tlv.boolean(0x04) ?? false,
        lockPowerOff: tlv.boolean(0x05) ?? false,
        lockCloseWindows: tlv.boolean(0x06) ?? false,
        powerCmd: tlv.u8(0x07) ?? 0x08,
        windowCmd: tlv.u8(0x08) ?? 0x0C,
        near: tlv.i8(0x09) ?? -85,
        far: tlv.i8(0x0A) ?? -90,
        cooldown: tlv.u16(0x0B) ?? 30,
        timeout: tlv.u16(0x0C) ?? 45,
        nearSamples: tlv.u8(0x0D) ?? 1,
        farSamples: tlv.u8(0x0F) ?? 3,
        lockStepMs: tlv.u16(0x10) ?? 1000,
      );

  void writeTo(TlvWriter w) {
    w.boolean(0x01, autoUnlock);
    w.boolean(0x02, autoLock);
    w.boolean(0x04, unlockAc);
    w.boolean(0x05, lockPowerOff);
    w.boolean(0x06, lockCloseWindows);
    w.u8(0x07, powerCmd);
    w.u8(0x08, windowCmd);
    w.i8(0x09, near);
    w.i8(0x0A, far);
    w.u16(0x0B, cooldown);
    w.u16(0x0C, timeout);
    w.u8(0x0D, nearSamples);
    w.boolean(0x0E, autoEnabled);
    w.u8(0x0F, farSamples);
    w.u16(0x10, lockStepMs);
  }
}

/// OTA 状态（ota.info）。
class BydOtaInfo {
  const BydOtaInfo({
    required this.version,
    required this.partition,
    required this.maxImageSize,
    required this.sha256,
    required this.state,
    required this.sessionId,
    required this.size,
    required this.received,
    required this.written,
    required this.chunkMax,
    required this.window,
  });

  final String version;
  final String partition;
  final int maxImageSize;
  final bool sha256;
  final String state;
  final int sessionId;
  final int size;
  final int received;
  final int written;
  final int chunkMax;
  final int window;

  factory BydOtaInfo.fromTlv(TlvReader tlv) => BydOtaInfo(
        version: tlv.string(0x01) ?? '',
        partition: tlv.string(0x02) ?? '',
        maxImageSize: tlv.u32(0x03) ?? 0,
        sha256: tlv.boolean(0x04) ?? false,
        state: tlv.string(0x05) ?? 'idle',
        sessionId: tlv.u32(0x06) ?? 0,
        size: tlv.u32(0x07) ?? 0,
        received: tlv.u32(0x08) ?? 0,
        written: tlv.u32(0x09) ?? 0,
        chunkMax: tlv.u16(0x0A) ?? 0,
        window: tlv.u32(0x0B) ?? 8192,
      );
}

/// BLE 异常：`code` 为稳定原因标识。
class BydBleException implements Exception {
  const BydBleException(this.code);

  final String code;

  @override
  String toString() => 'BydBleException($code)';
}
