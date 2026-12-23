import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/ble_constants.dart';
import '../ble/ble_transport.dart';
import '../models/models.dart';
import '../protocol/byd_models.dart';
import '../state/operation_result.dart';
import '../storage/serial_queue.dart';

/// 设备配对/绑定列表与 BLE 扫描控制器：本地维护已配对设备，不读取固件 bond.list 的手机条目。
class BondsController extends ChangeNotifier {
  BondsController({
    required this.ble,
    required this.bleEnabled,
    required this.isConnected,
    required this.readDeviceMac,
    required this.readBleName,
    required this.readRssi,
    required this.readLinkError,
    required this.refreshDevice,
    required this.result,
  });

  final BleTransport ble;
  final bool bleEnabled;
  final bool Function() isConnected;
  final String Function() readDeviceMac;
  final String Function() readBleName;
  final int? Function() readRssi;
  final String Function() readLinkError;
  final Future<void> Function() refreshDevice;
  final OperationResult result;

  static const String _knownMacsPrefKey = 'known_macs_v1';
  static const String _pairedBondsPrefKey = 'paired_bonds_v1';
  static const String _customBondNamesPrefKey = 'bond_custom_names_v1';
  static const String _selectedBondPrefKey = 'selected_bond_id_v1';

  final SerialQueue _bondQueue = SerialQueue();
  bool _disposed = false;

  bool scanning = false;
  int scanRemaining = 0;

  /// 正在发起配对的设备 MAC（无冒号大写）；无配对流程时为空。
  String pairingMac = '';

  /// 正在发起配对请求/等待系统与 BOOT 确认。
  bool pairingBusy = false;

  /// 配对请求已被设备接受，等待用户按下开发板 BOOT 按键确认。
  bool awaitingBootConfirm = false;

  /// 正在连接中的已绑定设备 MAC（无冒号大写）；无连接尝试时为空。
  String connectingMac = '';
  Timer? _scanTimer;
  Timer? _scanThrottleTimer;
  DateTime _lastScanNotify = DateTime.fromMillisecondsSinceEpoch(0);
  final List<ScanDevice> scanResults = <ScanDevice>[];
  final List<BondEntry> bonds = <BondEntry>[];
  /// 最近一次扫描/连接得到的信号强度缓存（MAC → rssi），供未连接与断开后的卡片展示。
  final Map<String, int> _lastRssi = <String, int>{};
  int? selectedBondId;
  final Map<String, String> _knownMacs = <String, String>{};
  final Map<int, String> _customBondNames = <int, String>{};

  int get bondCount => bonds.length;

  /// 当前选中的绑定条目；未指定或已失效时回退首项。
  BondEntry? get selectedBond {
    for (final BondEntry b in bonds) {
      if (b.id == selectedBondId) return b;
    }
    return bonds.isEmpty ? null : bonds.first;
  }

  bool isBondSelected(int id) => selectedBond?.id == id;

  bool get anyConnected => bonds.any((BondEntry bond) => bond.connected);

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> load() async {
    await Future.wait<void>(<Future<void>>[_loadKnownMacs(), _loadPairedBonds()]);
    await _loadBondPrefs();
    if (!_disposed) notifyListeners();
  }

  Future<void> _loadKnownMacs() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(_knownMacsPrefKey);
      if (raw == null || raw.isEmpty) return;
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map) {
        decoded.forEach((Object? key, Object? value) {
          if (key is String && value is String && value.isNotEmpty) {
            _knownMacs[key] = value;
          }
        });
      }
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  Future<void> _persistKnownMacs() {
    return _bondQueue.run<void>(() async {
      try {
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        await prefs.setString(_knownMacsPrefKey, jsonEncode(_knownMacs));
      } catch (_) {
        // 忽略存储不可用。
      }
    });
  }

  /// 设备名 → 完整 MAC 的本地缓存；固件 bond.list 只回传掩码 MAC，靠连接/配对/扫描补齐。
  void rememberFullMac(String mac, {String? name, bool persist = true}) {
    if (mac.isEmpty) return;
    final String key = (name != null && name.isNotEmpty) ? name : maskMac(mac);
    if (_knownMacs[key] == mac) return;
    _knownMacs[key] = mac;
    if (persist) unawaited(_persistKnownMacs());
  }

  Future<void> _loadPairedBonds() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(_pairedBondsPrefKey);
      if (raw == null || raw.isEmpty) return;
      final List<dynamic> decoded = jsonDecode(raw) as List<dynamic>;
      final List<BondEntry> loaded = <BondEntry>[];
      for (final dynamic item in decoded) {
        if (item is! Map) continue;
        final int? id = int.tryParse('${item['id']}');
        final String mac = formatMacColon('${item['mac'] ?? ''}');
        if (id == null || id <= 0 || normalizeMac(mac).length != 12) continue;
        loaded.add(BondEntry(
          id: id,
          maskedMac: maskMac(mac),
          mac: mac,
          name: '${item['name'] ?? ''}'.trim(),
        ));
      }
      if (loaded.isEmpty) return;
      bonds
        ..clear()
        ..addAll(loaded);
      syncWithConnection(connected: isConnected(), notify: false);
      _syncSelectedBond();
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  Future<void> _persistPairedBonds() {
    return _bondQueue.run<void>(() async {
      try {
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _pairedBondsPrefKey,
          jsonEncode(bonds
              .map((BondEntry b) => <String, dynamic>{
                    'id': b.id,
                    'name': b.name,
                    'mac': b.mac,
                    'maskedMac': b.maskedMac,
                  })
              .toList()),
        );
      } catch (_) {
        // 忽略存储不可用。
      }
    });
  }

  /// 连接就绪/刷新时把当前设备同步进本地配对列表并刷新在线标记；断开时标记离线。
  void syncWithConnection({required bool connected, bool notify = true}) {
    if (connected) {
      final String mac = readDeviceMac();
      final String name = readBleName();
      final String clean = normalizeMac(mac);
      if (clean.length == 12) {
        final bool known = bonds.any((BondEntry b) => normalizeMac(b.mac) == clean);
        if (known || name.startsWith(kBydDeviceNamePrefix)) {
          _upsertPairedBond(mac, name, connected: true);
          _syncBondsFromConnection();
          _syncSelectedBond();
        }
      }
    } else {
      final String clean = normalizeMac(readDeviceMac());
      bool changed = false;
      for (int i = 0; i < bonds.length; i++) {
        final BondEntry b = bonds[i];
        final bool current = clean.length == 12 &&
            (b.mac.isNotEmpty ? normalizeMac(b.mac) == clean : _maskedMatches(b.maskedMac, readDeviceMac()));
        final bool online = isConnected() && current;
        if (b.connected != online) {
          bonds[i] = _copyBond(b, connected: online);
          changed = true;
        }
      }
      if (changed) unawaited(_persistPairedBonds());
    }
    if (notify) notifyListeners();
  }

  /// 根据当前链路状态刷新本地配对条目的在线标记。
  void _syncBondsFromConnection() {
    final String deviceMac = readDeviceMac();
    final String clean = normalizeMac(deviceMac);
    bool changed = false;
    for (int i = 0; i < bonds.length; i++) {
      final BondEntry b = bonds[i];
      final bool current = clean.length == 12 &&
          (b.mac.isNotEmpty ? normalizeMac(b.mac) == clean : _maskedMatches(b.maskedMac, deviceMac));
      final bool online = isConnected() && current;
      if (b.connected != online) {
        bonds[i] = _copyBond(b, connected: online);
        changed = true;
      }
    }
    if (changed) unawaited(_persistPairedBonds());
  }

  BondEntry _copyBond(BondEntry b, {required bool connected}) => BondEntry(
        id: b.id,
        maskedMac: b.maskedMac,
        mac: b.mac,
        name: b.name,
        connected: connected,
        hidReady: b.hidReady,
        appSession: b.appSession,
      );

  BondEntry? _upsertPairedBond(String mac, String name, {bool connected = false}) {
    final String clean = normalizeMac(mac);
    if (clean.length != 12) return null;
    final String colonMac = formatMacColon(clean);
    final String masked = maskMac(clean);
    final int index = bonds.indexWhere(
      (BondEntry b) => normalizeMac(b.mac) == clean || (b.mac.isEmpty && b.maskedMac == masked),
    );
    if (index >= 0) {
      final BondEntry old = bonds[index];
      final BondEntry next = BondEntry(
        id: old.id,
        maskedMac: masked,
        mac: colonMac,
        name: name.trim().isNotEmpty ? name.trim() : old.name,
        connected: connected,
        hidReady: connected,
        appSession: old.appSession,
      );
      bonds[index] = next;
      unawaited(_persistPairedBonds());
      return next;
    }
    final int nextId = bonds.isEmpty
        ? 1
        : bonds.map((BondEntry b) => b.id).reduce((int a, int b) => a > b ? a : b) + 1;
    final BondEntry entry = BondEntry(
      id: nextId,
      maskedMac: masked,
      mac: colonMac,
      name: name.trim(),
      connected: connected,
      hidReady: connected,
    );
    bonds.add(entry);
    unawaited(_persistPairedBonds());
    return entry;
  }

  Future<void> _loadBondPrefs() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? rawNames = prefs.getString(_customBondNamesPrefKey);
      if (rawNames != null && rawNames.isNotEmpty) {
        final Object? decoded = jsonDecode(rawNames);
        if (decoded is Map) {
          decoded.forEach((Object? key, Object? value) {
            final int? id = int.tryParse('$key');
            if (id != null && value is String && value.trim().isNotEmpty) {
              _customBondNames[id] = value.trim();
            }
          });
        }
      }
      final int? savedSelected = prefs.getInt(_selectedBondPrefKey);
      if (savedSelected != null && bonds.any((BondEntry b) => b.id == savedSelected)) {
        selectedBondId = savedSelected;
      }
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  Future<void> _persistCustomBondNames() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _customBondNamesPrefKey,
        jsonEncode(_customBondNames.map((int k, String v) => MapEntry<String, String>('$k', v))),
      );
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  Future<void> _persistSelectedBondId() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final int? id = selectedBondId;
      if (id == null) {
        await prefs.remove(_selectedBondPrefKey);
      } else {
        await prefs.setInt(_selectedBondPrefKey, id);
      }
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  /// 本地/连接/扫描得到的原始设备名称（不受本地自定义名称影响）。
  String _baseBondName(BondEntry bond) {
    if (bond.name.isNotEmpty) return bond.name;
    if (bond.connected && readBleName().isNotEmpty) return readBleName();
    for (final ScanDevice device in scanResults) {
      if (_bondMatchesScan(bond, device)) return device.name;
    }
    return bond.maskedMac;
  }

  bool _bondMatchesScan(BondEntry bond, ScanDevice device) {
    final String clean = normalizeMac(device.mac);
    if (bond.mac.isNotEmpty && normalizeMac(bond.mac) == clean) return true;
    final String name = _baseBondName(bond);
    if (name.isNotEmpty && name != bond.maskedMac) return name == device.name;
    return bond.maskedMac == maskMac(device.mac);
  }

  /// 绑定条目对应的设备名称：本地自定义名称优先，其次固件名称、当前连接设备名、本地缓存与扫描结果。
  String bondDisplayName(BondEntry bond) {
    final String? custom = _customBondNames[bond.id];
    if (custom != null && custom.isNotEmpty) return custom;
    return _baseBondName(bond);
  }

  /// 绑定条目对应的完整 MAC：优先本地配对记录，其次当前连接设备、缓存与扫描结果。
  String bondFullMac(BondEntry bond) {
    if (bond.mac.isNotEmpty) return bond.mac;
    final String deviceMac = readDeviceMac();
    if (bond.connected &&
        deviceMac.isNotEmpty &&
        (_maskedMatches(bond.maskedMac, deviceMac) ||
            bond.maskedMac == maskMac(deviceMac) ||
            _baseBondName(bond) == readBleName())) {
      return deviceMac;
    }
    final String baseName = _baseBondName(bond);
    final String? known = _knownMacs[baseName] ?? _knownMacs[bond.maskedMac];
    if (known != null && known.isNotEmpty) return known;
    for (final ScanDevice device in scanResults) {
      if (_bondMatchesScan(bond, device)) return device.mac;
    }
    return bond.maskedMac;
  }

  /// 绑定条目的信号强度：当前连接取实时 RSSI，其次匹配扫描结果，最后回退最近一次已知值。
  int? bondRssi(BondEntry bond) {
    final String deviceMac = readDeviceMac();
    final int? rssi = readRssi();
    if (bond.connected &&
        rssi != null &&
        (isBondSelected(bond.id) ||
            (deviceMac.isNotEmpty && _maskedMatches(bond.maskedMac, deviceMac)))) {
      final String clean = normalizeMac(deviceMac);
      if (clean.length == 12) _lastRssi[clean] = rssi;
      return rssi;
    }
    for (final ScanDevice device in scanResults) {
      if (_bondMatchesScan(bond, device)) return device.rssi;
    }
    final String fullMac = normalizeMac(bondFullMac(bond));
    if (fullMac.length == 12) return _lastRssi[fullMac];
    return null;
  }

  /// 刷新绑定列表后校正选中项：优先当前连接设备对应的绑定，否则保留选中或回退首项。
  void _syncSelectedBond() {
    if (bonds.isEmpty) {
      selectedBondId = null;
      unawaited(_persistSelectedBondId());
      return;
    }
    final String deviceMac = readDeviceMac();
    if (deviceMac.isNotEmpty) {
      final String connectedMac = normalizeMac(deviceMac);
      for (final BondEntry bond in bonds) {
        final bool current = bond.mac.isNotEmpty
            ? normalizeMac(bond.mac) == connectedMac
            : _maskedMatches(bond.maskedMac, deviceMac);
        if (bond.connected && current) {
          if (selectedBondId != bond.id) {
            selectedBondId = bond.id;
            unawaited(_persistSelectedBondId());
          }
          return;
        }
      }
    }
    if (selectedBondId != null && bonds.any((BondEntry b) => b.id == selectedBondId)) return;
    final List<BondEntry> connected = bonds.where((BondEntry b) => b.connected).toList();
    selectedBondId = connected.isNotEmpty ? connected.first.id : bonds.first.id;
    unawaited(_persistSelectedBondId());
  }

  /// 指定已绑定设备是否正在连接中。
  bool isBondConnecting(BondEntry bond) {
    if (connectingMac.isEmpty) return false;
    return normalizeMac(bondFullMac(bond)) == connectingMac;
  }

  /// 切换当前选中的已绑定设备并尝试连接；连接成功返回 true。
  Future<bool> selectBond(int id) async {
    if (pairingBusy) return false;
    final int index = bonds.indexWhere((BondEntry b) => b.id == id);
    if (index < 0) return false;
    final BondEntry bond = bonds[index];
    if (isConnected() &&
        normalizeMac(readDeviceMac()) == normalizeMac(bondFullMac(bond))) {
      if (selectedBondId != id) {
        selectedBondId = id;
        unawaited(_persistSelectedBondId());
      }
      _upsertPairedBond(bondFullMac(bond), bondDisplayName(bond), connected: true);
      result.setResult('OK', null);
      notifyListeners();
      return true;
    }
    selectedBondId = id;
    unawaited(_persistSelectedBondId());
    notifyListeners();

    final String displayName = bondDisplayName(bond);
    final String mac = bondFullMac(bond);
    if (!bleEnabled) {
      result.setResult('not_ready', 'not_ready');
      notifyListeners();
      return false;
    }
    if (normalizeMac(mac).length != 12) {
      result.setResult('invalid_mac', 'invalid_mac');
      notifyListeners();
      return false;
    }
    connectingMac = normalizeMac(mac);
    notifyListeners();
    try {
      await ble.connectToMac(mac);
      if (_disposed) return false;
      notifyListeners();
      if (isConnected()) {
        _upsertPairedBond(mac, displayName, connected: true);
        result.setResult('OK', null);
        await refreshDevice();
        if (_disposed) return true;
        result.setResult('OK', null);
        notifyListeners();
        return true;
      }
      final String reason = readLinkError().isEmpty ? 'connect_failed' : readLinkError();
      result.setResult(reason, reason);
      notifyListeners();
      return false;
    } finally {
      if (!_disposed) {
        connectingMac = '';
        notifyListeners();
      }
    }
  }

  /// 断开当前设备连接（仅断开 APP 侧会话，保留本地已绑定记录与系统配对）。
  Future<void> disconnectCurrent() async {
    final int? liveRssi = readRssi();
    final String liveMac = normalizeMac(readDeviceMac());
    if (liveRssi != null && liveMac.length == 12) _lastRssi[liveMac] = liveRssi;
    await ble.disconnect();
    if (_disposed) return;
    result.setResult('OK', null);
    notifyListeners();
  }

  /// 修改绑定设备名称（仅保存本地，不写回固件）。
  Future<void> renameBond(int id, String name) async {
    if (!bonds.any((BondEntry b) => b.id == id)) return;
    final String trimmed = name.trim();
    if (trimmed.isEmpty) {
      _customBondNames.remove(id);
    } else {
      _customBondNames[id] = trimmed;
    }
    unawaited(_persistCustomBondNames());
    result.setResult('OK', null);
    notifyListeners();
  }

  /// 固件掩码形如 `A4:C1:38:**:**:**`，逐段比较非掩码位。
  static bool _maskedMatches(String masked, String mac) {
    final List<String> parts = masked.split(':');
    final String clean = mac.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
    if (parts.length != 6 || clean.length != 12) return false;
    for (int i = 0; i < 6; i++) {
      final String part = parts[i].replaceAll('*', '');
      if (part.isEmpty) continue;
      if (part.toUpperCase() != clean.substring(i * 2, i * 2 + 2)) return false;
    }
    return true;
  }

  bool isBonded(ScanDevice device) => bonds.any((BondEntry b) => _bondMatchesScan(b, device));

  void startScan({int seconds = 15}) {
    if (!bleEnabled) {
      result.setResult('not_ready', 'not_ready');
      notifyListeners();
      return;
    }
    // 扫描不依赖 GATT 会话：未连接（或尚无已配对设备）时也应立即开始扫描，
    // 否则新设备永远无法被搜索到。
    scanning = true;
    scanRemaining = seconds;
    scanResults.clear();
    _scanTimer?.cancel();
    _scanTimer = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      scanRemaining -= 1;
      if (scanRemaining <= 0) {
        scanRemaining = 0;
        scanning = false;
        timer.cancel();
      }
      notifyListeners();
    });
    notifyListeners();
    unawaited(_startRealScan(seconds));
  }

  void _applyScanResults(List<DiscoveredDevice> devices) {
    if (_disposed || !scanning) return;
    for (final DiscoveredDevice d in devices) {
      rememberFullMac(d.mac, name: d.name, persist: false);
      final String clean = normalizeMac(d.mac);
      if (clean.length == 12 && d.rssi != 0) _lastRssi[clean] = d.rssi;
    }
    scanResults
      ..clear()
      ..addAll(devices.map((DiscoveredDevice d) => ScanDevice(name: d.name, mac: d.mac, rssi: d.rssi)));
    notifyListeners();
  }

  Future<void> _startRealScan(int seconds) async {
    try {
      await ble.startScan(
        seconds: seconds,
        onResults: (List<DiscoveredDevice> devices) {
          if (_disposed || !scanning) return;
          final int elapsed = DateTime.now().difference(_lastScanNotify).inMilliseconds;
          if (elapsed >= 250) {
            _lastScanNotify = DateTime.now();
            _applyScanResults(devices);
            return;
          }
          _scanThrottleTimer?.cancel();
          _scanThrottleTimer = Timer(Duration(milliseconds: 250 - elapsed), () {
            _lastScanNotify = DateTime.now();
            _applyScanResults(devices);
          });
        },
      );
    } catch (e) {
      if (_disposed) return;
      scanning = false;
      scanRemaining = 0;
      _scanTimer?.cancel();
      final String code = bleErrorCode(e);
      result.setResult(code, code);
      notifyListeners();
    }
  }

  void stopScan() {
    _scanTimer?.cancel();
    _scanThrottleTimer?.cancel();
    _scanThrottleTimer = null;
    if (!scanning && scanRemaining == 0) {
      unawaited(ble.stopScan());
      return;
    }
    scanning = false;
    scanRemaining = 0;
    unawaited(ble.stopScan());
    notifyListeners();
  }

  /// 发起新设备配对：先连接并请求系统配对，设备进入 BOOT 确认阶段后置 [awaitingBootConfirm]，
  /// 待用户按下开发板 BOOT 按键完成配对后再继续握手并写入本地绑定列表。
  Future<void> pairDevice(ScanDevice device) async {
    rememberFullMac(device.mac, name: device.name);
    if (!bleEnabled || pairingBusy) return;
    pairingBusy = true;
    pairingMac = normalizeMac(device.mac);
    awaitingBootConfirm = false;
    result.setResult('', null);
    notifyListeners();
    try {
      await ble.pairToMac(
        device.mac,
        onBootConfirmRequired: () {
          if (_disposed || pairingMac != normalizeMac(device.mac)) return;
          awaitingBootConfirm = true;
          notifyListeners();
        },
      );
      if (_disposed) return;
      if (isConnected()) {
        final BondEntry? entry = _upsertPairedBond(device.mac, device.name, connected: true);
        if (entry != null) {
          selectedBondId = entry.id;
          unawaited(_persistSelectedBondId());
        }
        _syncBondsFromConnection();
        result.setResult('OK', null);
        await refreshDevice();
        if (!_disposed) result.setResult('OK', null);
      } else {
        final String reason = readLinkError().isEmpty ? 'connect_failed' : readLinkError();
        result.setResult(reason, reason);
      }
    } catch (e) {
      if (_disposed) return;
      final String code = bleErrorCode(e);
      result.setResult(code, code);
    } finally {
      if (!_disposed) {
        pairingBusy = false;
        pairingMac = '';
        awaitingBootConfirm = false;
        notifyListeners();
      }
    }
  }

  /// 取消进行中的配对（关闭等待提示并断开尚未完成的连接）。
  Future<void> abortPairing() async {
    if (!pairingBusy) return;
    awaitingBootConfirm = false;
    notifyListeners();
    await ble.disconnect();
  }

  Future<void> removeBond(int id) async {
    final int index = bonds.indexWhere((BondEntry b) => b.id == id);
    if (index < 0) return;
    final BondEntry removed = bonds[index];
    final String fullMac = bondFullMac(removed);
    result.setSystemUnbindFailed(false);
    if (_customBondNames.remove(id) != null) unawaited(_persistCustomBondNames());
    final bool wasCurrent = isConnected() && normalizeMac(readDeviceMac()) == normalizeMac(fullMac);
    bonds.removeAt(index);
    if (selectedBondId == id) {
      selectedBondId = bonds.isEmpty ? null : bonds.first.id;
      unawaited(_persistSelectedBondId());
    }
    result.setResult('OK', null);
    unawaited(_persistPairedBonds());
    notifyListeners();
    if (wasCurrent) {
      // 断开 APP 侧 GATT 会话；固件 bond_remove（删除手机绑定）仍不调用。
      await ble.disconnect();
      if (_disposed) return;
    }
    // 同步解除系统蓝牙配对，避免系统设置里残留并继续自动回连。
    // 剩余列表中仍有指向同一 MAC 的条目时只删记录，不解绑系统配对。
    final String clean = normalizeMac(fullMac);
    final bool shared = bonds.any((BondEntry b) => normalizeMac(bondFullMac(b)) == clean);
    if (clean.length == 12 && !shared) {
      final bool ok = await ble.removeSystemBond(fullMac);
      if (_disposed) return;
      result.setSystemUnbindFailed(!ok);
    }
    notifyListeners();
  }

  /// 恢复出厂后清空本地配对、缓存与扫描状态。
  void clearLocal() {
    _scanTimer?.cancel();
    _scanTimer = null;
    _scanThrottleTimer?.cancel();
    _scanThrottleTimer = null;
    scanning = false;
    scanRemaining = 0;
    pairingBusy = false;
    pairingMac = '';
    awaitingBootConfirm = false;
    connectingMac = '';
    scanResults.clear();
    bonds.clear();
    selectedBondId = null;
    _customBondNames.clear();
    _knownMacs.clear();
    _lastRssi.clear();
    unawaited(_persistCustomBondNames());
    unawaited(_persistPairedBonds());
    unawaited(_persistSelectedBondId());
    unawaited(_persistKnownMacs());
    unawaited(ble.stopScan());
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _scanTimer?.cancel();
    _scanThrottleTimer?.cancel();
    super.dispose();
  }
}
