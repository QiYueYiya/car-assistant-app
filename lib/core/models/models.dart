// 领域模型与展示辅助（从 app_state.dart 抽离，统一由 core/models 提供）。

enum LockPhase { unknown, unlocked, locked, busy }

enum OtaPhase { idle, checking, downloading, available, preparing, receiving, finished, error }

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

/// 固件/蓝牙/业务错误码到中文提示的统一映射；未知错误码使用中文兜底，不直接显示英文码。
const Map<String, String> _userErrorLabels = <String, String>{
  // 参数与业务校验
  'not_ready': '设备未就绪',
  'invalid_mac': '设备地址无效',
  'invalid_addr_type': '地址类型无效',
  'invalid_arg': '参数无效',
  'invalid_uid': 'UID 格式无效',
  'uid_length_must_be_11': 'UID 长度必须为 11 位',
  'invalid_pwd28': '密码格式无效',
  'pwd_length_must_be_28': '密码长度必须为 28 位',
  'pwd_not_hex': '密码必须为十六进制',
  'invalid_dk_hex': '密钥格式无效',
  'invalid_slot': '钥匙槽位无效',
  'invalid_family': '钥匙类型无效',
  'invalid_power_cmd': '熄火命令无效',
  'invalid_window_cmd': '关窗命令无效',
  'invalid_enabled': '开关参数无效',
  'invalid_level': '日志级别无效',
  'invalid_session_id': '会话编号无效',
  'invalid_sha256': '校验值格式无效',
  'invalid_size': '固件大小无效',
  'invalid_chunk_max': '分包大小无效',
  'invalid_chunk': '分包参数无效',
  'invalid_stay_minutes': '驻留时长无效',
  'invalid_stay_enabled': '临时驻留参数无效',
  'invalid_timeout_s': '超时时间无效',
  'invalid_timeout_ms': '超时时间无效',
  'invalid_near': '靠近灵敏度无效',
  'invalid_far': '远离灵敏度无效',
  'invalid_near_samples': '靠近采样次数无效',
  'invalid_far_samples': '远离采样次数无效',
  'invalid_cooldown_s': '动作间隔无效',
  'invalid_lock_step_ms': '联动间隔无效',
  'invalid_auto_enabled': '自动控车开关参数无效',
  'invalid_auto_unlock': '自动解锁参数无效',
  'invalid_auto_lock': '自动锁车参数无效',
  'invalid_unlock_ac': '解锁联动空调参数无效',
  'invalid_power_off': '锁车熄火参数无效',
  'invalid_close_windows': '锁车关窗参数无效',
  'invalid_lock_power_off': '锁车熄火参数无效',
  'invalid_lock_close_windows': '锁车关窗参数无效',
  'invalid_ac': '解锁联动空调参数无效',
  'power_cmd_requires_power_off': '请先开启锁车熄火',
  'window_cmd_requires_close_windows': '请先开启锁车关窗',
  'window_out_of_range': '关窗步骤超出范围',
  'confirm_required': '请先确认操作',
  'not_configured': '未配置钥匙',
  'invalid_key': '钥匙数据无效',
  'invalid_action': '无效操作',
  'key_rejected': '钥匙写入被拒绝',
  'control_rejected_key': '设备拒绝该钥匙',
  'no_bonded_phone': '未绑定手机',
  'bond_store_full': '绑定数量已达上限',
  // 设备状态与忙碌
  'queue_full': '设备繁忙，请稍后再试',
  'busy': '设备忙碌，请稍后再试',
  'radio_busy': '车辆蓝牙忙碌，请稍后再试',
  'ota_busy': 'OTA 升级中，暂不可用',
  'control_busy': '设备正在执行控车，请稍后再试',
  'pair_busy': '正在配对，请稍后再试',
  'confirm_busy': '正在等待按键确认，请稍后再试',
  'pending_timeout': '等待设备空闲超时',
  'ota_unavailable': '固件升级不可用',
  'ble_not_started': '蓝牙尚未启动',
  'ble_unavailable': '蓝牙不可用',
  'ble_unsupported': '设备不支持蓝牙',
  'bluetooth_off': '请先开启蓝牙',
  'control_not_started': '控车服务未就绪',
  'logger_unavailable': '日志服务不可用',
  'proximity_unavailable': '自动控车不可用',
  'storage_unavailable': '设备存储不可用',
  'nvs_write_failed': '保存设备数据失败',
  'nvs_clear_failed': '清除设备数据失败',
  'response_overflow': '响应数据超出限制',
  'unknown': '操作失败，请重试',
  'unknown_opcode': '设备不支持该操作',
  'wrong_channel': '通信通道错误',
  'wrong_connection': '连接已失效，请重新连接',
  'not_found': '未找到目标',
  'delete_failed': '删除失败',
  'auto_rejected': '自动控车设置被拒绝',
  // 蓝牙连接与配对
  'connect_failed': '连接失败，请重试',
  'connect_timeout': '连接超时，请重试',
  'disconnect_timeout': '断开连接超时',
  'discover_failed': '发现设备服务失败',
  'service_missing': '未找到设备服务',
  'subscribe_failed': '订阅设备事件失败',
  'disconnected': '设备已断开',
  'timeout': '操作超时，请重试',
  'unauthorized': '设备未授权，请重新配对',
  'pair_timeout': '配对超时，请确认已按下设备 BOOT 键后重试',
  'pair_failed': '配对失败，请确认设备配对窗口已开启后重试',
  'cancelled': '已取消',
  'aborted': '已取消',
  'user_abort': '已取消',
  'device_not_found': '未找到设备，请靠近设备后重试',
  'gatt_error': '蓝牙通信异常，请重试',
  'version_mismatch': '设备协议版本不匹配',
  // 控车结果与原因
  'link_unavailable': '车辆蓝牙不可用',
  'fail_before_tx': '操作失败，指令未发送',
  'tx_no_ack': '车辆未响应，请重试',
  'rejected': '操作被拒绝',
  'auth_rejected': '车辆认证被拒绝',
  'auth_timeout': '车辆认证超时',
  'auth_write_failed': '车辆认证失败',
  'write_failed': '指令发送失败',
  'no_ack': '车辆未响应，请重试',
  'ack_rejected': '车辆拒绝操作',
  'ack_timeout': '车辆响应超时',
  'status_confirmed': '车辆状态已确认',
  'status_mismatch': '车辆状态核验不一致',
  'ack_only': '车辆已响应，状态未确认',
  'version_invalid': '车辆协议版本无效',
  'ka_invalid': '车辆密钥无效',
  'seed_invalid': '车辆认证数据无效',
  'hook_denied': '操作被禁止',
  'invalid_frame': '数据帧无效',
  'bad_frame': '设备通信异常',
  'invalid_tlv': '设备返回数据异常',
  'empty_frame': '设备通信异常',
  'unexpected_type': '设备通信异常',
  // 固件 OTA
  'verify_failed': '固件校验失败',
  'size_mismatch': '固件大小不一致',
  'size_out_of_range': '固件大小超出范围',
  'sha256_unsupported': '设备不支持固件校验',
  'missing_sha256': '缺少固件校验值',
  'flash_begin_failed': '固件写入初始化失败',
  'flash_write_failed': '固件写入失败',
  'crc_error': '固件数据校验失败',
  'offset_mismatch': '固件数据顺序错误',
  'size_overflow': '固件数据超出大小',
  'data_timeout': '升级超时，请重试',
  'buffer_overflow': '设备接收缓冲溢出',
  'no_active_session': '没有进行中的升级',
  'session_mismatch': '升级会话不匹配',
  'not_finished': '升级尚未完成',
  'reboot_pending': '设备正在重启',
  'ota_start_failed': '升级启动失败',
  'ota_finish_failed': '固件校验失败',
  'ota_abort_failed': '取消升级失败',
  'ota_apply_failed': '应用升级失败',
  'invalid_package': '固件包无效',
  'invalid_zip': '固件压缩包已损坏',
  'package_too_large': '固件包超出大小限制',
  'release_failed': '检查更新失败',
  'firmware_missing': '固件包缺少固件镜像',
  'firmware_checksum_mismatch': '固件校验失败',
  'firmware_size_mismatch': '固件大小不一致',
  'package_checksum_mismatch': '固件包校验失败',
  'missing_signature': '固件包缺少签名文件',
  'invalid_signature': '固件签名校验失败',
  'version_code_mismatch': '固件版本号与版本编码不一致',
  'downgrade_rejected': '云端版本低于设备当前版本，已拒绝降级',
  'version_not_changed': '升级后版本未变化',
  'reconnect_timeout': '设备重启后未重新连接',
  'invalid_session': '升级会话无效',
  'device_type_unknown': '无法识别设备类型',
  'unsupported_board': '不支持的设备类型',
  'ota_error': '升级失败，请重试',
};

/// 将固件/蓝牙错误码转换为中文提示；未知码使用中文兜底。
String userErrorText(String code, {String fallback = '操作失败，请重试'}) {
  final String raw = code.trim();
  if (raw.isEmpty) return fallback;
  final String key = raw.toLowerCase();
  if (key == 'ok' || key == 'success') return '操作成功';
  final String? mapped = _userErrorLabels[key];
  if (mapped != null) return mapped;
  if (key.startsWith('hello_') || key.startsWith('info_')) return '连接设备失败，请重试';
  if (key.startsWith('http_')) return '服务器请求失败，请稍后重试';
  return fallback;
}

/// 通用操作结果文案：空串 / ok 统一为「操作成功」，其余错误码映射为中文。
String actionResultText(String code, {String fallback = '操作失败，请重试'}) {
  final String key = code.trim().toLowerCase();
  if (key.isEmpty || key == 'ok' || key == 'success') return '操作成功';
  return userErrorText(code, fallback: fallback);
}

/// 车控操作结果转中文提示。
String controlResultText(String result) => actionResultText(result, fallback: '操作失败，请重试');

/// 连接/配对结果转中文提示。
String connectionResultText(String code) {
  final String key = code.trim().toLowerCase();
  if (key.isEmpty || key == 'ok' || key == 'success') return '操作成功';
  if (key == 'cancelled') return '已取消配对';
  return userErrorText(code, fallback: '连接失败，请重试');
}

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
