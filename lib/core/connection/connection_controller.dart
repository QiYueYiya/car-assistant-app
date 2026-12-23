import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auto/auto_controller.dart';
import '../ble/ble_transport.dart';
import '../control/control_controller.dart';
import '../device/bonds_controller.dart';
import '../logs/logs_controller.dart';
import '../models/models.dart';
import '../ota/ota_controller.dart';
import '../protocol/byd_models.dart';
import '../protocol/byd_protocol.dart';
import '../state/operation_result.dart';

/// BLE 会话控制器：链路状态、设备信息、心跳、刷新与事件分发。
class ConnectionController extends ChangeNotifier {
  ConnectionController({
    required this.ble,
    required this.bleEnabled,
    required this.control,
    required this.auto,
    required this.bonds,
    required this.logs,
    required this.ota,
    required this.result,
  });

  final BleTransport ble;
  final bool bleEnabled;
  final ControlController control;
  final AutoController auto;
  final BondsController bonds;
  final LogsController logs;
  final OtaController ota;
  final OperationResult result;

  final ValueNotifier<int> _revision = ValueNotifier<int>(0);
  /// 设备连接/固件信息版本，供固件页等局部订阅。
  ValueListenable<int> get revision => _revision;

  BydLinkState bleLinkState = BydLinkState.idle;
  String bleLinkError = '';
  String bleName = '';
  String deviceMac = '';
  int? rssi;

  /// 设备固件版本与分区，由连接就绪和 `system.info` 刷新写入。
  String version = '';
  String partition = '';

  bool _disposed = false;
  bool _refreshing = false;
  bool _heartbeatBusy = false;
  Timer? _heartbeatTimer;

  bool get bleConnected => bleLinkState == BydLinkState.ready;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  void onBleStateChanged(BydLinkState s, String reason) {
    if (_disposed) return;
    bleLinkState = s;
    bleLinkError = reason;
    if (s == BydLinkState.ready) {
      if (ble.deviceName.isNotEmpty) bleName = ble.deviceName;
      if (ble.deviceMac.isNotEmpty) deviceMac = ble.deviceMac;
      final BydSystemInfo? info = ble.info;
      if (info != null) {
        if (info.firmwareVersion.isNotEmpty) version = info.firmwareVersion;
        if (info.partition.isNotEmpty) partition = info.partition;
        if (info.deviceName.isNotEmpty) bleName = info.deviceName;
      }
      bonds.rememberFullMac(deviceMac, name: bleName);
      bonds.syncWithConnection(connected: true);
      result.setResult('OK', null);
      _startHeartbeat();
      unawaited(refreshFromDevice());
    } else {
      _heartbeatTimer?.cancel();
      _heartbeatTimer = null;
      control.onDisconnected();
      // 任何非就绪状态（含异常断连）都立即清空连接态展示，避免卡片残留“已连接”。
      rssi = null;
      bonds.syncWithConnection(connected: false);
      if (s == BydLinkState.error && reason.isNotEmpty) result.setReason(reason);
    }
    if (!_disposed) {
      _revision.value += 1;
      notifyListeners();
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 2), (_) => _heartbeatTick());
  }

  /// 定期读取 ble.get_status：既刷新信号值，也能在系统未及时上报断连时主动发现链路失效。
  Future<void> _heartbeatTick() async {
    if (_disposed || !bleConnected || _heartbeatBusy || _refreshing) return;
    if (ota.phase == OtaPhase.receiving) return;
    _heartbeatBusy = true;
    try {
      final BydBleStatus status = await ble.readBleStatus(timeout: const Duration(milliseconds: 1500));
      if (_disposed) return;
      if (status.rssi != rssi) {
        rssi = status.rssi;
        notifyListeners();
      }
    } catch (e) {
      if (_disposed) return;
      logs.addAppLog(level: 'error', tag: 'ble', message: 'heartbeat failed: $e');
      debugPrint('[ble] heartbeat failed: $e');
      ble.markDisconnected('heartbeat_failed');
    } finally {
      _heartbeatBusy = false;
    }
  }

  void handleEvent(int opcode, TlvReader tlv) {
    if (_disposed) return;
    switch (opcode) {
      case BydOp.evtControlResult:
        control.applyControlResult(BydControlResult.fromTlv(tlv));
        break;
      case BydOp.evtControlLockState:
        final String s = tlv.string(0x20) ?? '';
        final bool valid = tlv.boolean(0x21) ?? false;
        control.applyLockState(s, valid);
        break;
      case BydOp.evtAuto:
        final String name = tlv.string(0x20) ?? '';
        if (name == 'config_changed') {
          auto.applyRemoteByd(BydAutoConfig.fromTlv(tlv));
        }
        break;
      case BydOp.evtLog:
        final int lv = tlv.u8(0x01) ?? 2;
        final String level = switch (lv) {
          0 => 'error',
          1 => 'warn',
          2 => 'info',
          _ => 'debug',
        };
        final String tag = tlv.string(0x03) ?? '';
        final String message = tlv.string(0x04) ?? '';
        final DateTime now = DateTime.now();
        final String time = '${now.hour.toString().padLeft(2, '0')}:'
            '${now.minute.toString().padLeft(2, '0')}:'
            '${now.second.toString().padLeft(2, '0')}';
        logs.addLog(LogEntry(time: time, level: level, tag: tag, message: message));
        break;
      case BydOp.evtOtaStarted:
      case BydOp.evtOtaProgress:
      case BydOp.evtOtaDone:
      case BydOp.evtOtaError:
      case BydOp.evtOtaAborted:
        ota.onEvent(opcode, tlv);
        break;
      default:
        break;
    }
  }

  Future<void> refreshFromDevice() async {
    if (_refreshing || !bleConnected) return;
    _refreshing = true;
    try {
      final BydBleStatus status = await ble.readBleStatus();
      if (status.name.isNotEmpty) bleName = status.name;
      rssi = status.rssi;
      bonds.rememberFullMac(deviceMac, name: bleName);

      // 已配对设备列表仅由 APP 本地配对记录维护，禁止读取固件 bond.list：
      // 该列表返回的是 ESP32 绑定过的手机（如 F8:C4:FA 开头的本机），不属于配对设备。
      bonds.syncWithConnection(connected: true);

      final BydAutoConfig ac = await ble.readAutoConfig();
      auto.applyRemoteByd(ac);

      final BydReply reply = await ble.request(BydOp.systemStatus);
      if (reply.ok) {
        control.applySystemStatus(reply.tlv, syncResult: false);
      }

      try {
        final BydOtaInfo oi = await ble.readOtaInfo();
        if (oi.version.isNotEmpty) version = oi.version;
        if (oi.partition.isNotEmpty) partition = oi.partition;
      } catch (_) {
        // OTA 通道异常不影响主流程。
      }

      try {
        await ble.request(BydOp.logStream, build: (TlvWriter w) {
          w.boolean(0x01, true);
          w.u8(0x02, logLevelIndex(logs.logLevel));
        });
      } catch (_) {
        // 日志流开启失败忽略。
      }
      if (!_disposed) {
        _revision.value += 1;
        notifyListeners();
      }
    } catch (e) {
      if (_disposed) return;
      logs.addAppLog(level: 'error', tag: 'ble', message: 'refresh failed: $e');
      debugPrint('[ble] refresh failed $e');
      // 状态刷新失败等待下一次事件或重连。
    } finally {
      _refreshing = false;
    }
  }

  /// 恢复出厂后清空设备连接展示信息（不主动断开链路）。
  void resetAfterFactoryReset() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    bleName = '';
    deviceMac = '';
    rssi = null;
    if (!_disposed) {
      _revision.value += 1;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _revision.dispose();
    super.dispose();
  }
}
