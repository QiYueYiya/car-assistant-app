import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../core/ble/ble_constants.dart';
import '../../core/ble/ble_transport.dart';
import '../../core/protocol/byd_models.dart';
import '../../core/protocol/byd_protocol.dart';

export '../../core/protocol/byd_models.dart';

/// BYD Console BLE 客户端：复用系统已连接的 HID 外设，建立 APP 侧 GATT 会话。
class BydBleClient implements BleTransport {
  static const String consoleServiceUuid = '42594443-4f4e-534f-4c45-000000000001';
  static const String cmdCharUuid = '42594443-4f4e-534f-4c45-000000000002';
  static const String evtCharUuid = '42594443-4f4e-534f-4c45-000000000003';
  static const String otaServiceUuid = '4259444f-5441-2d53-4552-564943450001';
  static const String otaCtrlCharUuid = '4259444f-5441-2d53-4552-564943450002';
  static const String otaDataCharUuid = '4259444f-5441-2d53-4552-564943450003';
  static const String deviceNamePrefix = kBydDeviceNamePrefix;

  @override
  BydLinkState state = BydLinkState.idle;
  @override
  String lastError = '';
  @override
  BydSystemInfo? info;
  @override
  String deviceName = '';
  @override
  String deviceMac = '';
  int _readyEpoch = 0;
  @override
  int get readyEpoch => _readyEpoch;

  @override
  void Function(BydLinkState state, String reason)? onStateChanged;
  @override
  void Function(int opcode, TlvReader tlv)? onEvent;

  BluetoothCharacteristic? _cmd;
  BluetoothCharacteristic? _otaCtrl;
  BluetoothCharacteristic? _otaData;
  StreamSubscription<List<int>>? _evtSub;
  StreamSubscription<List<int>>? _otaSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<ScanResult>>? _scanSub;

  int _seq = 0;
  int _maxFramePayload = 8;
  final Map<int, _PendingRequest> _pending = <int, _PendingRequest>{};
  final Map<String, _Assembler> _assemblers = <String, _Assembler>{};
  Future<void> _sendChain = Future<void>.value();
  Timer? _retryTimer;
  Timer? _assemblerTimer;
  Timer? _scanThrottleTimer;
  List<DiscoveredDevice>? _pendingScanDevices;
  void Function(List<DiscoveredDevice> devices)? _scanCallback;
  DateTime _lastScanEmit = DateTime.fromMillisecondsSinceEpoch(0);
  int _retryCount = 0;
  bool _disposed = false;
  bool _connecting = false;
  BluetoothDevice? _device;
  Completer<void>? _pairAbort;
  bool _pairAborted = false;

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _scanSub?.cancel();
    _scanSub = null;
    _teardown();
  }

  /// 停止会话并回到空闲状态，同时断开底层 GATT 连接。
  @override
  Future<void> disconnect() async {
    _retryTimer?.cancel();
    _pairAborted = true;
    final Completer<void>? abort = _pairAbort;
    _pairAbort = null;
    if (abort != null && !abort.isCompleted) abort.complete();
    _teardown();
    final BluetoothDevice? device = _device;
    _device = null;
    _setState(BydLinkState.idle, '');
    await _disconnectQuietly(device);
  }

  Future<void> _disconnectQuietly(BluetoothDevice? device) async {
    if (device == null) return;
    try {
      // 用户主动断开时立即通知系统蓝牙栈断开 GATT 连接（跳过默认 2s 延迟）。
      await device.disconnect(timeout: 5, androidDelay: 0);
    } catch (_) {
      // 已断开或系统拒绝时忽略。
    }
  }

  /// 解除系统蓝牙配对（仅 Android 支持）。成功或系统本就没有配对时返回 true。
  /// 底层通过 flutter_blue_plus 反射调用隐藏接口 `BluetoothDevice.removeBond()`，
  /// 部分系统版本或厂商 ROM 可能拒绝，此时返回 false 由上层提示手动解除。
  @override
  Future<bool> removeSystemBond(String mac) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    final String clean = mac.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
    if (clean.length != 12) return false;
    final String colon = <String>[
      for (int i = 0; i < 12; i += 2) clean.substring(i, i + 2),
    ].join(':');
    try {
      if (!await FlutterBluePlus.isSupported) return false;
      await BluetoothDevice.fromId(colon).removeBond(timeout: 15);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _teardown() {
    _evtSub?.cancel();
    _otaSub?.cancel();
    _connSub?.cancel();
    _evtSub = null;
    _otaSub = null;
    _connSub = null;
    _cmd = null;
    _otaCtrl = null;
    _otaData = null;
    _assemblers.clear();
    _assemblerTimer?.cancel();
    _assemblerTimer = null;
    _failPending('disconnected');
  }

  void _failPending(String code) {
    final List<_PendingRequest> list = _pending.values.toList();
    _pending.clear();
    for (final _PendingRequest item in list) {
      if (!item.completer.isCompleted) item.completer.completeError(BydBleException(code));
    }
  }

  /// 清理超时未收齐的分片重组缓存，避免只有 FIRST 的异常帧长期占用内存。
  void _startAssemblerCleanup() {
    _assemblerTimer?.cancel();
    _assemblerTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final DateTime cutoff = DateTime.now().subtract(const Duration(seconds: 15));
      _assemblers.removeWhere((_, _Assembler a) => a.updatedAt.isBefore(cutoff));
    });
  }

  void _setState(BydLinkState next, String reason) {
    if (_disposed) return;
    if (next == BydLinkState.ready && state != BydLinkState.ready) {
      _readyEpoch += 1;
    }
    state = next;
    lastError = reason;
    onStateChanged?.call(next, reason);
  }

  /// 连接系统已连接的 HID 设备；失败时进入 error 并退避重试。
  @override
  Future<void> connectToSystemDevice() async {
    if (_disposed || _connecting || state == BydLinkState.ready) return;
    _connecting = true;
    _pairAborted = false;
    _retryTimer?.cancel();
    try {
      _setState(BydLinkState.locating, '');
      final BluetoothDevice? device = await _locateDevice();
      if (device == null) throw const BydBleException('device_not_found');
      deviceName = _deviceNameOf(device);
      deviceMac = device.remoteId.str;
      _setState(BydLinkState.connecting, '');
      await _openSession(device);
      _retryCount = 0;
      _setState(BydLinkState.ready, '');
    } catch (e) {
      final String reason = e is BydBleException ? e.code : _mapError(e);
      _teardown();
      _setState(BydLinkState.error, reason);
      _scheduleRetry();
    } finally {
      _connecting = false;
    }
  }

  void _scheduleRetry() {
    if (_disposed || _retryCount >= 5) return;
    const List<int> delays = <int>[2, 4, 8, 12, 20];
    final int delay = delays[_retryCount.clamp(0, delays.length - 1)];
    _retryCount += 1;
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(seconds: delay), () {
      if (!_disposed && state == BydLinkState.error) {
        connectToSystemDevice();
      }
    });
  }

  /// 连接指定 MAC 的设备（配对子页点击设备卡片后调用）。
  @override
  Future<void> connectToMac(String mac) async {
    if (_disposed) return;
    _retryTimer?.cancel();
    _retryCount = 0;
    _connecting = true;
    _pairAborted = false;
    try {
      _teardown();
      final BluetoothDevice device = BluetoothDevice.fromId(mac);
      deviceName = _deviceNameOf(device);
      deviceMac = mac;
      _setState(BydLinkState.connecting, '');
      await _openSession(device);
      _setState(BydLinkState.ready, '');
    } catch (e) {
      final String reason = e is BydBleException ? e.code : _mapError(e);
      _teardown();
      _setState(BydLinkState.error, reason);
    } finally {
      _connecting = false;
    }
  }

  @override
  Future<void> pairToMac(
    String mac, {
    void Function()? onPairingRequested,
    void Function()? onBootConfirmRequired,
  }) async {
    if (_disposed) return;
    _retryTimer?.cancel();
    _retryCount = 0;
    _connecting = true;
    _pairAborted = false;
    final Completer<void> abort = Completer<void>();
    _pairAbort = abort;
    final BluetoothDevice device = BluetoothDevice.fromId(mac);
    try {
      _teardown();
      deviceName = _deviceNameOf(device);
      deviceMac = mac;
      _setState(BydLinkState.connecting, '');
      await _openSession(
        device,
        pairing: true,
        abortFuture: abort.future,
        onPairingRequested: onPairingRequested,
        onBootConfirmRequired: onBootConfirmRequired,
      );
      _setState(BydLinkState.ready, '');
    } catch (e) {
      final bool aborted = _pairAborted;
      final String reason = aborted
          ? 'cancelled'
          : e is BydBleException
              ? e.code
              : _mapError(e);
      _teardown();
      final BluetoothDevice? failed = _device;
      _device = null;
      if (aborted) {
        _setState(BydLinkState.idle, reason);
      } else {
        _setState(BydLinkState.error, reason);
        await _disconnectQuietly(failed);
      }
    } finally {
      if (identical(_pairAbort, abort)) _pairAbort = null;
      _pairAborted = false;
      _connecting = false;
    }
  }

  @override
  Future<void> reconnectNow() async {
    _retryCount = 0;
    _retryTimer?.cancel();
    if (state == BydLinkState.ready) return;
    await connectToSystemDevice();
  }

  /// 心跳失败或连接状态丢失时主动结束会话并退避重连，让上层立即感知断连。
  @override
  void markDisconnected(String reason) {
    if (_disposed || state != BydLinkState.ready) return;
    _teardown();
    _setState(BydLinkState.error, reason);
    _scheduleRetry();
  }

  String _deviceNameOf(BluetoothDevice d) {
    if (d.platformName.isNotEmpty) return d.platformName;
    if (d.advName.isNotEmpty) return d.advName;
    return '';
  }

  Future<BluetoothDevice?> _locateDevice() async {
    if (!await FlutterBluePlus.isSupported) {
      throw const BydBleException('ble_unsupported');
    }
    if (FlutterBluePlus.adapterStateNow != BluetoothAdapterState.on) {
      final BluetoothAdapterState s = await FlutterBluePlus.adapterState
          .firstWhere((BluetoothAdapterState s) => s == BluetoothAdapterState.on || s == BluetoothAdapterState.off)
          .timeout(const Duration(seconds: 3), onTimeout: () => BluetoothAdapterState.unknown);
      if (s != BluetoothAdapterState.on) {
        throw const BydBleException('bluetooth_off');
      }
    }

    List<BluetoothDevice> candidates = <BluetoothDevice>[];
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final List<BluetoothDevice> bonded = await FlutterBluePlus.bondedDevices;
        candidates = bonded.where((BluetoothDevice d) => _deviceNameOf(d).startsWith(deviceNamePrefix)).toList();
      } catch (_) {
        // 权限不足等情况继续尝试系统设备枚举。
      }
    }
    if (candidates.isEmpty) {
      try {
        final List<BluetoothDevice> system = await FlutterBluePlus.systemDevices(<Guid>[Guid('1812')]);
        candidates = system.where((BluetoothDevice d) => _deviceNameOf(d).startsWith(deviceNamePrefix)).toList();
      } catch (_) {
        // 忽略，按未找到处理。
      }
    }
    if (candidates.isEmpty) return null;
    // 优先系统 HID 当前已连接的那一台。
    for (final BluetoothDevice d in candidates) {
      if (d.isConnected) return d;
    }
    return candidates.first;
  }

  Future<void> _connectDevice(BluetoothDevice device) async {
    try {
      await device.connect(license: License.nonprofit, timeout: const Duration(seconds: 12), mtu: 247);
    } catch (_) {
      // 个别机型不支持连接时指定 MTU，退回默认协商。
      await device.connect(license: License.nonprofit, timeout: const Duration(seconds: 12), mtu: null);
    }
  }

  Future<void> _openSession(
    BluetoothDevice device, {
    bool pairing = false,
    Future<void>? abortFuture,
    void Function()? onPairingRequested,
    void Function()? onBootConfirmRequired,
  }) async {
    _device = device;
    final Future<void> connecting = _connectDevice(device);
    if (abortFuture == null) {
      await connecting;
    } else {
      await Future.any<void>(<Future<void>>[
        connecting,
        abortFuture.then<void>((_) => throw const BydBleException('cancelled')),
      ]);
    }

    _connSub = device.connectionState.listen((BluetoothConnectionState s) {
      if (s == BluetoothConnectionState.disconnected && !_disposed && state == BydLinkState.ready) {
        _teardown();
        _setState(BydLinkState.error, 'disconnected');
        _scheduleRetry();
      }
    });

    // 新设备配对：先发起系统配对请求，等待用户在系统弹窗同意并在设备上按下 BOOT 完成确认，
    // 再继续发现服务与握手，避免握手写入触发隐式配对导致超时失败。
    if (pairing) {
      await _ensureBonded(
        device,
        abortFuture: abortFuture,
        onPairingRequested: onPairingRequested,
        onBootConfirmRequired: onBootConfirmRequired,
      );
    }

    _setState(BydLinkState.discovering, '');
    try {
      // Android 会缓存 GATT 表；固件升级后需清除缓存才能发现新增的 Console/OTA 服务。
      await device.clearGattCache();
    } catch (_) {
      // 当前平台不支持 clearGattCache 时忽略。
    }
    final List<BluetoothService> services = await device.discoverServices();
    BluetoothCharacteristic? cmd;
    BluetoothCharacteristic? evt;
    BluetoothCharacteristic? otaCtrl;
    BluetoothCharacteristic? otaData;
    for (final BluetoothService svc in services) {
      final String uuid = svc.uuid.str.toLowerCase();
      for (final BluetoothCharacteristic c in svc.characteristics) {
        final String cu = c.uuid.str.toLowerCase();
        if (uuid == consoleServiceUuid) {
          if (cu == cmdCharUuid) cmd = c;
          if (cu == evtCharUuid) evt = c;
        } else if (uuid == otaServiceUuid) {
          if (cu == otaCtrlCharUuid) otaCtrl = c;
          if (cu == otaDataCharUuid) otaData = c;
        }
      }
    }
    if (cmd == null || evt == null || otaCtrl == null || otaData == null) {
      throw const BydBleException('service_missing');
    }
    _cmd = cmd;
    _otaCtrl = otaCtrl;
    _otaData = otaData;

    _setState(BydLinkState.subscribing, '');
    _evtSub = evt.onValueReceived.listen((List<int> v) => _onNotification(v, ota: false));
    final bool evtOk = await evt.setNotifyValue(true);
    if (!evtOk) throw const BydBleException('subscribe_failed');
    _otaSub = otaCtrl.onValueReceived.listen((List<int> v) => _onNotification(v, ota: true));
    try {
      final bool otaOk = await otaCtrl.setNotifyValue(true);
      if (!otaOk) throw const BydBleException('subscribe_failed');
    } catch (_) {
      throw const BydBleException('subscribe_failed');
    }

    _startAssemblerCleanup();
    _setState(BydLinkState.handshaking, '');
    final BydReply hello = await request(BydOp.systemHello, timeout: const Duration(seconds: 5));
    if (!hello.ok) throw BydBleException('hello_${hello.errorText}');
    final BydReply infoReply = await request(BydOp.systemInfo, timeout: const Duration(seconds: 5));
    if (!infoReply.ok) throw BydBleException('info_${infoReply.errorText}');
    final BydSystemInfo parsed = BydSystemInfo.fromTlv(infoReply.tlv);
    if (parsed.protocolVersion != kBydProtocolVersion) {
      throw const BydBleException('version_mismatch');
    }
    info = parsed;
    _maxFramePayload = parsed.maxFramePayload.clamp(8, 500);
    if (parsed.deviceName.isNotEmpty) deviceName = parsed.deviceName;
  }

  Future<void> _ensureBonded(
    BluetoothDevice device, {
    Future<void>? abortFuture,
    void Function()? onPairingRequested,
    void Function()? onBootConfirmRequired,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      onBootConfirmRequired?.call();
      return;
    }
    BluetoothBondState initial = BluetoothBondState.none;
    try {
      initial = await device.bondState.first;
    } catch (_) {
      // 部分 ROM 查询配对状态失败时直接尝试发起配对。
    }
    if (initial == BluetoothBondState.bonded) return;
    bool promptSent = initial == BluetoothBondState.bonding;
    if (promptSent) {
      onBootConfirmRequired?.call();
    } else {
      onPairingRequested?.call();
    }
    final StreamSubscription<BluetoothBondState> bondSub =
        device.bondState.listen((BluetoothBondState s) {
      if (s == BluetoothBondState.bonding && !promptSent) {
        promptSent = true;
        onBootConfirmRequired?.call();
      }
    });
    try {
      final Future<void> bondFuture = device.createBond(timeout: 45);
      if (abortFuture == null) {
        await bondFuture;
      } else {
        await Future.any<void>(<Future<void>>[
          bondFuture,
          abortFuture.then<void>((_) => throw const BydBleException('cancelled')),
        ]);
      }
    } on BydBleException {
      rethrow;
    } catch (e) {
      throw BydBleException(_mapPairError(e));
    } finally {
      await bondSub.cancel();
    }
  }

  String _mapPairError(Object e) {
    if (e is TimeoutException) return 'pair_timeout';
    if (e is FlutterBluePlusException) {
      final String desc = (e.description ?? '').toLowerCase();
      if (desc.contains('timeout')) return 'pair_timeout';
      return 'pair_failed';
    }
    return 'pair_failed';
  }

  String _mapError(Object e) {
    if (e is TimeoutException) return 'timeout';
    if (e is FlutterBluePlusException) {
      final int? code = e.code;
      // Android GATT 5 / 15：未认证或未加密。
      if (code == 5 || code == 15 || (e.description ?? '').contains('Insufficient')) {
        return 'unauthorized';
      }
      return 'gatt_error';
    }
    return 'connect_failed';
  }

  void _onNotification(List<int> data, {required bool ota}) {
    final BydFrame? frame = BydFrame.decode(data);
    if (frame == null) return;
    final String key = '${ota ? 'o' : 'c'}:${frame.type}:${frame.seq}:${frame.opcode}';
    final int maxMessage = info?.maxMessage ?? 2048;
    if (frame.isFirst) _assemblers.remove(key);
    _Assembler? assembler = _assemblers[key];
    if (assembler == null) {
      if (!frame.isFirst && frame.type == BydFrameType.response) return;
      assembler = _Assembler();
      _assemblers[key] = assembler;
    }
    assembler.updatedAt = DateTime.now();
    assembler.buffer.add(frame.payload);
    if (assembler.buffer.length > maxMessage) {
      _assemblers.remove(key);
      return;
    }
    if (!frame.isLast) return;
    final List<int> payload = assembler.buffer.toBytes();
    _assemblers.remove(key);

    final TlvReader tlv = TlvReader.parse(payload) ?? TlvReader.empty;
    if (frame.type == BydFrameType.response) {
      final _PendingRequest? pending = _pending[frame.seq];
      // 响应 opcode 必须与请求一致，否则忽略并等待正确响应或超时。
      if (pending == null || pending.opcode != frame.opcode) return;
      _pending.remove(frame.seq);
      if (!pending.completer.isCompleted) {
        pending.completer.complete(BydReply(status: frame.status, tlv: tlv, opcode: frame.opcode));
      }
      return;
    }
    if (frame.type == BydFrameType.event) {
      onEvent?.call(frame.opcode, tlv);
    }
  }

  /// 发送请求并等待同序号的响应帧。
  @override
  Future<BydReply> request(
    int opcode, {
    void Function(TlvWriter w)? build,
    bool ota = false,
    Duration timeout = const Duration(seconds: 5),
  }) {
    final Completer<BydReply> completer = Completer<BydReply>();
    final Future<BydReply> result = completer.future;
    _sendChain = _sendChain.then((_) async {
      if (state != BydLinkState.ready && opcode != BydOp.systemHello && opcode != BydOp.systemInfo) {
        if (!completer.isCompleted) completer.completeError(const BydBleException('not_ready'));
        return;
      }
      final BluetoothCharacteristic? ch = ota ? _otaCtrl : _cmd;
      if (ch == null) {
        if (!completer.isCompleted) completer.completeError(BydBleException(ota ? 'ota_unavailable' : 'not_ready'));
        return;
      }
      final int seq = _seq;
      _seq = (_seq + 1) & 0xFFFF;
      _pending[seq] = _PendingRequest(completer, opcode);
      try {
        final TlvWriter writer = TlvWriter();
        build?.call(writer);
        final List<Uint8List> frames = encodeMessage(
          type: BydFrameType.request,
          seq: seq,
          opcode: opcode,
          payload: writer.toBytes(),
          maxPayload: _maxFramePayload,
        );
        for (final Uint8List frame in frames) {
          await ch.write(frame, withoutResponse: false);
        }
      } catch (e) {
        _pending.remove(seq);
        if (!completer.isCompleted) completer.completeError(BydBleException(_mapError(e)));
      }
    });
    return result.timeout(timeout, onTimeout: () {
      _pending.removeWhere((int k, _PendingRequest item) => item.completer == completer);
      throw const BydBleException('timeout');
    });
  }

  /// OTA_DATA 无响应写入。
  @override
  Future<void> writeOtaData(List<int> frame) async {
    final BluetoothCharacteristic? ch = _otaData;
    if (ch == null) throw const BydBleException('ota_unavailable');
    await ch.write(frame, withoutResponse: true);
  }

  // ---------- 扫描 ----------

  /// 扫描周边 BYD-Key 设备，持续 [seconds] 秒后自动停止。
  @override
  Future<void> startScan({
    required void Function(List<DiscoveredDevice> devices) onResults,
    int seconds = 15,
  }) async {
    await stopScan();
    _scanCallback = onResults;
    await FlutterBluePlus.startScan(
      timeout: Duration(seconds: seconds),
      withServices: <Guid>[Guid('1812')],
      androidUsesFineLocation: false,
    );
    _scanSub = FlutterBluePlus.scanResults.listen((List<ScanResult> results) {
      final Map<String, DiscoveredDevice> map = <String, DiscoveredDevice>{};
      for (final ScanResult r in results) {
        final String name = _deviceNameOf(r.device);
        // 设备名固定 BYD-Key-XXXX，只展示目标设备。
        if (!name.startsWith(deviceNamePrefix)) continue;
        final String mac = r.device.remoteId.str;
        map[mac] = DiscoveredDevice(name: name, mac: mac, rssi: r.rssi);
      }
      final List<DiscoveredDevice> list = map.values.toList()
        ..sort((DiscoveredDevice a, DiscoveredDevice b) => b.rssi.compareTo(a.rssi));
      _emitScanThrottled(list);
    });
  }

  /// 扫描回调节流：首次立即回调，250 ms 内的后续结果合并为最后一次延迟回调。
  void _emitScanThrottled(List<DiscoveredDevice> devices) {
    final DateTime now = DateTime.now();
    final int elapsed = now.difference(_lastScanEmit).inMilliseconds;
    if (elapsed >= 250) {
      _lastScanEmit = now;
      _pendingScanDevices = null;
      _scanCallback?.call(devices);
      return;
    }
    _pendingScanDevices = devices;
    _scanThrottleTimer?.cancel();
    _scanThrottleTimer = Timer(Duration(milliseconds: 250 - elapsed), () {
      final List<DiscoveredDevice>? pending = _pendingScanDevices;
      _pendingScanDevices = null;
      if (pending == null) return;
      _lastScanEmit = DateTime.now();
      _scanCallback?.call(pending);
    });
  }

  @override
  Future<void> stopScan() async {
    await _scanSub?.cancel();
    _scanSub = null;
    _scanThrottleTimer?.cancel();
    _scanThrottleTimer = null;
    _pendingScanDevices = null;
    _scanCallback = null;
    try {
      if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
    } catch (_) {
      // 忽略扫描停止失败。
    }
  }

  // ---------- 状态查询 ----------

  @override
  Future<BydBleStatus> readBleStatus({Duration timeout = const Duration(seconds: 5)}) async {
    final BydReply r = await request(BydOp.bleGetStatus, timeout: timeout);
    if (!r.ok) throw BydBleException(r.errorText);
    return BydBleStatus.fromTlv(r.tlv);
  }

  @override
  Future<BydControlResult> readControlResult() async {
    final BydReply r = await request(BydOp.controlGetResult);
    if (!r.ok) throw BydBleException(r.errorText);
    return BydControlResult.fromTlv(r.tlv);
  }

  @override
  Future<BydAutoConfig> readAutoConfig() async {
    final BydReply r = await request(BydOp.autoGetConfig);
    if (!r.ok) throw BydBleException(r.errorText);
    return BydAutoConfig.fromTlv(r.tlv);
  }

  @override
  Future<BydOtaInfo> readOtaInfo() async {
    final BydReply r = await request(BydOp.otaInfo, ota: true);
    if (!r.ok) throw BydBleException(r.errorText);
    return BydOtaInfo.fromTlv(r.tlv);
  }

  @override
  Future<BydSystemInfo> readSystemInfo({Duration timeout = const Duration(seconds: 5)}) async {
    final BydReply r = await request(BydOp.systemInfo, timeout: timeout);
    if (!r.ok) throw BydBleException(r.errorText);
    final BydSystemInfo parsed = BydSystemInfo.fromTlv(r.tlv);
    if (parsed.protocolVersion != kBydProtocolVersion) {
      throw const BydBleException('version_mismatch');
    }
    info = parsed;
    return parsed;
  }

  Future<BydBleStatus> pairStart({int windowSeconds = 120}) async {
    final BydReply r = await request(BydOp.blePairStart, build: (TlvWriter w) => w.u32(0x01, windowSeconds));
    if (!r.ok) throw BydBleException(r.errorText);
    return readBleStatus();
  }

  Future<void> pairStop() async {
    final BydReply r = await request(BydOp.blePairStop);
    if (!r.ok) throw BydBleException(r.errorText);
  }

}

class _PendingRequest {
  _PendingRequest(this.completer, this.opcode);
  final Completer<BydReply> completer;
  final int opcode;
}

class _Assembler {
  final BytesBuilder buffer = BytesBuilder(copy: false);
  DateTime updatedAt = DateTime.now();
}
