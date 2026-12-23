import 'package:flutter/foundation.dart';

import 'app_update_errors.dart';
import 'app_update_service.dart';

/// APP 自更新检查控制器：仅负责检查中状态、错误码与重入保护，不自动检查。
class AppUpdateController extends ChangeNotifier {
  AppUpdateController(this._service);

  final AppUpdateService _service;
  bool _checking = false;
  bool _disposed = false;
  String? _errorCode;

  bool get checking => _checking;
  String? get errorCode => _errorCode;

  /// 检查更新：有新版本返回 [AppReleaseInfo]，无更新返回 null，失败时记录 [errorCode]。
  Future<AppReleaseInfo?> checkForUpdate() async {
    if (_checking) return null;
    _checking = true;
    _errorCode = null;
    if (!_disposed) notifyListeners();
    try {
      return await _service.checkForUpdate();
    } on AppUpdateException catch (e) {
      _errorCode = e.code;
      return null;
    } catch (_) {
      _errorCode = AppUpdateErrorCode.unknown;
      return null;
    } finally {
      _checking = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
