import 'dart:async';

import 'package:flutter/foundation.dart';

import '../protocol/byd_models.dart';
import '../protocol/byd_protocol.dart';
import '../ble/ble_transport.dart';
import '../models/auto_config_mapper.dart';
import '../models/models.dart';

/// 自动化配置控制器：串行提交 `auto.set_config`，基于最新配置应用变更，
/// 失败仅回滚与本次提交匹配的值；独立通知，页面可直接监听本控制器。
class AutoController extends ChangeNotifier {
  AutoController({
    required this.ble,
    required this.isConnected,
    required this.onResult,
  });

  final BleTransport ble;
  final bool Function() isConnected;
  final void Function(String result, String? reason) onResult;

  AutoConfig config = AutoConfig.defaults;

  Future<void> _chain = Future<void>.value();
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  /// 串行提交自动化配置：每次基于执行时的最新配置应用 [update]，避免并发请求用旧快照互相覆盖。
  Future<void> updateWith(AutoConfig Function(AutoConfig current) update) {
    final Future<void> task = _chain.then((_) => _submit(update));
    _chain = task.catchError((_) {});
    return task;
  }

  /// 兼容旧调用：直接提交指定完整配置（同样串行执行）。
  Future<void> update(AutoConfig next) => updateWith((_) => next);

  Future<void> _submit(AutoConfig Function(AutoConfig current) update) async {
    if (!isConnected()) {
      onResult('not_ready', 'not_ready');
      notifyListeners();
      return;
    }
    final AutoConfig previous = config;
    final AutoConfig next = update(previous);
    config = next;
    notifyListeners();
    try {
      final BydReply r = await ble.request(
        BydOp.autoSetConfig,
        build: (TlvWriter w) => next.toBydAuto().writeTo(w),
        timeout: const Duration(seconds: 6),
      );
      if (_disposed) return;
      if (!r.ok) {
        // 仅在当前值仍为本次提交值时回滚，避免覆盖排队中的更新。
        if (config == next) config = previous;
        onResult(r.errorText, r.errorText);
      } else {
        config = BydAutoConfig.fromTlv(r.tlv).toAutoConfig();
        onResult('OK', null);
      }
    } catch (e) {
      if (_disposed) return;
      if (config == next) config = previous;
      final String code = e is BydBleException ? e.code : 'error';
      onResult(code, code);
    }
    notifyListeners();
  }

  /// 设备主动上报或刷新得到的协议层配置。
  void applyRemoteByd(BydAutoConfig next, {bool notify = true}) =>
      applyRemote(next.toAutoConfig(), notify: notify);

  /// 设备主动上报或刷新得到的配置。
  void applyRemote(AutoConfig next, {bool notify = true}) {
    config = next;
    if (notify) notifyListeners();
  }

  /// 恢复出厂后重置为默认配置。
  void reset({bool notify = true}) {
    config = AutoConfig.defaults;
    if (notify) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
