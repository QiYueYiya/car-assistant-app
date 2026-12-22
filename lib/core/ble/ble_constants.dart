import '../protocol/byd_models.dart';

/// 设备名固定前缀（扫描过滤与本地配对记录识别共用）。
const String kBydDeviceNamePrefix = 'BYD-Key-';

/// 将 BLE 异常转换为稳定错误码。
String bleErrorCode(Object e) => e is BydBleException ? e.code : 'error';
