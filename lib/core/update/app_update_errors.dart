/// APP 自更新错误码与中文文案。
class AppUpdateErrorCode {
  static const String invalidRepository = 'invalid_repository';
  static const String invalidVersion = 'invalid_version';
  static const String releaseNotFound = 'release_not_found';
  static const String invalidRelease = 'invalid_release';
  static const String releaseAssetMissing = 'release_asset_missing';
  static const String checksumFileMissing = 'checksum_file_missing';
  static const String networkTimeout = 'network_timeout';
  static const String networkError = 'network_error';
  static const String invalidResponse = 'invalid_response';
  static const String responseTooLarge = 'response_too_large';
  static const String unknown = 'unknown';
}

String appUpdateErrorLabel(String code) {
  if (code.startsWith('http_')) {
    final String status = code.substring(5);
    if (status == '403') return '检查更新失败（访问频率受限，请稍后重试）';
    return '检查更新失败（服务器错误码 $status）';
  }
  return switch (code) {
    AppUpdateErrorCode.invalidRepository => '更新仓库配置无效',
    AppUpdateErrorCode.invalidVersion => '无法识别版本号',
    AppUpdateErrorCode.releaseNotFound => '未找到可用的发布版本',
    AppUpdateErrorCode.invalidRelease => '发布信息格式错误',
    AppUpdateErrorCode.releaseAssetMissing => '最新版本缺少 APP 安装包',
    AppUpdateErrorCode.checksumFileMissing => '最新版本缺少校验文件',
    AppUpdateErrorCode.networkTimeout => '检查更新超时，请检查网络',
    AppUpdateErrorCode.networkError => '检查更新失败，请检查网络连接',
    AppUpdateErrorCode.invalidResponse => '发布信息解析失败',
    AppUpdateErrorCode.responseTooLarge => '发布信息体积异常',
    _ => '检查更新失败',
  };
}
