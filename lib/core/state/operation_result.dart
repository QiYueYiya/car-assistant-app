import 'package:flutter/foundation.dart';

/// 跨控件的最近操作结果（提示文案与错误原因）。
class OperationResult extends ChangeNotifier {
  String lastResult = 'unavailable';
  String? lastReason;
  bool lastSystemUnbindFailed = false;

  void setResult(String code, String? reason) {
    lastResult = code;
    lastReason = reason;
    notifyListeners();
  }

  void setUnavailable() {
    lastResult = 'unavailable';
    notifyListeners();
  }

  void setReason(String? reason) {
    lastReason = reason;
    notifyListeners();
  }

  void setSystemUnbindFailed(bool value) {
    lastSystemUnbindFailed = value;
    notifyListeners();
  }
}
