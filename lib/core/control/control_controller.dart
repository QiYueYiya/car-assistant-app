import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/ble_constants.dart';
import '../ble/ble_transport.dart';
import '../models/models.dart';
import '../protocol/byd_models.dart';
import '../protocol/byd_protocol.dart';
import '../state/operation_result.dart';

/// 控车与临时驻留控制器：锁态/快捷动作/驻留倒计时，独立通知。
class ControlController extends ChangeNotifier {
  ControlController({
    required this.ble,
    required this.isConnected,
    required this.readAutoConfig,
    required this.result,
  });

  final BleTransport ble;
  final bool Function() isConnected;
  final AutoConfig Function() readAutoConfig;
  final OperationResult result;

  static const String _stayMinutesPrefKey = 'stay_minutes';

  LockPhase lockPhase = LockPhase.unknown;
  LockPhase _phaseBeforeBusy = LockPhase.unknown;
  Timer? _controlTimeout;
  bool _disposed = false;

  bool get controlBusy => lockPhase == LockPhase.busy;

  // ---------- 临时驻留 ----------
  bool stayActive = false;
  bool stayBusy = false;
  int stayRemainingSec = 0;
  int stayMinutes = 30;
  DateTime? _stayDeadline;
  Timer? _stayTimer;
  final ValueNotifier<int> _stayRevision = ValueNotifier<int>(0);
  ValueListenable<int> get stayRevision => _stayRevision;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> unlock() async {
    if (controlBusy) return;
    await _controlCommand(BydOp.controlUnlock);
  }

  Future<void> lock() async {
    if (controlBusy) return;
    final AutoConfig c = readAutoConfig();
    await _controlCommand(BydOp.controlLock, build: (TlvWriter w) {
      if (c.lockPowerOff) {
        w.boolean(0x01, true);
        w.u8(0x03, c.powerCmd);
      }
      if (c.lockCloseWindows) {
        w.boolean(0x02, true);
        w.u8(0x04, c.windowCmd);
      }
    });
  }

  Future<void> _controlCommand(int opcode, {void Function(TlvWriter w)? build}) async {
    if (!isConnected()) {
      result.setResult('not_ready', 'not_ready');
      notifyListeners();
      return;
    }
    _phaseBeforeBusy = lockPhase;
    lockPhase = LockPhase.busy;
    result.setResult('', null);
    notifyListeners();
    try {
      final BydReply r = await ble.request(opcode, build: build, timeout: const Duration(seconds: 4));
      if (_disposed) return;
      if (!r.ok) {
        _failControl(r.errorText);
        return;
      }
      final bool accepted = r.tlv.boolean(0x01) ?? false;
      if (!accepted) {
        _failControl(r.tlv.string(0x02) ?? 'rejected');
        return;
      }
      _armControlTimeout();
    } catch (e) {
      if (_disposed) return;
      _failControl(bleErrorCode(e));
    }
  }

  void _armControlTimeout() {
    _controlTimeout?.cancel();
    _controlTimeout = Timer(const Duration(seconds: 8), () async {
      if (_disposed || !controlBusy || !isConnected()) return;
      try {
        final BydControlResult cr = await ble.readControlResult();
        if (_disposed) return;
        if (cr.available) {
          applyControlResult(cr);
          return;
        }
      } catch (_) {
        // 查询失败按超时处理。
      }
      if (!_disposed && controlBusy) _failControl('timeout');
    });
  }

  void _failControl(String reason) {
    _controlTimeout?.cancel();
    lockPhase = _phaseBeforeBusy;
    result.setResult(reason, reason);
    notifyListeners();
  }

  void applyControlResult(BydControlResult cr, {bool notify = true, bool updateResult = true}) {
    _controlTimeout?.cancel();
    lockPhase = switch (cr.lockState) {
      'locked' => LockPhase.locked,
      'unlocked' => LockPhase.unlocked,
      _ => cr.command == 0x0201
          ? LockPhase.unlocked
          : cr.command == 0x0202
              ? LockPhase.locked
              : lockPhase == LockPhase.busy
                  ? _phaseBeforeBusy
                  : lockPhase,
    };
    if (updateResult) {
      if (cr.available) {
        result.setResult(
          cr.result.isEmpty ? 'unknown' : cr.result,
          cr.reason.isEmpty || cr.reason == 'none' ? null : cr.reason,
        );
      } else {
        result.setUnavailable();
      }
    }
    if (notify) notifyListeners();
  }

  /// 处理 `evtControlLockState`。
  void applyLockState(String state, bool valid) {
    if (!valid) return;
    _controlTimeout?.cancel();
    if (state == 'locked') {
      lockPhase = LockPhase.locked;
    } else if (state == 'unlocked') {
      lockPhase = LockPhase.unlocked;
    }
    notifyListeners();
  }

  /// 处理 `system.status` 返回的锁态/最近操作结果/临时驻留状态。
  /// [syncResult] 为 false 时只同步锁态与驻留状态，不把固件历史控车结果写回全局操作结果，
  /// 避免连接/刷新页面时把旧失败（如自动控车 fail_before_tx）误提示为本次操作结果。
  void applySystemStatus(TlvReader tlv, {bool notify = true, bool syncResult = true}) {
    final String lockState = tlv.string(0x02) ?? '';
    if (lockState == 'locked') {
      lockPhase = LockPhase.locked;
    } else if (lockState == 'unlocked') {
      lockPhase = LockPhase.unlocked;
    }
    if (tlv.boolean(0x10) == true) {
      applyControlResult(BydControlResult.fromTlv(tlv), notify: false, updateResult: syncResult);
    }
    applyStayStatus(
      tlv.boolean(0x44) ?? false,
      tlv.u32(0x45) ?? 0,
      tlv.u16(0x46),
      notify: false,
    );
    if (notify) notifyListeners();
  }

  Future<void> quickAction(String action) async {
    final int opcode = switch (action) {
      'ac' => BydOp.controlAc,
      'power_off' => BydOp.controlPowerOff,
      'close_windows' => BydOp.controlCloseWindows,
      'trunk' => BydOp.controlOpenTrunk,
      _ => 0,
    };
    if (opcode == 0) return;
    if (!isConnected()) {
      result.setResult('not_ready', 'not_ready');
      notifyListeners();
      return;
    }
    try {
      final BydReply r = await ble.request(opcode, timeout: const Duration(seconds: 4));
      if (_disposed) return;
      if (!r.ok) {
        result.setResult(r.errorText, r.errorText);
      } else if ((r.tlv.boolean(0x01) ?? false) == false) {
        final String reason = r.tlv.string(0x02) ?? 'rejected';
        result.setResult(reason, reason);
      } else {
        result.setResult('OK', null);
      }
    } catch (e) {
      if (_disposed) return;
      final String code = bleErrorCode(e);
      result.setResult(code, code);
    }
    notifyListeners();
  }

  // ---------- 临时驻留 ----------
  Future<void> loadStayMinutes() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final int? saved = prefs.getInt(_stayMinutesPrefKey);
      if (saved != null && saved >= 1 && saved <= 1440) {
        stayMinutes = saved;
        if (!_disposed) notifyListeners();
      }
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  Future<void> _persistStayMinutes() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_stayMinutesPrefKey, stayMinutes);
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  void _resetStayState() {
    _stayTimer?.cancel();
    _stayTimer = null;
    _stayDeadline = null;
    stayActive = false;
    stayRemainingSec = 0;
    if (!_disposed) _stayRevision.value += 1;
  }

  void applyStayStatus(bool active, int remainingSec, int? minutes, {bool notify = true}) {
    if (minutes != null && minutes >= 1 && minutes <= 1440) {
      stayMinutes = minutes;
    }
    if (!active || remainingSec <= 0) {
      _stayTimer?.cancel();
      _stayTimer = null;
      _stayDeadline = null;
      stayActive = false;
      stayRemainingSec = 0;
    } else {
      stayActive = true;
      stayRemainingSec = remainingSec;
      _stayDeadline = DateTime.now().add(Duration(seconds: remainingSec));
      _stayTimer ??= Timer.periodic(const Duration(seconds: 1), (_) => _stayTick());
    }
    if (!_disposed) _stayRevision.value += 1;
    if (notify) notifyListeners();
  }

  void _stayTick() {
    final DateTime? deadline = _stayDeadline;
    if (_disposed || !stayActive || deadline == null) return;
    final int remainMs = deadline.difference(DateTime.now()).inMilliseconds;
    final int remain = remainMs <= 0 ? 0 : (remainMs + 999) ~/ 1000;
    if (remain == stayRemainingSec) return;
    stayRemainingSec = remain;
    if (remain == 0) {
      stayActive = false;
      _stayDeadline = null;
      _stayTimer?.cancel();
      _stayTimer = null;
    }
    _stayRevision.value += 1;
    notifyListeners();
  }

  Future<bool> setStay(bool enabled, {int? minutes}) async {
    if (stayBusy) return false;
    if (!isConnected()) {
      result.setResult('not_ready', 'not_ready');
      notifyListeners();
      return false;
    }
    final int targetMinutes = (minutes ?? stayMinutes).clamp(1, 1440);
    stayBusy = true;
    result.setResult('', null);
    notifyListeners();
    try {
      final BydReply r = await ble.request(
        BydOp.controlSetStay,
        build: (TlvWriter w) {
          w.boolean(0x01, enabled);
          if (enabled) w.u16(0x02, targetMinutes);
        },
        timeout: const Duration(seconds: 4),
      );
      if (!r.ok) {
        result.setResult(r.errorText, r.errorText);
        return false;
      }
      final bool active = r.tlv.boolean(0x01) ?? enabled;
      final int remaining = r.tlv.u32(0x02) ?? 0;
      final int? storedMinutes = r.tlv.u16(0x03);
      if (enabled) {
        stayMinutes = targetMinutes;
        unawaited(_persistStayMinutes());
      }
      applyStayStatus(active, remaining, storedMinutes);
      result.setResult('OK', null);
      return true;
    } catch (e) {
      final String code = bleErrorCode(e);
      result.setResult(code, code);
      return false;
    } finally {
      stayBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// 连接断开时的清理：取消控车超时、复位驻留状态与锁态。
  void onDisconnected() {
    _controlTimeout?.cancel();
    _controlTimeout = null;
    _resetStayState();
    if (lockPhase != LockPhase.unknown) lockPhase = LockPhase.unknown;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _controlTimeout?.cancel();
    _stayTimer?.cancel();
    _stayRevision.dispose();
    super.dispose();
  }
}
