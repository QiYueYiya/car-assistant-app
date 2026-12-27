import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/widgets.dart';

import '../../core/auto/auto_controller.dart';
import '../../core/ble/ble_transport.dart';
import '../../core/connection/connection_controller.dart';
import '../../core/control/control_controller.dart';
import '../../core/device/bonds_controller.dart';
import '../../core/keys/keys_controller.dart';
import '../../core/logs/logs_controller.dart';
import '../../core/models/models.dart';
import '../../core/ota/firmware_release_service.dart';
import '../../core/ota/ota_controller.dart';
import '../../core/protocol/byd_protocol.dart';
import '../../core/qr/qr_controller.dart';
import '../../core/state/operation_result.dart';
import '../../core/update/app_update_controller.dart';
import '../../core/update/app_update_service.dart';
import '../../core/usb/usb_flash_controller.dart';
import '../../core/watch/watch_qr_service.dart';
import '../../services/ble/byd_ble_client.dart';
import '../theme/theme_controller.dart';

export '../../core/models/models.dart';

/// 应用状态门面与组合根：持有各领域控制器，负责依赖装配、BLE 事件/连接接线、
/// 系统级操作（重启/恢复出厂）与各领域控制器的转发接口。
class AppState {
  /// [bleEnabled] 默认开启真实 BLE 连接；测试环境可关闭以避免插件依赖。
  /// [bleClient] 仅测试注入假 BLE 客户端，默认使用真实 [BydBleClient]。
  AppState({
    ThemeController? themeController,
    this.bleEnabled = true,
    WatchQrService? qrService,
    BleTransport? bleClient,
    FirmwareReleaseService? firmwareReleaseService,
    AppUpdateService? appUpdateService,
  }) : theme = themeController ?? ThemeController() {
    _ble = bleClient ?? BydBleClient();
    _result = OperationResult();
    _logs = LogsController(
      isConnected: () => _session.bleConnected,
      applyRemoteLevel: _applyLogLevelToDevice,
    );
    _auto = AutoController(
      ble: _ble,
      isConnected: () => _session.bleConnected,
      onResult: _result.setResult,
    );
    _control = ControlController(
      ble: _ble,
      isConnected: () => _session.bleConnected,
      readAutoConfig: () => _auto.config,
      result: _result,
    );
    _bonds = BondsController(
      ble: _ble,
      bleEnabled: bleEnabled,
      isConnected: () => _session.bleConnected,
      readDeviceMac: () => _session.deviceMac,
      readBleName: () => _session.bleName,
      readRssi: () => _session.rssi,
      readLinkError: () => _session.bleLinkError,
      refreshDevice: () => _session.refreshFromDevice(),
      result: _result,
    );
    _keys = KeysController(
      ble: _ble,
      isConnected: () => _session.bleConnected,
      result: _result,
    );
    _qr = QrController(
      service: qrService ?? WatchQrServiceImpl(),
      result: _result,
      logs: _logs,
      saveKey: _keys.saveFromMaterial,
    );
    _ota = OtaController(
      ble: _ble,
      release: firmwareReleaseService ?? FirmwareReleaseService(),
      readVersion: () => _session.version,
      refreshDevice: () => _session.refreshFromDevice(),
    );
    _appUpdate = AppUpdateController(appUpdateService ?? AppUpdateService());
    _usbFlash = UsbFlashController();
    _session = ConnectionController(
      ble: _ble,
      bleEnabled: bleEnabled,
      control: _control,
      auto: _auto,
      bonds: _bonds,
      logs: _logs,
      ota: _ota,
      result: _result,
    );
    _ble.onStateChanged = _session.onBleStateChanged;
    _ble.onEvent = _session.handleEvent;
    unawaited(_initLocal());
    if (bleEnabled) {
      unawaited(_ble.connectToSystemDevice());
    }
  }

  final ThemeController theme;
  final bool bleEnabled;
  late final BleTransport _ble;
  late final OperationResult _result;
  late final LogsController _logs;
  late final AutoController _auto;
  late final ControlController _control;
  late final KeysController _keys;
  late final QrController _qr;
  late final BondsController _bonds;
  late final OtaController _ota;
  late final AppUpdateController _appUpdate;
  late final UsbFlashController _usbFlash;
  late final ConnectionController _session;
  bool _disposed = false;

  Future<void> _initLocal() async {
    // 各控制器并行加载本地存储并各自通知，不再由门面统一通知。
    await Future.wait<void>(<Future<void>>[
      _keys.load(),
      _bonds.load(),
      _control.loadStayMinutes(),
      _logs.load(),
      _ota.restorePendingVerification(),
    ]);
  }

  Future<void> _applyLogLevelToDevice(String level) async {
    await _ble.request(BydOp.logSetLevel, build: (TlvWriter w) => w.string(0x01, level));
    await _ble.request(BydOp.logStream, build: (TlvWriter w) {
      w.boolean(0x01, true);
      w.u8(0x02, logLevelIndex(level));
    });
  }

  // ---------- 控制器 ----------
  ConnectionController get connectionController => _session;
  ControlController get controlController => _control;
  KeysController get keysController => _keys;
  QrController get qrController => _qr;
  BondsController get bondsController => _bonds;
  LogsController get logsController => _logs;
  AutoController get autoController => _auto;
  OtaController get otaController => _ota;
  AppUpdateController get appUpdateController => _appUpdate;
  UsbFlashController get usbFlashController => _usbFlash;
  OperationResult get operationResult => _result;

  // ---------- 连接与设备信息 ----------
  BydLinkState get bleLinkState => _session.bleLinkState;
  set bleLinkState(BydLinkState value) => _session.bleLinkState = value;
  String get bleLinkError => _session.bleLinkError;
  set bleLinkError(String value) => _session.bleLinkError = value;
  bool get bleConnected => _session.bleConnected;
  String get version => _session.version;
  set version(String value) => _session.version = value;
  String get partition => _session.partition;
  set partition(String value) => _session.partition = value;
  String get bleName => _session.bleName;
  set bleName(String value) => _session.bleName = value;
  String get deviceMac => _session.deviceMac;
  set deviceMac(String value) => _session.deviceMac = value;
  int? get rssi => _session.rssi;
  set rssi(int? value) => _session.rssi = value;
  ValueListenable<int> get deviceRevision => _session.revision;

  // ---------- 控车与临时驻留 ----------
  LockPhase get lockPhase => _control.lockPhase;
  set lockPhase(LockPhase value) => _control.lockPhase = value;
  bool get controlBusy => _control.controlBusy;
  Future<void> unlock() => _control.unlock();
  Future<void> lock() => _control.lock();
  Future<void> quickAction(String action) => _control.quickAction(action);

  bool get stayActive => _control.stayActive;
  set stayActive(bool value) => _control.stayActive = value;
  bool get stayBusy => _control.stayBusy;
  int get stayRemainingSec => _control.stayRemainingSec;
  int get stayMinutes => _control.stayMinutes;
  ValueListenable<int> get stayRevision => _control.stayRevision;
  Future<bool> setStay(bool enabled, {int? minutes}) => _control.setStay(enabled, minutes: minutes);

  // ---------- 密钥 ----------
  List<KeyRecord> get savedKeys => _keys.savedKeys;
  String get family => _keys.family;
  set family(String value) => _keys.family = value;
  bool get hasLegacy => _keys.hasLegacy;
  bool get hasDk => _keys.hasDk;
  String get legacyMaskedMac => _keys.legacyMaskedMac;
  String get dkMaskedMac => _keys.dkMaskedMac;
  KeyRecord? deviceKey(String family) => _keys.deviceKey(family);
  Future<bool> clearKeys({bool localOnly = false}) => _keys.clearKeys(localOnly: localOnly);
  void saveLegacy({required String mac, required String addrType, required String uid, required String pwd}) =>
      _keys.saveLegacy(mac: mac, addrType: addrType, uid: uid, pwd: pwd);
  void saveDk({required String mac, required String addrType, required String slot, required String dk}) =>
      _keys.saveDk(mac: mac, addrType: addrType, slot: slot, dk: dk);
  Future<void> uploadKeyToDevice(KeyRecord record) => _keys.uploadKeyToDevice(record);
  Future<void> deleteSavedKey(KeyRecord record) => _keys.deleteSavedKey(record);

  // ---------- 二维码 ----------
  String get qrData => _qr.qrData;
  DateTime? get qrFetchedAt => _qr.qrFetchedAt;
  bool get qrLoading => _qr.qrLoading;
  String get qrStatus => _qr.qrStatus;
  bool get qrError => _qr.qrError;
  bool get qrExpired => _qr.qrExpired;
  bool get qrLoaded => _qr.qrLoaded;
  String get qrFileName => _qr.qrFileName;
  Future<void> fetchQr() => _qr.fetchQr();
  Future<void> refreshQr() => _qr.refreshQr();

  // ---------- 配对与扫描 ----------
  bool get scanning => _bonds.scanning;
  int get scanRemaining => _bonds.scanRemaining;
  List<ScanDevice> get scanResults => _bonds.scanResults;
  List<BondEntry> get bonds => _bonds.bonds;
  int? get selectedBondId => _bonds.selectedBondId;
  set selectedBondId(int? value) => _bonds.selectedBondId = value;
  int get bondCount => _bonds.bondCount;
  BondEntry? get selectedBond => _bonds.selectedBond;
  bool isBondSelected(int id) => _bonds.isBondSelected(id);
  bool get anyConnected => _bonds.anyConnected;
  bool get deviceConnected => _session.bleConnected || _bonds.anyConnected;
  String bondDisplayName(BondEntry bond) => _bonds.bondDisplayName(bond);
  String bondFullMac(BondEntry bond) => _bonds.bondFullMac(bond);
  int? bondRssi(BondEntry bond) => _bonds.bondRssi(bond);
  bool isBonded(ScanDevice device) => _bonds.isBonded(device);
  Future<bool> selectBond(int id) => _bonds.selectBond(id);
  Future<void> disconnectDevice() => _bonds.disconnectCurrent();
  Future<void> abortPairing() => _bonds.abortPairing();
  bool get pairingBusy => _bonds.pairingBusy;
  bool get awaitingBootConfirm => _bonds.awaitingBootConfirm;
  Future<void> renameBond(int id, String name) => _bonds.renameBond(id, name);
  void startScan({int seconds = 15}) => _bonds.startScan(seconds: seconds);
  void stopScan() => _bonds.stopScan();
  Future<void> pairDevice(ScanDevice device) => _bonds.pairDevice(device);
  Future<void> removeBond(int id) => _bonds.removeBond(id);

  // ---------- 操作结果 ----------
  String get lastResult => _result.lastResult;
  set lastResult(String value) => _result.lastResult = value;
  String? get lastReason => _result.lastReason;
  set lastReason(String? value) => _result.lastReason = value;
  bool get lastSystemUnbindFailed => _result.lastSystemUnbindFailed;
  set lastSystemUnbindFailed(bool value) => _result.lastSystemUnbindFailed = value;

  // ---------- 自动化 ----------
  AutoConfig get autoConfig => _auto.config;
  Future<void> updateAutoWith(AutoConfig Function(AutoConfig current) update) => _auto.updateWith(update);

  // ---------- 日志 ----------
  List<LogEntry> get logs => _logs.logs;
  ValueNotifier<int> get logsRevision => _logs.logsRevision;
  String get logLevel => _logs.logLevel;
  set logLevel(String value) => _logs.logLevel = value;
  String get logLevelLabel => _logs.logLevelLabel;
  int get logPageSize => _logs.logPageSize;
  LogRetention get logRetention => _logs.logRetention;
  static const List<int> logPageSizes = LogsController.pageSizes;
  String logLevelLabelOf(String level) => _logs.logLevelLabelOf(level);
  Future<void> setLogLevel(String level) => _logs.setLogLevel(level);
  void setLogPageSize(int size) => _logs.setLogPageSize(size);
  void setLogRetention(LogRetention value) => _logs.setLogRetention(value);
  void addAppLog({
    required String level,
    required String tag,
    required String message,
    DateTime? at,
  }) =>
      _logs.addAppLog(level: level, tag: tag, message: message, at: at);
  void addLog(LogEntry entry) => _logs.addLog(entry);

  // ---------- OTA ----------
  OtaPhase get otaPhase => _ota.phase;
  double get otaProgress => _ota.progress;
  double get otaDownloadProgress => _ota.downloadProgress;
  List<String> get otaChangelog => _ota.changelog;
  String get otaTargetVersion => _ota.targetVersion;
  String get otaError => _ota.error;
  String get otaSource => _ota.source;
  int get otaTargetSize => _ota.targetSize;
  bool get otaAutoRebooting => _ota.autoRebooting;
  int get otaSession => _ota.sessionId;
  bool get hasLocalFirmware => _ota.hasLocalFirmware;
  bool get hasPendingFirmware => _ota.hasPendingFirmware;

  /// 当前设备类型（来自固件 `system.info` 的 `0x0A`）。
  String get deviceBoard => _ota.deviceBoard;
  String get protocolVersion => kBydProtocolVersion.toString();
  Future<void> checkCloudUpdate() => _ota.checkCloudUpdate();
  void selectLocalFirmware(List<int> zipBytes, {required String name}) =>
      _ota.selectLocalFirmware(zipBytes, name: name);
  Future<void> startPendingUpdate() => _ota.startPendingUpdate();
  Future<void> startLocalUpdate() => _ota.startLocalUpdate();
  Future<void> retryOta() => _ota.retryOta();
  Future<void> abortOta() => _ota.abortOta();

  // ---------- 系统 ----------
  Future<void> reboot() async {
    if (!bleConnected) {
      _result.setResult('not_ready', 'not_ready');
      return;
    }
    try {
      final BydReply r = await _ble.request(BydOp.systemReboot, timeout: const Duration(seconds: 4));
      _result.setResult(r.ok ? 'OK' : r.errorText, r.ok ? null : r.errorText);
    } catch (e) {
      final String code = _errorText(e);
      _result.setResult(code, code);
    }
  }

  Future<void> factoryReset() async {
    if (!bleConnected) {
      _result.setResult('not_ready', 'not_ready');
      return;
    }
    try {
      final BydReply r = await _ble.request(
        BydOp.systemFactoryReset,
        timeout: const Duration(seconds: 6),
        build: (TlvWriter w) => w.boolean(0x01, true),
      );
      if (_disposed) return;
      _result.setResult(r.ok ? 'OK' : r.errorText, r.ok ? null : r.errorText);
    } catch (e) {
      if (_disposed) return;
      final String code = _errorText(e);
      _result.setResult(code, code);
    }
    // 仅在固件确认重置成功后清理本地，避免设备未重置却丢失本地数据。
    if (lastResult == 'OK') {
      clearLocalStateAfterFactoryReset();
    }
  }

  void clearLocalStateAfterFactoryReset() {
    _bonds.clearLocal();
    _keys.clearLocal();
    _logs.clearAll();
    _auto.reset();
    _qr.resetState();
    _ota.reset();
    _session.resetAfterFactoryReset();
  }

  String _errorText(Object e) => e is BydBleException ? e.code : 'error';

  void dispose() {
    _disposed = true;
    _qr.dispose();
    _ota.dispose();
    _appUpdate.dispose();
    _usbFlash.dispose();
    _auto.dispose();
    _logs.dispose();
    _control.dispose();
    _keys.dispose();
    _bonds.dispose();
    _session.dispose();
    _result.dispose();
    _ble.dispose();
    theme.dispose();
  }
}

/// 应用级状态作用域：仅向页面暴露 [AppState] 门面，不订阅整体状态；
/// 页面通过 `AppScope.read(context)` 获取门面并局部监听具体控制器。
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.state, required super.child});

  final AppState state;

  @override
  bool updateShouldNotify(AppScope oldWidget) => state != oldWidget.state;

  static AppState read(BuildContext context) {
    final AppScope? scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope not found in widget tree');
    return scope!.state;
  }
}
