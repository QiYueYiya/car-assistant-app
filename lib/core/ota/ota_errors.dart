import '../models/models.dart';

// OTA 稳定错误码与中文文案映射（供状态层、页面与测试统一引用）。
class OtaErrorCode {
  static const String notReady = 'not_ready';
  static const String deviceTypeUnknown = 'device_type_unknown';
  static const String unsupportedBoard = 'unsupported_board';
  static const String invalidPackage = 'invalid_package';
  static const String invalidZip = 'invalid_zip';
  static const String packageTooLarge = 'package_too_large';
  static const String releaseFailed = 'release_failed';
  static const String firmwareMissing = 'firmware_missing';
  static const String bootloaderMissing = 'bootloader_missing';
  static const String partitionTableMissing = 'partition_table_missing';
  static const String firmwareChecksumMismatch = 'firmware_checksum_mismatch';
  static const String firmwareSizeMismatch = 'firmware_size_mismatch';
  static const String bootloaderChecksumMismatch = 'bootloader_checksum_mismatch';
  static const String bootloaderSizeMismatch = 'bootloader_size_mismatch';
  static const String partitionTableChecksumMismatch = 'partition_table_checksum_mismatch';
  static const String partitionTableSizeMismatch = 'partition_table_size_mismatch';
  static const String invalidFirmwareImage = 'invalid_firmware_image';
  static const String invalidBootloader = 'invalid_bootloader';
  static const String invalidPartitionTable = 'invalid_partition_table';
  static const String packageChecksumMismatch = 'package_checksum_mismatch';
  static const String missingSignature = 'missing_signature';
  static const String invalidSignature = 'invalid_signature';
  static const String versionCodeMismatch = 'version_code_mismatch';
  static const String downgradeRejected = 'downgrade_rejected';
  static const String versionNotChanged = 'version_not_changed';
  static const String reconnectTimeout = 'reconnect_timeout';
  static const String pendingTimeout = 'pending_timeout';
  static const String invalidSession = 'invalid_session';
  static const String cancelled = 'cancelled';
  static const String otaError = 'ota_error';
}

const Map<String, String> _otaErrorLabels = <String, String>{
  OtaErrorCode.notReady: '设备未就绪',
  OtaErrorCode.deviceTypeUnknown: '无法识别设备类型',
  OtaErrorCode.unsupportedBoard: '不支持的设备类型',
  OtaErrorCode.invalidPackage: '固件包无效',
  OtaErrorCode.invalidZip: '固件压缩包已损坏',
  OtaErrorCode.packageTooLarge: '固件包超出大小限制',
  OtaErrorCode.releaseFailed: '检查更新失败',
  OtaErrorCode.firmwareMissing: '固件包缺少固件镜像',
  OtaErrorCode.bootloaderMissing: '固件包缺少引导程序',
  OtaErrorCode.partitionTableMissing: '固件包缺少分区表',
  OtaErrorCode.firmwareChecksumMismatch: '固件校验失败',
  OtaErrorCode.firmwareSizeMismatch: '固件大小不一致',
  OtaErrorCode.bootloaderChecksumMismatch: '引导程序校验失败',
  OtaErrorCode.bootloaderSizeMismatch: '引导程序大小不一致',
  OtaErrorCode.partitionTableChecksumMismatch: '分区表校验失败',
  OtaErrorCode.partitionTableSizeMismatch: '分区表大小不一致',
  OtaErrorCode.invalidFirmwareImage: '固件镜像无效或芯片不匹配',
  OtaErrorCode.invalidBootloader: '引导程序无效或芯片不匹配',
  OtaErrorCode.invalidPartitionTable: '分区表无效',
  OtaErrorCode.packageChecksumMismatch: '固件包校验失败',
  OtaErrorCode.missingSignature: '固件包缺少签名文件',
  OtaErrorCode.invalidSignature: '固件签名校验失败',
  OtaErrorCode.versionCodeMismatch: '固件版本号与版本编码不一致',
  OtaErrorCode.downgradeRejected: '云端版本低于设备当前版本，已拒绝降级',
  OtaErrorCode.versionNotChanged: '升级后版本未变化',
  OtaErrorCode.reconnectTimeout: '设备重启后未重新连接',
  OtaErrorCode.pendingTimeout: '等待设备空闲超时',
  OtaErrorCode.invalidSession: '升级会话无效',
  OtaErrorCode.cancelled: '已取消',
  OtaErrorCode.otaError: '升级失败',
};

/// 将 OTA 错误码翻译为中文提示；未知错误码统一回落中文，不直接显示英文码。
String otaErrorLabel(String code) {
  final String key = code.trim().toLowerCase();
  return _otaErrorLabels[key] ??
      _otaErrorLabels[code] ??
      userErrorText(code, fallback: '升级失败，请重试');
}
