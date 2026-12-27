// 比亚迪 Watch 授权二维码会话：端口原项目 WatchApiClient / WatchQrSession.
// 流程：云端校时 → createQrCode → 展示二维码 → 轮询 getQRCodeStatus →
// getToken → getVehicleInfo/getWatchBlueInfo → 解析蓝牙钥匙资料。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import 'watch_crypto.dart';

const String watchQrPrefix = 'watchQRCode://yangwang=SEC_PRE';

const List<String> _dkKeys = <String>[
  'dk',
  'dkey',
  'dKey',
  'digitalKey',
  'bluetoothDk',
  'watchDk',
  'watchBlueToothKey',
  'empowerBluetoothKey',
];
const List<String> _slotKeys = <String>[
  'empowerBluetoothKeyNo',
  'keyNumber',
  'keyNo',
  'bluetoothKeyNo',
  'dkSlot',
  'keySlot',
];
const List<String> _pwdKeys = <String>[
  'blueToothPassword',
  'bluetoothPassword',
  'btPassword',
  'shared_bt_password',
];
const List<String> _protoKeys = <String>['authBluetoothProtocol', 'bluetoothAuthProtocol', 'bluetooth_protocol'];
const List<String> _stateKeys = <String>['authBluetoothProtocolState'];
const List<String> _expiryKeys = <String>['empowerExpireTime', 'keyValidTo', 'expireTime'];
const List<String> _macKeys = <String>['bluetoothMacAddress', 'btMacAddress', 'macAddress', 'bleMac', 'carMac'];
const List<String> _modelKeys = <String>['modelName', 'model', 'seriesName'];
const List<String> _vinKeys = <String>['vin', 'VIN', 'vehicleVin'];
const List<String> _phoneKeys = <String>[
  'shared_bt_phone',
  'phone',
  'mobile',
  'phoneNo',
  'userPhone',
  'mobilePhone',
  'bluetoothPhone',
  'btPhone',
  'account',
  'username',
  'phoneNumber',
];

/// 解析得到的蓝牙钥匙资料。
class WatchQrMaterial {
  const WatchQrMaterial({
    required this.family,
    this.carMac = '',
    this.password28Hex = '',
    this.ownerPhone = '',
    this.phoneCandidates = const <String>[],
    this.dkHex = '',
    this.keySlot,
    this.expireTime,
    this.protocol,
    this.diagnosticsJson = '',
  });

  /// legacy / dk / dk_unissued / conflict / unknown。
  final String family;
  final String carMac;
  final String password28Hex;
  final String ownerPhone;
  final List<String> phoneCandidates;
  final String dkHex;
  final int? keySlot;
  final int? expireTime;
  final int? protocol;
  final String diagnosticsJson;

  int get dkHexLen => dkHex.length;
}

class _NodePath {
  const _NodePath(this.node, this.parents);

  final Map<String, dynamic> node;
  final List<Map<String, dynamic>> parents;
}

List<_NodePath> _watchPaths(dynamic payload) {
  final List<_NodePath> out = <_NodePath>[];
  final List<(dynamic, List<Map<String, dynamic>>)> pending = <(dynamic, List<Map<String, dynamic>>)>[
    (payload, <Map<String, dynamic>>[]),
  ];
  while (pending.isNotEmpty) {
    final (dynamic node, List<Map<String, dynamic>> parents) = pending.removeLast();
    if (node is Map) {
      final Map<String, dynamic> map = Map<String, dynamic>.from(node);
      final List<Map<String, dynamic>> path = <Map<String, dynamic>>[map, ...parents];
      out.add(_NodePath(map, path));
      final List<dynamic> vals = map.values.toList();
      for (int i = vals.length - 1; i >= 0; i--) {
        pending.add((vals[i], path));
      }
    } else if (node is List) {
      for (int i = node.length - 1; i >= 0; i--) {
        pending.add((node[i], parents));
      }
    }
  }
  return out;
}

String _watchText(dynamic raw) => raw is String ? raw.trim() : '';

String _normalizeMacText(String raw) {
  final String cleaned = raw.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
  if (cleaned.length != 12 || cleaned == '000000000000') return '';
  return List<String>.generate(6, (int i) => cleaned.substring(i * 2, i * 2 + 2)).join(':');
}

String _normalizeDkMac(dynamic raw) {
  if (raw is! String || !RegExp(r'^[0-9a-fA-F:\s-]+$').hasMatch(raw)) return '';
  final String mac = _normalizeMacText(raw);
  return mac == 'FF:FF:FF:FF:FF:FF' ? '' : mac;
}

String _normalizeDk(dynamic raw) {
  if (raw is! String) return '';
  final String cleaned = raw.replaceAll(RegExp(r'[\s:-]+'), '');
  return RegExp(r'^(?:[0-9a-fA-F]{2}){1,32}$').hasMatch(cleaned) ? cleaned.toLowerCase() : '';
}

int? _parseUint(dynamic raw, int maximum) {
  if (raw is String) {
    final String digitsRaw = raw.trim();
    if (!RegExp(r'^[0-9]+$').hasMatch(digitsRaw)) return null;
    final String digits = digitsRaw.replaceFirst(RegExp(r'^0+'), '');
    final String normalized = digits.isEmpty ? '0' : digits;
    if (normalized.length > '$maximum'.length) return null;
    raw = int.parse(normalized);
  }
  final int? value = raw is int ? raw : null;
  if (value == null) return null;
  return value >= 0 && value <= maximum ? value : null;
}

int? _parseExpireMs(dynamic raw) {
  dynamic v = raw;
  if (v is double && v == v.roundToDouble()) v = v.toInt();
  return _parseUint(v, 9007199254740991);
}

bool _validPhone(String raw) => RegExp(r'^1\d{10}$').hasMatch(raw.trim());

String _resolvePwd28Hex(String raw) {
  final String trimmed = raw.replaceAll(RegExp(r'\s+'), '');
  if (trimmed.isEmpty) return '';
  if (trimmed.length >= 28 && RegExp(r'^[0-9A-Fa-f]+$').hasMatch(trimmed)) {
    return trimmed.substring(0, 28).toUpperCase();
  }
  try {
    final List<int> decoded = watchB64d(trimmed);
    if (decoded.length >= 14) return watchBytesToHexUpper(decoded.sublist(0, 14));
  } catch (_) {
    // 非法 base64 忽略。
  }
  return '';
}

T? _firstWatchValue<T extends Object>(
  Iterable<Map<String, dynamic>> records,
  List<String> keys,
  T? Function(dynamic) parse,
) {
  for (final Map<String, dynamic> record in records) {
    for (final String key in keys) {
      if (!record.containsKey(key)) continue;
      final T? value = parse(record[key]);
      if (value != null && !(value is String && (value as String).isEmpty)) return value;
    }
  }
  return null;
}

List<String> _collectPhones(dynamic src) {
  final List<String> out = <String>[];
  String text;
  try {
    text = jsonEncode(src);
  } catch (_) {
    text = '$src';
  }
  final RegExp re = RegExp(r'1\d{10}');
  for (final RegExpMatch m in re.allMatches(text)) {
    final int start = m.start;
    final int end = m.end;
    bool digitAt(int idx) {
      final int c = text.codeUnitAt(idx);
      return c >= 0x30 && c <= 0x39;
    }

    if (start > 0 && digitAt(start - 1)) continue;
    if (end < text.length && digitAt(end)) continue;
    final String v = m.group(0)!;
    if (!out.contains(v)) out.add(v);
  }
  return out;
}

/// 从 getVehicleInfo / getWatchBlueInfo 返回资料中解析蓝牙钥匙。
WatchQrMaterial extractWatchMaterial(dynamic vehicleInfo, dynamic blueInfo) {
  final List<_NodePath> vehiclePaths = _watchPaths(vehicleInfo);
  final List<_NodePath> bluePaths = _watchPaths(blueInfo);
  final List<Map<String, dynamic>> vehicle = vehiclePaths.map((_NodePath p) => p.node).toList();
  final List<Map<String, dynamic>> blue = bluePaths.map((_NodePath p) => p.node).toList();
  final List<Map<String, dynamic>> records = <Map<String, dynamic>>[...vehicle, ...blue];
  final List<_NodePath> allPaths = <_NodePath>[...vehiclePaths, ...bluePaths];

  final List<_NodePath> issuance = allPaths
      .where((_NodePath p) => _dkKeys.any((String k) => _normalizeDk(p.node[k]).isNotEmpty))
      .toList();
  final List<Map<String, dynamic>> issuers = issuance.map((_NodePath p) => p.node).toList();

  final List<String> dkSecrets = <String>[];
  for (final Map<String, dynamic> r in issuers) {
    for (final String k in _dkKeys) {
      final String v = _normalizeDk(r[k]);
      if (v.isNotEmpty && !dkSecrets.contains(v)) dkSecrets.add(v);
    }
  }
  final String dk = dkSecrets.isEmpty ? '' : dkSecrets.first;

  final List<Map<String, dynamic>> parents = <Map<String, dynamic>>[];
  for (final _NodePath path in issuance) {
    final Map<String, dynamic> owner = path.node;
    final String ownMac = _firstWatchValue<String>(<Map<String, dynamic>>[owner], _macKeys, _normalizeDkMac) ?? '';
    final String ownVin = _firstWatchValue<String>(<Map<String, dynamic>>[owner], _vinKeys, _watchText) ?? '';
    for (int i = 1; i < path.parents.length; i++) {
      final Map<String, dynamic> ancestor = path.parents[i];
      final String mac = _firstWatchValue<String>(<Map<String, dynamic>>[ancestor], _macKeys, _normalizeDkMac) ?? '';
      final String vin = _firstWatchValue<String>(<Map<String, dynamic>>[ancestor], _vinKeys, _watchText) ?? '';
      if ((ownMac.isNotEmpty && mac.isNotEmpty && ownMac != mac) ||
          (ownVin.isNotEmpty && vin.isNotEmpty && ownVin != vin)) {
        break;
      }
      parents.add(ancestor);
    }
  }

  bool conflict = dkSecrets.length > 1;
  T? issued<T extends Object>(List<String> keys, T? Function(dynamic) parse) {
    bool usable(T? value) => value != null && !(value is String && (value as String).isEmpty);
    if (issuers.isEmpty) {
      return _firstWatchValue<T>(records, keys, parse);
    }
    final List<dynamic> supplied = <dynamic>[];
    for (final Map<String, dynamic> r in issuers) {
      for (final String k in keys) {
        if (r.containsKey(k) && r[k] != null && r[k] != '') supplied.add(r[k]);
      }
    }
    final List<dynamic> raw = supplied.isNotEmpty
        ? supplied
        : <dynamic>[
            for (final Map<String, dynamic> r in parents)
              for (final String k in keys)
                if (r.containsKey(k)) r[k],
          ];
    final List<T> choices = <T>[];
    for (final dynamic v in raw) {
      final T? parsed = parse(v);
      if (usable(parsed) && !choices.contains(parsed)) choices.add(parsed!);
    }
    if (choices.length > 1) conflict = true;
    return choices.isEmpty ? null : choices.first;
  }

  int? byteValue(dynamic raw) => _parseUint(raw, 255);
  int? slot = issued<int>(_slotKeys, byteValue);
  int? protocol = issued<int>(_protoKeys, byteValue);
  final bool reportsDk =
      records.any((Map<String, dynamic> r) => _protoKeys.any((String k) => byteValue(r[k]) == 1));
  if (dk.isEmpty && reportsDk) protocol = 1;
  _firstWatchValue<int>(<Map<String, dynamic>>[...issuers, ...records], _stateKeys, byteValue);

  String pwd = _firstWatchValue<String>(
        records,
        _pwdKeys,
        (dynamic raw) {
          final String v = _resolvePwd28Hex(_watchText(raw));
          return v.isEmpty ? null : v;
        },
      ) ??
      '';
  final List<dynamic> dkFields = <dynamic>[
    for (final Map<String, dynamic> r in records)
      for (final String k in _dkKeys)
        if (r.containsKey(k)) r[k],
  ];
  final bool emptyDk = dkFields.any(
    (dynamic value) =>
        value == null || (value is String && (value.trim().isEmpty || value.trim().toLowerCase() == 'null')),
  );

  final String family;
  if (dk.isNotEmpty) {
    family = 'dk';
  } else if (pwd.isNotEmpty) {
    family = 'legacy';
  } else if (protocol == 1 || emptyDk) {
    family = 'dk_unissued';
  } else {
    family = 'unknown';
  }

  final String mac = issued<String>(
        _macKeys,
        dk.isNotEmpty
            ? _normalizeDkMac
            : (dynamic raw) {
                final String text = _watchText(raw);
                return text.isEmpty ? null : _normalizeMacText(text);
              },
      ) ??
      '';
  final int? expiry = issued<int>(_expiryKeys, _parseExpireMs);
  final String expiryText = expiry == null
      ? (issued<String>(
              _expiryKeys,
              (dynamic raw) => raw is String && RegExp(r'^\d{4}[-/]\d{2}[-/]\d{2}[Tt 0-9:.+Zz-]*$').hasMatch(raw.trim())
                  ? raw.trim()
                  : null,
            ) ??
            '')
      : '';

  if (conflict) {
    return const WatchQrMaterial(family: 'conflict', diagnosticsJson: '{"keyFamily":"conflict"}');
  }

  String directPhone = '';
  outer:
  for (final Map<String, dynamic> r in records) {
    for (final String k in _phoneKeys) {
      if (!r.containsKey(k)) continue;
      final dynamic raw = r[k];
      String digits = '';
      if (raw is String || raw is int) digits = '$raw'.replaceAll(RegExp(r'\D+'), '');
      if (digits.isNotEmpty) {
        directPhone = digits;
        break outer;
      }
    }
  }
  final List<String> cands = <String>[];
  if (_validPhone(directPhone)) cands.add(directPhone);
  if (family == 'legacy') {
    for (final dynamic src in <dynamic>[vehicleInfo, blueInfo]) {
      if (src == null) continue;
      for (final String match in _collectPhones(src)) {
        if (!cands.contains(match)) cands.add(match);
      }
    }
  }

  final String vin = _firstWatchValue<String>(records, _vinKeys, _watchText) ?? '';
  final Map<String, dynamic> diagnostics = <String, dynamic>{
    'keyFamily': family,
    'authBluetoothProtocol': protocol,
    'hasDkField': dkFields.isNotEmpty,
    'hasDk': dk.isNotEmpty,
    'dkHexLen': dk.length,
    'hasKeySlot': slot != null,
    'keySlot': slot,
    'hasMac': mac.isNotEmpty,
    'hasLegacyPwd': pwd.isNotEmpty,
    'hasPhone': cands.isNotEmpty,
    'vinLength': vin.length,
  };
  final String modelName = _firstWatchValue<String>(records, _modelKeys, _watchText) ?? '';

  return WatchQrMaterial(
    family: family,
    carMac: mac,
    password28Hex: pwd,
    ownerPhone: cands.isNotEmpty ? cands.first : '',
    phoneCandidates: cands,
    dkHex: dk,
    keySlot: slot,
    expireTime: expiry,
    protocol: dk.isNotEmpty && protocol == null ? 1 : protocol,
    diagnosticsJson: jsonEncode(<String, dynamic>{
      ...diagnostics,
      'expireTimeText': expiryText,
      'modelName': modelName,
    }),
  );
}

class WatchQrListener {
  const WatchQrListener({
    required this.onStatus,
    required this.onQrReady,
    required this.onSuccess,
    required this.onExpired,
    required this.onStopped,
  });

  final void Function(String message, bool error) onStatus;
  final void Function(String payload, int round) onQrReady;
  final void Function(WatchQrMaterial material) onSuccess;

  /// 当前二维码超时未确认：会话结束，等待用户手动刷新。
  final void Function() onExpired;
  final void Function() onStopped;
}

abstract class WatchQrService {
  void start(WatchQrListener listener);
  void cancel();
  void dispose() {}
}

/// 默认实现：从 assets 加载 WBSK 加密资源并访问比亚迪云端。
class WatchQrServiceImpl implements WatchQrService {
  WatchQrServiceImpl({
    this.pollInterval = const Duration(milliseconds: 2500),
    this.roundTimeout = const Duration(seconds: 110),
    this.maxRounds = 4,
  });

  final Duration pollInterval;
  final Duration roundTimeout;
  final int maxRounds;

  Future<WatchChan>? _channelFuture;
  int _gen = 0;
  bool _running = false;
  WatchQrListener? _listener;
  final Map<Timer, Completer<void>> _sleepers = <Timer, Completer<void>>{};

  bool get isRunning => _running;

  Future<WatchChan> _ensureChannel() {
    return _channelFuture ??= _loadChannel();
  }

  Future<WatchChan> _loadChannel() async {
    try {
      final String predata = await rootBundle.loadString('assets/watch/predata_tables.json');
      final String keys = await rootBundle.loadString('assets/watch/wb_keys.json');
      final String ir = await rootBundle.loadString('assets/watch/wbsk_ir.json');
      final String templates = await rootBundle.loadString('assets/watch/wbsk_templates.json');
      final ByteData romData = await rootBundle.load('assets/watch/wbsk_rom.bin');
      final Uint8List rom = romData.buffer.asUint8List(romData.offsetInBytes, romData.lengthInBytes);
      final WatchChan chan = WatchChan.fromAssets(
        predataJson: predata,
        keysJson: keys,
        rom: rom,
        irJson: ir,
        templatesJson: templates,
      );
      final String err = chan.selftest();
      if (err.isNotEmpty) throw WatchApiError('加密通道自检失败，请重试');
      return chan;
    } catch (_) {
      _channelFuture = null;
      rethrow;
    }
  }

  @override
  void start(WatchQrListener listener) {
    _gen += 1;
    final int myGen = _gen;
    _listener = listener;
    _running = true;
    unawaited(_run(myGen, listener));
  }

  @override
  void cancel() {
    _gen += 1;
    _running = false;
    _listener = null;
    // 立即唤醒所有等待中的轮询定时器并取消，避免取消后仍挂起计时任务。
    for (final MapEntry<Timer, Completer<void>> entry in _sleepers.entries.toList()) {
      entry.key.cancel();
      if (!entry.value.isCompleted) entry.value.complete();
    }
    _sleepers.clear();
  }

  @override
  void dispose() {
    cancel();
  }

  bool _isCurrent(int gen) => _gen == gen;

  void _status(int gen, String message, {bool error = false}) {
    if (!_isCurrent(gen)) return;
    _listener?.onStatus(message, error);
  }

  String _errText(Object e) => e is WatchApiError ? e.message : '操作失败，请稍后重试';

  Future<void> _sleep(Duration duration, int gen) async {
    if (!_isCurrent(gen)) return;
    final Completer<void> waiter = Completer<void>();
    late final Timer timer;
    timer = Timer(duration, () {
      _sleepers.remove(timer);
      if (!waiter.isCompleted) waiter.complete();
    });
    _sleepers[timer] = waiter;
    await waiter.future;
  }

  Future<void> _run(int gen, WatchQrListener listener) async {
    try {
      WatchChan chan;
      try {
        chan = await _ensureChannel();
      } catch (e) {
        _status(gen, '加密通道不可用：${_errText(e)}', error: true);
        return;
      }
      if (!_isCurrent(gen)) return;

      for (int rnd = 1; rnd <= maxRounds; rnd++) {
        if (!_isCurrent(gen)) return;
        final WatchApiClient client = WatchApiClient(channel: chan);
        try {
          try {
            await client.serverTime();
          } catch (_) {
            // 校时失败沿用本地时钟。
          }
          if (!_isCurrent(gen)) return;
          _status(gen, '正在向比亚迪云端申请授权二维码（第 $rnd 轮）…');
          Map<String, dynamic> qrInfo;
          try {
            qrInfo = await client.createQrCode();
          } catch (e) {
            _status(gen, '申请二维码失败：${_errText(e)}，稍后重试…', error: true);
            await _sleep(const Duration(seconds: 3), gen);
            continue;
          }
          if (!_isCurrent(gen)) return;
          final String uuid = '${qrInfo['uuid'] ?? ''}'.trim();
          if (uuid.isEmpty) {
            _status(gen, '云端未返回二维码会话，稍后重试…', error: true);
            await _sleep(const Duration(seconds: 3), gen);
            continue;
          }
          if (!_isCurrent(gen)) return;
          listener.onQrReady('$watchQrPrefix$uuid', rnd);
          _status(gen, '请用比亚迪官方 App 扫描二维码并确认');

          final DateTime deadline = DateTime.now().add(roundTimeout);
          bool confirmed = false;
          while (DateTime.now().isBefore(deadline)) {
            if (!_isCurrent(gen)) return;
            try {
              final Map<String, dynamic> st = await client.qrCodeStatus(uuid);
              if (!_isCurrent(gen)) return;
              final String cs = '${st['codeStatus'] ?? ''}';
              if (client.appChannel != null && client.appChannel!.isNotEmpty) {
                confirmed = true;
                break;
              }
              if (cs.isNotEmpty && cs != '0') {
                _status(gen, '等待确认中（状态 $cs）…');
              }
            } catch (_) {
              // 轮询瞬时异常继续等待。
            }
            await _sleep(pollInterval, gen);
          }
          if (!_isCurrent(gen)) return;
          if (!confirmed) {
            listener.onExpired();
            return;
          }
          _status(gen, '已确认授权，正在换取手表会话…');

          bool tokenOk = false;
          for (int attempt = 1; attempt <= 3; attempt++) {
            if (!_isCurrent(gen)) return;
            try {
              await client.getToken(uuid);
              tokenOk = true;
              break;
            } catch (e) {
              if (attempt == 3) _status(gen, '换取会话失败：${_errText(e)}', error: true);
              await _sleep(const Duration(milliseconds: 1500), gen);
            }
          }
          if (!tokenOk) continue;

          _status(gen, '正在拉取车辆蓝牙钥匙资料…');
          WatchQrMaterial material = const WatchQrMaterial(family: 'unknown');
          for (int attempt = 0; attempt < 3; attempt++) {
            if (!_isCurrent(gen)) return;
            dynamic v;
            dynamic w;
            try {
              v = await client.vehicleInfo();
            } catch (_) {
              v = null;
            }
            try {
              w = await client.watchBlueInfo();
            } catch (_) {
              w = null;
            }
            material = extractWatchMaterial(v, w);
            if (material.family != 'unknown') break;
            await _sleep(const Duration(milliseconds: 1500), gen);
          }
          if (!_isCurrent(gen)) return;

          final String family = material.family;
          final bool success = family == 'dk' || family == 'legacy';
          String message;
          switch (family) {
            case 'dk':
              message = '扫码成功！已获取 DK 钥匙资料并保存';
              break;
            case 'legacy':
              message = '扫码成功！已获取 Legacy 钥匙资料并保存';
              break;
            case 'dk_unissued':
              message = '检测到新钥匙车型，但云端暂未下发蓝牙钥匙，请先在比亚迪官方 App 的蓝牙钥匙/授权详情中开启授权后重试。';
              break;
            case 'conflict':
              message = '检测到相互冲突的钥匙资料，请确认车辆后重新扫码。';
              break;
            default:
              message = '授权已确认，但云端未返回可用蓝牙钥匙资料，请先在官方 App 开通蓝牙钥匙后再试。';
          }
          if (family == 'dk' && material.keySlot == null) {
            message = '$message（云端未返回钥匙槽位，请在卡片详情中补填）';
          }
          if (success) {
            listener.onSuccess(material);
          } else {
            _status(gen, message, error: true);
          }
          return;
        } finally {
          client.clearSession();
        }
      }
      if (_isCurrent(gen)) {
        _status(gen, '二维码连续多次超时未确认，请点击刷新重新生成。', error: true);
      }
    } catch (e) {
      _status(gen, '扫码流程异常：${_errText(e)}', error: true);
    } finally {
      if (_isCurrent(gen)) {
        _running = false;
        listener.onStopped();
      }
    }
  }
}
