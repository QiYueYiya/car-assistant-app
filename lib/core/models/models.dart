// 领域模型与展示辅助（从 app_state.dart 抽离，统一由 core/models 提供）。

enum LockPhase { unknown, unlocked, locked, busy }

enum OtaPhase { idle, checking, available, preparing, receiving, finished, error }

/// 本地扫描到的蓝牙设备。
class ScanDevice {
  const ScanDevice({required this.name, required this.mac, required this.rssi});

  final String name;
  final String mac;
  final int rssi;
}

/// 钥匙记录：Legacy（28 位十六进制密码）或 DK。
class KeyRecord {
  const KeyRecord({
    required this.family,
    required this.mac,
    this.addrType = '0',
    this.uid = '',
    this.pwd = '',
    this.slot = '1',
    this.dk = '',
  });

  final String family;
  final String mac;
  final String addrType;
  final String uid;
  final String pwd;
  final String slot;
  final String dk;

  bool get isLegacy => family == 'legacy';
  String get name => isLegacy ? 'Legacy' : 'DK';
  String get maskedMac => maskMac(mac);

  /// 卡片主标题：Legacy 显示 UID 掩码（第 4-7 位，通常为手机号）；DK 显示「DK 钥匙」。
  String get displayTitle {
    if (!isLegacy) return 'DK 钥匙';
    final String value = uid.trim();
    if (value.isEmpty || value.replaceAll('*', '').isEmpty) return 'Legacy 钥匙';
    return maskUid(value);
  }

  /// 卡片副标题：MAC 不含冒号，掩码前 8 位、仅保留后 4 位。
  String get maskedMacHalf => maskMacHalf(mac);

  String get addrTypeText => keyAddrTypeText(addrType);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'family': family,
        'mac': mac,
        'addrType': addrType,
        'uid': uid,
        'pwd': pwd,
        'slot': slot,
        'dk': dk,
      };

  static KeyRecord fromJson(Map<String, dynamic> json) => KeyRecord(
        family: json['family'] as String? ?? 'legacy',
        mac: json['mac'] as String? ?? '',
        addrType: json['addrType'] as String? ?? '0',
        uid: json['uid'] as String? ?? '',
        pwd: json['pwd'] as String? ?? '',
        slot: json['slot'] as String? ?? '1',
        dk: json['dk'] as String? ?? '',
      );
}

String maskMac(String mac) {
  final String clean = mac.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
  if (clean.length < 4) return '••••';
  return '•••• ${clean.substring(clean.length - 4)}';
}

/// 去掉 MAC 分隔符并转大写，得到 12 位十六进制字符串。
String normalizeMac(String mac) => mac.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();

/// 格式化为带冒号的大写 MAC（AA:BB:CC:DD:EE:FF）；非法输入原样返回。
String formatMacColon(String mac) {
  final String clean = normalizeMac(mac);
  if (clean.length != 12) return mac;
  return List<String>.generate(6, (int i) => clean.substring(i * 2, i * 2 + 2)).join(':');
}

/// UID 掩码：UID 通常为 11 位手机号，只需掩码第 4-7 位（如 138****5678）。
String maskUid(String uid) {
  final String s = uid.trim();
  if (s.isEmpty) return '—';
  if (s.length >= 8) return '${s.substring(0, 3)}****${s.substring(7)}';
  if (s.length <= 2) return '*' * s.length;
  final int head = s.length >= 5 ? 2 : 1;
  final int tail = s.length >= 5 ? 2 : 1;
  return '${s.substring(0, head)}${'*' * (s.length - head - tail)}${s.substring(s.length - tail)}';
}

String _macHexChars(String mac) {
  final String trimmed = mac.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.contains(':')) {
    final List<String> parts = trimmed.split(':').map((String e) => e.trim().toUpperCase()).toList();
    if (parts.length != 6 || parts.any((String e) => e.length != 2)) return '';
    return parts.join();
  }
  final String clean = normalizeMac(trimmed);
  return clean.length == 12 ? clean : '';
}

/// MAC 显示掩码：不含冒号，仅掩码前 8 位，保留后 4 位，如 ********2A11。
String maskMacHalf(String mac) {
  final String hex = _macHexChars(mac);
  if (hex.isEmpty) return '—';
  return '${'*' * 8}${hex.substring(8)}';
}

/// 地址类型文案：0 公开（推荐）/ 1 随机（备用）。
String keyAddrTypeText(String value) => value.trim() == '1' ? '随机(备用)' : '公开(推荐)';

/// 车控操作结果转中文提示：成功统一显示「操作成功」。
String controlResultText(String result) => switch (result) {
      '' || 'OK' => '操作成功',
      'not_ready' => '设备未就绪',
      _ => result,
    };

/// 连接/配对结果转中文提示。
String connectionResultText(String code) => switch (code) {
      '' || 'OK' => '操作成功',
      'not_ready' => '设备未就绪',
      'invalid_mac' => '设备地址无效',
      'pair_timeout' => '配对超时，请确认已按下设备 BOOT 键后重试',
      'pair_failed' => '配对失败，请确认设备配对窗口已开启后重试',
      'cancelled' => '已取消配对',
      'connect_failed' => '连接失败',
      'timeout' => '操作超时',
      'unauthorized' => '设备未授权，请重新配对',
      'service_missing' => '未找到设备服务',
      'subscribe_failed' => '订阅设备事件失败',
      'disconnected' => '设备已断开',
      _ => code,
    };

String logLevelText(String level) => switch (level) {
      'error' => '错误',
      'warn' => '警告',
      'debug' => '调试',
      _ => '信息',
    };

/// 日志保存期限：超过期限的日志在加载、写入与切换期限时清理。
enum LogRetention {
  oneDay('1天', Duration(days: 1)),
  threeDays('3天', Duration(days: 3)),
  sevenDays('7天', Duration(days: 7)),
  forever('永久', null);

  const LogRetention(this.label, this.duration);

  final String label;
  final Duration? duration;
}

class BondEntry {
  BondEntry({
    required this.id,
    required this.maskedMac,
    this.mac = '',
    this.name = '',
    this.connected = false,
    this.hidReady = false,
    this.appSession = false,
  });

  final int id;
  final String maskedMac;

  /// 完整 MAC（带冒号）；配对列表由 APP 本地维护，不再取固件 bond.list 的手机条目。
  final String mac;
  final String name;
  final bool connected;
  final bool hidReady;
  final bool appSession;
}

class LogEntry {
  const LogEntry({
    required this.time,
    required this.level,
    required this.tag,
    required this.message,
    this.timestamp = 0,
  });

  final String time;
  final String level;
  final String tag;
  final String message;

  /// 写入时刻（毫秒时间戳）；旧记录或测试手造数据可为 0，写入日志列表时自动补齐。
  final int timestamp;

  LogEntry withTimestamp(int value) => LogEntry(
        time: time,
        level: level,
        tag: tag,
        message: message,
        timestamp: value,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'time': time,
        'level': level,
        'tag': tag,
        'message': message,
        'ts': timestamp,
      };

  static LogEntry? fromJson(Map<String, dynamic> json) {
    final String? time = json['time'] as String?;
    final String? level = json['level'] as String?;
    final String? tag = json['tag'] as String?;
    final String? message = json['message'] as String?;
    if (time == null || level == null || tag == null || message == null) return null;
    final Object? rawTs = json['ts'];
    return LogEntry(
      time: time,
      level: level,
      tag: tag,
      message: message,
      timestamp: rawTs is num ? rawTs.toInt() : 0,
    );
  }
}

/// 自动化 14 字段，与固件 AutoConfig 编码一一对应（0x03 已移除，0x0E 为总开关，0x0F 为远离采样）。
class AutoConfig {
  const AutoConfig({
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

  static const AutoConfig defaults = AutoConfig(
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

  AutoConfig copyWith({
    bool? autoUnlock,
    bool? autoLock,
    bool? autoEnabled,
    bool? unlockAc,
    bool? lockPowerOff,
    bool? lockCloseWindows,
    int? powerCmd,
    int? windowCmd,
    int? near,
    int? far,
    int? cooldown,
    int? timeout,
    int? nearSamples,
    int? farSamples,
    int? lockStepMs,
  }) {
    return AutoConfig(
      autoUnlock: autoUnlock ?? this.autoUnlock,
      autoLock: autoLock ?? this.autoLock,
      autoEnabled: autoEnabled ?? this.autoEnabled,
      unlockAc: unlockAc ?? this.unlockAc,
      lockPowerOff: lockPowerOff ?? this.lockPowerOff,
      lockCloseWindows: lockCloseWindows ?? this.lockCloseWindows,
      powerCmd: powerCmd ?? this.powerCmd,
      windowCmd: windowCmd ?? this.windowCmd,
      near: near ?? this.near,
      far: far ?? this.far,
      cooldown: cooldown ?? this.cooldown,
      timeout: timeout ?? this.timeout,
      nearSamples: nearSamples ?? this.nearSamples,
      farSamples: farSamples ?? this.farSamples,
      lockStepMs: lockStepMs ?? this.lockStepMs,
    );
  }

  /// 按固件合法范围约束近/远场：far ∈ [-110, near-1]，near ∈ [far+1, -20]。
  AutoConfig withThresholds({int? near, int? far}) {
    int n = (near ?? this.near).clamp(-100, -20);
    int f = (far ?? this.far).clamp(-110, -21);
    if (n <= f) {
      if (near != null) {
        f = (n - 1).clamp(-110, -21);
      } else {
        n = (f + 1).clamp(-100, -20);
      }
    }
    return copyWith(near: n, far: f);
  }
}
