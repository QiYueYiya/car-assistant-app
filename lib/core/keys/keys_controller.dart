import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../ble/ble_constants.dart';
import '../ble/ble_transport.dart';
import '../models/models.dart';
import '../protocol/byd_protocol.dart';
import '../state/operation_result.dart';
import '../storage/serial_queue.dart';
import '../watch/watch_qr_service.dart';

/// 钥匙存储与写入控制器：仅本地加密保存，禁止通过 BLE 从 ESP32 读取钥匙。
class KeysController extends ChangeNotifier {
  KeysController({
    required this.ble,
    required this.isConnected,
    required this.result,
  });

  final BleTransport ble;
  final bool Function() isConnected;
  final OperationResult result;

  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();
  static const String _savedKeysStorageKey = 'saved_keys_v1';
  final SerialQueue _keyQueue = SerialQueue();

  final List<KeyRecord> savedKeys = <KeyRecord>[];
  String family = '';
  bool _disposed = false;

  bool get hasLegacy => savedKeys.any((KeyRecord k) => k.isLegacy);
  bool get hasDk => savedKeys.any((KeyRecord k) => !k.isLegacy);
  String get legacyMaskedMac => deviceKey('legacy')?.maskedMac ?? '';
  String get dkMaskedMac => deviceKey('dk')?.maskedMac ?? '';

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  KeyRecord? deviceKey(String family) {
    for (final KeyRecord key in savedKeys) {
      if (key.family == family) return key;
    }
    return null;
  }

  Future<void> load() async {
    try {
      final String? raw = await _secureStorage.read(key: _savedKeysStorageKey);
      if (raw != null && raw.isNotEmpty) {
        final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
        savedKeys
          ..clear()
          ..addAll(list.whereType<Map<String, dynamic>>().map(KeyRecord.fromJson));
      }
    } catch (_) {
      // 插件不可用（如测试环境）时退化为内存保存。
    }
    if (!_disposed) notifyListeners();
  }

  /// 清空钥匙：在线时以固件返回结果为准，仅在成功时清本地；
  /// 离线时须显式 [localOnly]（界面二次确认“仅清本地”）才清除本地记录。
  Future<bool> clearKeys({bool localOnly = false}) async {
    if (isConnected()) {
      try {
        final BydReply r = await ble.request(BydOp.keyClear);
        if (_disposed) return false;
        result.setResult(r.ok ? 'OK' : r.errorText, r.ok ? null : r.errorText);
        if (!r.ok) {
          notifyListeners();
          return false;
        }
      } catch (e) {
        if (_disposed) return false;
        final String code = bleErrorCode(e);
        result.setResult(code, code);
        notifyListeners();
        return false;
      }
    } else if (!localOnly) {
      result.setResult('not_ready', 'not_ready');
      notifyListeners();
      return false;
    } else {
      result.setResult('OK', null);
    }
    savedKeys.clear();
    family = '';
    unawaited(_persistSavedKeys());
    notifyListeners();
    return true;
  }

  void saveLegacy({required String mac, required String addrType, required String uid, required String pwd}) {
    final KeyRecord record = KeyRecord(
      family: 'legacy',
      mac: normalizeMac(mac),
      addrType: addrType,
      uid: uid,
      pwd: pwd,
    );
    unawaited(_writeKey(record, remember: true));
  }

  void saveDk({required String mac, required String addrType, required String slot, required String dk}) {
    final KeyRecord record = KeyRecord(
      family: 'dk',
      mac: normalizeMac(mac),
      addrType: addrType,
      slot: slot,
      dk: dk,
    );
    unawaited(_writeKey(record, remember: true));
  }

  Future<void> _writeKey(KeyRecord record, {bool remember = false}) async {
    if (!isConnected()) {
      result.setResult('not_ready', 'not_ready');
      notifyListeners();
      return;
    }
    try {
      final BydReply r = await ble.request(
        record.isLegacy ? BydOp.keySetLegacy : BydOp.keySetDk,
        build: (TlvWriter w) {
          w.string(0x01, record.mac);
          w.u8(0x02, int.tryParse(record.addrType) ?? 0);
          if (record.isLegacy) {
            w.string(0x03, record.uid);
            w.string(0x04, record.pwd);
          } else {
            w.u8(0x05, int.tryParse(record.slot) ?? 1);
            w.string(0x06, record.dk);
          }
        },
        timeout: const Duration(seconds: 8),
      );
      if (!r.ok) {
        result.setResult(r.errorText, r.errorText);
        notifyListeners();
        return;
      }
      if (remember) _rememberSavedKey(record, notify: false);
      result.setResult('OK', null);
      notifyListeners();
    } catch (e) {
      final String code = bleErrorCode(e);
      result.setResult(code, code);
      notifyListeners();
    }
  }

  Future<void> uploadKeyToDevice(KeyRecord record) async {
    await _writeKey(record, remember: true);
  }

  /// 删除本地保存的钥匙（不读取、不探测 ESP32 当前钥匙）。
  Future<void> deleteSavedKey(KeyRecord record) async {
    final int index = savedKeys.indexWhere(
      (KeyRecord k) => k.family == record.family && normalizeMac(k.mac) == normalizeMac(record.mac),
    );
    if (index >= 0) {
      savedKeys.removeAt(index);
    } else {
      savedKeys.removeWhere((KeyRecord k) => k.family == record.family);
    }
    if (!savedKeys.any((KeyRecord k) => k.family == family)) {
      family = savedKeys.isEmpty ? '' : savedKeys.first.family;
    }
    result.setResult('OK', null);
    unawaited(_persistSavedKeys());
    notifyListeners();
  }

  void _rememberSavedKey(KeyRecord record, {bool notify = true}) {
    final String keyMac = normalizeMac(record.mac);
    final int index = savedKeys.indexWhere(
      (KeyRecord k) => k.family == record.family && normalizeMac(k.mac) == keyMac,
    );
    if (index >= 0) {
      savedKeys[index] = record;
    } else {
      savedKeys.add(record);
    }
    family = record.family;
    unawaited(_persistSavedKeys());
    if (notify) notifyListeners();
  }

  /// 扫码成功得到的钥匙资料转为本地记录并保存；资料不完整返回 null。
  KeyRecord? saveFromMaterial(WatchQrMaterial material) {
    final String mac = normalizeMac(material.carMac);
    KeyRecord? record;
    if (material.family == 'legacy') {
      record = KeyRecord(
        family: 'legacy',
        mac: mac,
        addrType: '0',
        uid: material.ownerPhone,
        pwd: material.password28Hex.toUpperCase(),
      );
    } else if (material.family == 'dk') {
      record = KeyRecord(
        family: 'dk',
        mac: mac,
        addrType: '0',
        slot: '${material.keySlot ?? 1}',
        dk: material.dkHex.toUpperCase(),
      );
    }
    if (record == null) return null;
    _rememberSavedKey(record);
    return record;
  }

  /// 恢复出厂后清理本地钥匙。
  void clearLocal() {
    savedKeys.clear();
    family = '';
    unawaited(_persistSavedKeys());
    notifyListeners();
  }

  Future<void> _persistSavedKeys() {
    return _keyQueue.run<void>(() async {
      try {
        await _secureStorage.write(
          key: _savedKeysStorageKey,
          value: jsonEncode(savedKeys.map((KeyRecord k) => k.toJson()).toList()),
        );
      } catch (_) {
        // 忽略存储不可用。
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
