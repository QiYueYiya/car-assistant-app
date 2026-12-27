import '../models/models.dart' show userErrorText;

/// USB 刷写相关错误码中文文案；未知错误码统一回落中文，不直接显示英文码。
const Map<String, String> _usbFlashErrorLabels = <String, String>{
  'no_device': '请先选择 USB 设备',
  'no_chip': '请先检测芯片',
  'no_firmware': '请先选择固件包',
  'invalid_package': '固件包无效',
  'invalid_package_name': '固件包文件名不符合规范',
  'board_mismatch': '固件包与检测到的芯片不匹配',
  'manifest_missing': '固件包缺少清单文件',
  'manifest_version_mismatch': '固件包版本与文件名不一致',
  'missing_signature': '固件包缺少签名文件',
  'invalid_signature': '固件签名校验失败',
  'invalid_manifest': '固件清单无效',
  'invalid_zip': '固件压缩包已损坏',
  'package_too_large': '固件包超出大小限制',
  'firmware_missing': '固件包缺少固件镜像',
  'bootloader_missing': '固件包缺少引导程序',
  'partition_table_missing': '固件包缺少分区表',
  'firmware_checksum_mismatch': '固件校验失败',
  'firmware_size_mismatch': '固件大小不一致',
  'bootloader_checksum_mismatch': '引导程序校验失败',
  'bootloader_size_mismatch': '引导程序大小不一致',
  'partition_table_checksum_mismatch': '分区表校验失败',
  'partition_table_size_mismatch': '分区表大小不一致',
  'invalid_firmware_image': '固件镜像无效或芯片不匹配',
  'invalid_bootloader': '引导程序无效或芯片不匹配',
  'invalid_partition_table': '分区表无效',
  'unsupported_manifest_schema': '固件清单版本不受支持',
  'project_mismatch': '固件包不属于本应用',
  'version_code_mismatch': '固件版本号与版本编码不一致',
  'app_version_too_low': '当前 APP 版本过低，无法校验该固件包',
  'unsupported_board': '不支持的设备类型',
  'firmware_image_invalid': '固件镜像无效或芯片不匹配',
  'firmware_too_large': '固件超出 app 分区容量',
  'permission_denied': '未获得 USB 设备访问权限',
  'usb_read_failed': 'USB 读取失败',
  'flash_failed': 'USB 刷写失败',
  'usb_error': 'USB 操作失败',
  'usb_unsupported': '当前设备不支持 USB 刷写',
};

String usbFlashErrorLabel(String code, {String fallback = 'USB 操作失败，请重试'}) {
  final String key = code.trim().toLowerCase();
  final String? mapped = _usbFlashErrorLabels[key];
  if (mapped != null) return mapped;
  return userErrorText(code, fallback: fallback);
}
