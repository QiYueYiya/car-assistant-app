// 比亚迪手表端云端接口的加密/签名/通道实现（移植自原项目 WatchCrypto.kt 与 WatchApiClient.kt）。
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5, Hmac, sha256;
import 'package:pointycastle/export.dart';

import 'wbsk_crypto.dart';

const String _hex = '0123456789abcdef';
const List<int> _zero16 = <int>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

String quoteWatchJson(String s) {
  final StringBuffer sb = StringBuffer('"');
  for (final int c in s.codeUnits) {
    if (c == 0x22) {
      sb.write('\\"');
    } else if (c == 0x5C) {
      sb.write('\\\\');
    } else if (c == 0x0A) {
      sb.write('\\n');
    } else if (c == 0x0D) {
      sb.write('\\r');
    } else if (c == 0x09) {
      sb.write('\\t');
    } else if (c == 0x08) {
      sb.write('\\b');
    } else if (c == 0x0C) {
      sb.write('\\f');
    } else if (c < 0x20) {
      sb.write('\\u${c.toRadixString(16).padLeft(4, '0')}');
    } else {
      sb.writeCharCode(c);
    }
  }
  sb.write('"');
  return sb.toString();
}

/// 与原项目 WatchPy.value 一致的有序 JSON 序列化。
String watchJsonValue(dynamic o) {
  if (o == null) return 'null';
  if (o is String) return quoteWatchJson(o);
  if (o is bool) return o ? 'true' : 'false';
  if (o is num) return o.toString();
  if (o is Map) {
    final String inner = o.entries
        .map((MapEntry<dynamic, dynamic> e) => '${quoteWatchJson('${e.key}')}: ${watchJsonValue(e.value)}')
        .join(', ');
    return '{$inner}';
  }
  if (o is Iterable) {
    return '[${o.map(watchJsonValue).join(', ')}]';
  }
  return quoteWatchJson('$o');
}

String watchJsonObj(Map<String, dynamic> m) {
  final StringBuffer sb = StringBuffer('{');
  bool first = true;
  m.forEach((String k, dynamic v) {
    if (!first) sb.write(', ');
    first = false;
    sb.write('${quoteWatchJson(k)}: ${watchJsonValue(v)}');
  });
  sb.write('}');
  return sb.toString();
}

String watchBytesToHex(List<int> b) {
  final StringBuffer sb = StringBuffer();
  for (final int x in b) {
    final int v = x & 0xFF;
    sb.write(_hex[v >> 4]);
    sb.write(_hex[v & 15]);
  }
  return sb.toString();
}

String watchBytesToHexUpper(List<int> b) => watchBytesToHex(b).toUpperCase();

Uint8List watchHexToBytes(String s) {
  final String t = s.trim();
  if (t.length.isOdd) throw const FormatException('invalid hex length');
  final Uint8List out = Uint8List(t.length ~/ 2);
  for (int i = 0; i < out.length; i++) {
    final int hi = int.tryParse(t[i * 2], radix: 16) ?? -1;
    final int lo = int.tryParse(t[i * 2 + 1], radix: 16) ?? -1;
    if (hi < 0 || lo < 0) throw const FormatException('invalid hex char');
    out[i] = (hi << 4) | lo;
  }
  return out;
}

Uint8List watchB64d(String s) {
  final String cleaned = s.replaceAll(RegExp(r'\s+'), '');
  final int pad = (4 - cleaned.length % 4) % 4;
  return base64.decode(pad > 0 ? cleaned + ('=' * pad) : cleaned);
}

String watchB64e(List<int> b) => base64.encode(b);

String watchStr(dynamic v) => v == null ? '' : '$v';

/// 可清零的会话令牌缓冲区：落盘/日志均不接触，清理时覆盖字节，仅请求时临时解码。
class _SecretText {
  _SecretText(String value) : _bytes = Uint8List.fromList(utf8.encode(value));

  Uint8List _bytes;

  bool get isEmpty => _bytes.isEmpty;

  String reveal() => utf8.decode(_bytes);

  void clear() {
    _bytes.fillRange(0, _bytes.length, 0);
    _bytes = Uint8List(0);
  }
}

class WatchApiError implements Exception {
  WatchApiError(this.message);

  final String message;

  @override
  String toString() => message;
}

class WatchCipher {
  static String obfMd5(dynamic s) {
    final List<int> input = s is List<int> ? s : utf8.encode('$s');
    final List<int> digest = md5.convert(input).bytes;
    final List<int> out = <int>[
      ...digest.sublist(12, 16),
      ...digest.sublist(4, 8),
      ...digest.sublist(8, 12),
      ...digest.sublist(0, 4),
    ];
    return watchBytesToHex(out);
  }

  static String hmacSha256Hex(String text, String key) {
    final Hmac mac = Hmac(sha256, utf8.encode(key));
    return watchBytesToHexUpper(mac.convert(utf8.encode(text)).bytes);
  }

  static Uint8List _key32(String keyB64) {
    final Uint8List raw = watchB64d(keyB64);
    if (raw.length >= 32) return Uint8List.sublistView(raw, 0, 32);
    final Uint8List out = Uint8List(32);
    out.setRange(0, raw.length, raw);
    return out;
  }

  static String aes256CbcEncryptBase64Key(String plain, String keyB64) {
    final PaddedBlockCipherImpl cipher = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()));
    cipher.init(
      true,
      PaddedBlockCipherParameters<ParametersWithIV<KeyParameter>, Null>(
        ParametersWithIV<KeyParameter>(KeyParameter(_key32(keyB64)), Uint8List.fromList(_zero16)),
        null,
      ),
    );
    final Uint8List out = cipher.process(Uint8List.fromList(utf8.encode(plain)));
    return watchBytesToHexUpper(out);
  }

  static String aes256CbcDecryptBase64Key(String cipherHex, String keyB64) {
    final PaddedBlockCipherImpl cipher = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()));
    cipher.init(
      false,
      PaddedBlockCipherParameters<ParametersWithIV<KeyParameter>, Null>(
        ParametersWithIV<KeyParameter>(KeyParameter(_key32(keyB64)), Uint8List.fromList(_zero16)),
        null,
      ),
    );
    final Uint8List out = cipher.process(watchHexToBytes(cipherHex));
    return utf8.decode(out);
  }

  static String buildWatchSign(Map<String, String> params, String signKey) {
    final List<String> keys = params.keys.where((String k) => k != 'sign').toList()..sort();
    final StringBuffer sb = StringBuffer();
    for (final String k in keys) {
      sb.write('$k=${params[k]}&');
    }
    sb.write('password=$signKey');
    return hmacSha256Hex(sb.toString(), signKey);
  }

  /// 与原项目自检向量一致；返回空串表示通过。
  static String selftest() {
    final List<String> errs = <String>[];
    void chk(String name, String got, String exp) {
      if (got != exp) errs.add('$name mismatch');
    }

    chk('obfMd5(abc)', obfMd5('abc'), '28e17f723cd24fb0d6963f7d90015098');
    chk('obfMd5(hello)', obfMd5('hello'), '1017c592bc4b2a76b9719d915d41402a');
    chk(
      'hmacSha256Hex',
      hmacSha256Hex('hello', 'key'),
      '9307B3B915EFB5171FF14D8CB55FBCC798C6C0EF1456D66DED1A6AA723A58B7B',
    );
    final String kb = watchB64e(List<int>.generate(32, (int i) => i));
    chk(
      'aes256Cbc',
      aes256CbcEncryptBase64Key('HELLO-WORLD-1234', kb),
      'EE4CA93AFD4C8B1E460DFB559D69889A27053AAF1B5C487D3611E5FC45843380',
    );
    chk(
      'buildWatchSign',
      buildWatchSign(<String, String>{'watchImei': 'AAA', 'reqTimestamp': '123', 'watchModel': 'WATCH'}, 'AAA'),
      'AFAFD978485984C510133463F9C8B3470DB017A0FF273BCB22CCBC9B116DEC91',
    );
    return errs.join('; ');
  }
}

/// WBSK 加密通道：把业务 JSON 包装为 `F...` / `S...` 密文并反向解密。
class WatchChan {
  WatchChan._(this._pre, this._keys, this._crypto);

  final Map<String, List<int>> _pre;
  final Map<String, String> _keys;
  final WbskCrypto _crypto;

  static const Map<String, String> deviceDefault = <String, String>{
    'ostype': 'and',
    'imei': 'BANGCLE01234',
    'mac': '00:00:00:00:00:00',
    'model': 'WATCH',
    'sdk': '35',
    'mod': 'Xiaomi',
  };

  factory WatchChan.fromAssets({
    required String predataJson,
    required String keysJson,
    required Uint8List rom,
    required String irJson,
    required String templatesJson,
  }) {
    final Map<String, dynamic> preObj = jsonDecode(predataJson) as Map<String, dynamic>;
    final Map<String, List<int>> pre = <String, List<int>>{};
    preObj.forEach((String k, dynamic v) {
      final List<int> table = (v as List<dynamic>).map((dynamic e) => (e as num).toInt() & 0xFF).toList();
      if (table.length != 256) throw StateError('$k size=${table.length}');
      pre[k] = table;
    });
    final Map<String, dynamic> keyObj = jsonDecode(keysJson) as Map<String, dynamic>;
    final Map<String, String> keys = <String, String>{};
    keyObj.forEach((String k, dynamic v) => keys[k] = '$v');
    final WbskCrypto crypto = WbskCrypto.fromAssets(
      rom: rom,
      irJson: irJson,
      templatesJson: templatesJson,
    );
    return WatchChan._(pre, keys, crypto);
  }

  List<int> _mapBytes(List<int> b, String table) {
    final List<int> t = _pre[table]!;
    return b.map((int x) => t[x & 0xFF]).toList();
  }

  List<int> _in1(List<int> b) {
    final List<int> t = _pre['T_PRE_DATA_IN1']!;
    final List<int> out = List<int>.filled(b.length + 256, 0);
    for (int i = 0; i < b.length; i++) {
      out[i] = t[b[i] & 0xFF];
    }
    return out;
  }

  List<int> _out1(List<int> b, int n0) {
    final List<int> t = _pre['T_PRE_DATA_OUT1']!;
    int n = n0;
    final List<int> out = List<int>.generate(n, (int k) => t[b[k] & 0xFF]);
    int p = out[n - 1] & 0xFF;
    if (p == 0) p = 256;
    if (n > p) n -= p;
    return out.sublist(0, n);
  }

  static String appendField(String body, String key, String value) {
    if (body.endsWith(']')) {
      return '${body.substring(0, body.length - 2)},"$key":"$value"}]';
    }
    if (body.endsWith('}')) {
      return '${body.substring(0, body.length - 1)},"$key":"$value"}';
    }
    return body;
  }

  static String wrapDevice(String body, {Map<String, String>? device, String? serviceTime}) {
    final Map<String, String> d = <String, String>{...deviceDefault};
    if (device != null) d.addAll(device);
    final String st = serviceTime ?? DateTime.now().millisecondsSinceEpoch.toString();
    String b = body;
    for (final String k in <String>['ostype', 'imei', 'mac', 'model', 'sdk']) {
      b = appendField(b, k, d[k] ?? '');
    }
    b = appendField(b, 'serviceTime', st);
    b = appendField(b, 'mod', d['mod'] ?? '');
    b = appendField(b, 'checkcode', WatchCipher.obfMd5(b));
    return b;
  }

  String b(String msg, {String prefix = 'F', Map<String, String>? device, String? serviceTime}) {
    final int variant = prefix == 'S' ? 1 : 0;
    final String body = wrapDevice(msg, device: device, serviceTime: serviceTime);
    final List<int> x = _mapBytes(utf8.encode(body), 'T_PRE_DATA_IN0');
    final Uint8List y = _crypto.aesEncryptByteArr(
      Uint8List.fromList(x),
      _keys['wb_enc$variant']!,
      Uint8List.fromList(_mapBytes(_zero16, 'T_PRE_IV0')),
    )!;
    return prefix + watchB64e(_mapBytes(y, 'T_PRE_DATA_OUT0'));
  }

  String c(String cipher) {
    if (cipher.isEmpty) return '';
    final String head = cipher[0];
    final int variant = head == 'S' ? 1 : 0;
    final String b64 = (head == 'F' || head == 'S') ? cipher.substring(1) : cipher;
    final List<int> cBytes = watchB64d(b64);
    final List<int> x = _in1(cBytes);
    final Uint8List y = _crypto.aesDecryptByteArr(
      Uint8List.fromList(x),
      _keys['wb_dec$variant']!,
      Uint8List.fromList(_mapBytes(_zero16, 'T_PRE_IV1')),
    )!;
    return utf8.decode(_out1(y, cBytes.length));
  }

  /// 与原项目 WatchChan.selftest 一致；返回空串表示通过。
  String selftest() {
    final List<String> errs = <String>[];
    final String cipherSelf = WatchCipher.selftest();
    if (cipherSelf.isNotEmpty) errs.add(cipherSelf);
    final String e1 = b('hello', prefix: 'F', serviceTime: '1758800000000');
    if (e1 != 'FsFbBBn9/qw4cYEF9S1Jk6w==') errs.add('ct.b(hello) mismatch');
    if (c(e1) != 'hello') errs.add('ct.c(roundtrip) mismatch');
    final String wrapped = wrapDevice('{"a":1}', serviceTime: '1758800000000');
    const String expectedWrapped =
        '{"a":1,"ostype":"and","imei":"BANGCLE01234","mac":"00:00:00:00:00:00",'
        '"model":"WATCH","sdk":"35","serviceTime":"1758800000000","mod":"Xiaomi",'
        '"checkcode":"9991925181762596d46bc8da347d2fff"}';
    if (wrapped != expectedWrapped) errs.add('wrapDevice mismatch');
    final String e2 = b(
      '{"appVersion":"470","softType":"0"}',
      prefix: 'F',
      serviceTime: '1758800000000',
    );
    const String expectedE2 =
        'FcP2mCMhuTTclKaBGJg2MyZx7Q4RxJlCF3oCp9UIvXPuGeLOFQ93P3Bu3wi0Ev+ODGvQBZ4HBclNJyg+TYablWIHzl4'
        'If8W5t6+rKcVkdz+IlNblRvIUfDfpN0TkdmZVK/ASxT3zWQcj0IFjsE64pkd0JnaOBlqb5M+PrAYZW0lsIPvtGd'
        '2yPgEz49/FN4QOm5sGhkURJJ/3HvWHEXYy0hDqNbc+eUeJMWANHzEUs036cdkZOetMBQGYLyvJzKn806gvh1Vozi'
        '7foo+0hn1yT16g9HdSjVLMGbrCMJ5pSK7M=';
    if (e2 != expectedE2) errs.add('ct.b(appVersion) mismatch');
    return errs.join('; ');
  }
}

String newWatchImei() {
  final Random rnd = Random.secure();
  final Uint8List b = Uint8List(32);
  for (int i = 0; i < 32; i++) {
    b[i] = rnd.nextInt(256);
  }
  return watchB64e(b);
}

String _newUuid() {
  final Random rnd = Random.secure();
  final List<int> b = List<int>.generate(16, (_) => rnd.nextInt(256));
  b[6] = (b[6] & 0x0F) | 0x40;
  b[8] = (b[8] & 0x3F) | 0x80;
  final String h = watchBytesToHex(b);
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

class WatchApiClient {
  WatchApiClient({required this.channel, String? watchImei, DateTime Function()? now})
      : watchImei = watchImei ?? newWatchImei(),
        _now = now ?? DateTime.now;

  static const String base = 'https://dilinkwatchapp-cn.byd.auto/';
  static const String pCreateQr = 'watch/watchApp/login/watchLogin/createQrCode';
  static const String pTime = 'watch/watchApp/login/watchLogin/getServerCurrentTime';
  static const String pQrStatus = 'watch/watchApp/login/watchLogin/getQRCodeStatus';
  static const String pToken = 'watch/watchApp/login/watchLogin/getToken';
  static const String pVehicle = 'watch/watchApp/login/watchLogin/getVehicleInfo';
  static const String pBlue = 'watch/discern/bluetooth/getWatchBlueInfo';
  static const String watchAppVersion = '470';
  static const String watchOs = 'ANDROID';
  static const Duration defaultTimeout = Duration(seconds: 20);

  final WatchChan channel;
  final String watchImei;
  final DateTime Function() _now;

  int timeBase = 0;
  _SecretText? _signToken;
  _SecretText? _encryToken;
  String? appChannel;
  String? identifier;
  String? identifierType;
  String? objective;
  String? vehicleBrand;
  String appVersion = watchAppVersion;
  String softType = '0';
  String? terminalType;

  /// 清除会话令牌等敏感字段；不写入任何调试日志。
  void clearSession() {
    _signToken?.clear();
    _signToken = null;
    _encryToken?.clear();
    _encryToken = null;
    appChannel = null;
    identifier = null;
    identifierType = null;
    objective = null;
    vehicleBrand = null;
    terminalType = null;
  }

  String _reqTs() => '${timeBase + _now().millisecondsSinceEpoch}';

  /// 复用的 keep-alive 客户端，避免每次二维码轮询都重新 TCP/TLS 握手。
  static final HttpClient _sharedHttpClient = HttpClient()
    ..connectionTimeout = defaultTimeout
    ..idleTimeout = const Duration(seconds: 30);

  /// 证书固定：构建时通过 --dart-define=WATCH_API_PIN_SHA256=<叶子证书 DER 的 SHA-256 hex> 配置。
  /// debug/测试构建允许缺省；release 构建强制要求配置，避免默认系统 CA 被中间人替换。
  static const String _certPinSha256 = String.fromEnvironment('WATCH_API_PIN_SHA256');
  static const bool _isReleaseBuild = bool.fromEnvironment('dart.vm.product');

  Future<String> _post(String path, String bodyJson) async {
    final String inner = channel.b(bodyJson, prefix: 'F');
    final String outer = watchJsonObj(<String, dynamic>{'request': inner});
    try {
      final HttpClientRequest req = await _sharedHttpClient.postUrl(Uri.parse(base + path)).timeout(defaultTimeout);
      req.headers.set('Content-Type', 'application/json; charset=utf-8');
      req.headers.set('X-Request-id', 'android-${_newUuid()}');
      req.headers.set('User-Agent', 'okhttp/4.9.1');
      final List<int> bytes = utf8.encode(outer);
      req.contentLength = bytes.length;
      req.add(bytes);
      final HttpClientResponse resp = await req.close().timeout(defaultTimeout);
      if (_certPinSha256.isEmpty) {
        if (_isReleaseBuild) {
          throw WatchApiError('发布版本未配置云端证书指纹（WATCH_API_PIN_SHA256）');
        }
      } else {
        final String expected = _certPinSha256.replaceAll(':', '').trim().toLowerCase();
        if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expected)) {
          throw WatchApiError('云端证书指纹配置无效');
        }
        final List<int>? der = resp.certificate?.der;
        if (der == null) {
          throw WatchApiError('云端未提供证书，无法校验指纹');
        }
        final String actual = watchBytesToHex(sha256.convert(der).bytes).toLowerCase();
        if (actual != expected) {
          throw WatchApiError('云端证书指纹校验失败');
        }
      }
      final String text = await utf8.decodeStream(resp).timeout(defaultTimeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw WatchApiError('云端接口请求失败（状态码 ${resp.statusCode}）');
      }
      return text;
    } on WatchApiError {
      rethrow;
    } catch (e) {
      throw WatchApiError('请求比亚迪云端失败，请检查网络后重试');
    }
  }

  static dynamic _safeJson(String text, {bool allowList = false}) {
    try {
      final dynamic parsed = jsonDecode(text.isEmpty ? '{}' : text);
      if (parsed is Map) return parsed;
      if (allowList && parsed is List) return parsed;
      return null;
    } catch (_) {
      return null;
    }
  }

  static String? _firstStr(Map<String, dynamic> o, List<String> keys) {
    for (final String k in keys) {
      final dynamic v = o[k];
      if (v is String && v.isNotEmpty) return v;
    }
    return null;
  }

  Map<String, dynamic> _unwrap(String raw) {
    final dynamic resDyn = _safeJson(raw);
    if (resDyn is! Map) throw WatchApiError('云端响应格式异常');
    final Map<String, dynamic> res = Map<String, dynamic>.from(resDyn);
    final dynamic code = res['code'];
    final bool hasCode = code != null && '$code'.isNotEmpty;
    final String? rdOuter = _firstStr(res, <String>['respondData', 'response']);
    if (hasCode || rdOuter == null || rdOuter.isEmpty) return res;
    String innerTxt;
    try {
      innerTxt = channel.c(rdOuter);
    } catch (_) {
      throw WatchApiError('云端外层解密失败');
    }
    if (innerTxt.isEmpty) return res;
    final dynamic innerDyn = _safeJson(innerTxt);
    if (innerDyn is! Map) return res;
    final Map<String, dynamic> out = Map<String, dynamic>.from(innerDyn);
    final String? rdIn = _firstStr(out, <String>['respondData', 'response']);
    if (rdIn != null && rdIn.isNotEmpty) out['respondData'] = rdIn;
    return out;
  }

  dynamic _business(String raw, String aesKey, {bool allowList = false}) {
    final Map<String, dynamic> res = _unwrap(raw);
    final dynamic codeDyn = res['code'];
    final String code = codeDyn == null ? '' : '$codeDyn';
    if (code.isNotEmpty && code != '0') {
      final String msg = '${res['message'] ?? ''}';
      final bool chineseMsg = RegExp(r'[\u4e00-\u9fff]').hasMatch(msg);
      final String suffix =
          chineseMsg && msg.isNotEmpty ? '：${msg.length > 80 ? msg.substring(0, 80) : msg}' : '';
      throw WatchApiError('云端授权失败（错误码 $code$suffix）');
    }
    final String? rd = _firstStr(res, <String>['respondData']);
    if (rd == null || rd.isEmpty) return <String, dynamic>{};
    final String plain = WatchCipher.aes256CbcDecryptBase64Key(rd, aesKey);
    final dynamic parsed = _safeJson(plain, allowList: allowList);
    return parsed ?? <String, dynamic>{};
  }

  String _bodyWatchInfo({Map<String, String>? extra}) {
    final Map<String, String> tm = <String, String>{
      'watchImei': watchImei,
      'watchModel': 'WATCH',
      'watchBrand': 'byd',
      'watchName': 'WATCH',
      'reqTimestamp': _reqTs(),
      'watchAppVersion': watchAppVersion,
      'watchOs': watchOs,
    };
    if (extra != null) tm.addAll(extra);
    tm['sign'] = WatchCipher.buildWatchSign(tm, watchImei);
    return watchJsonObj(tm);
  }

  String _bodyParams(
    Map<String, String> innerMap,
    String encKey,
    String signKey, {
    required bool withIdentity,
    required bool withAppChannel,
  }) {
    final String encryData = WatchCipher.aes256CbcEncryptBase64Key(watchJsonObj(innerMap), encKey);
    final String ts = _reqTs();
    final Map<String, dynamic> body = <String, dynamic>{
      'encryData': encryData,
      'reqTimestamp': ts,
      'watchImei': watchImei,
    };
    final Map<String, String> signMap = <String, String>{...innerMap};
    signMap['watchImei'] = watchImei;
    signMap['reqTimestamp'] = ts;
    if (withIdentity) {
      signMap['identifierType'] = watchStr(identifierType);
      signMap['objective'] = watchStr(objective);
      signMap['identifier'] = watchStr(identifier);
      signMap['appChannel'] = watchStr(appChannel);
      signMap['vehicleBrand'] = watchStr(vehicleBrand);
    } else if (withAppChannel) {
      signMap['appChannel'] = watchStr(appChannel);
    }
    body['sign'] = WatchCipher.buildWatchSign(signMap, signKey);
    if (withIdentity) {
      final List<MapEntry<String, String?>> pairs = <MapEntry<String, String?>>[
        MapEntry<String, String?>('identifier', identifier),
        MapEntry<String, String?>('identifierType', identifierType),
        MapEntry<String, String?>('objective', objective),
        MapEntry<String, String?>('vehicleBrand', vehicleBrand),
        MapEntry<String, String?>('appChannel', appChannel),
      ];
      for (final MapEntry<String, String?> e in pairs) {
        if (e.value != null) body[e.key] = e.value;
      }
    } else if (withAppChannel && appChannel != null) {
      body['appChannel'] = appChannel;
    }
    return watchJsonObj(body);
  }

  String _bodyLoginParams() {
    final Map<String, String> inner = <String, String>{
      'appVersion': watchStr(appVersion),
      'softType': watchStr(softType),
    };
    if (terminalType != null && terminalType!.trim().isNotEmpty) {
      inner['terminalType'] = terminalType!;
    }
    return _bodyParams(
      inner,
      _encryToken?.reveal() ?? '',
      _signToken?.reveal() ?? watchImei,
      withIdentity: true,
      withAppChannel: true,
    );
  }

  Future<void> serverTime() async {
    final String body = _bodyWatchInfo(extra: const <String, String>{'objective': '', 'identifier': ''});
    final String raw = await _post(pTime, body);
    final Map<String, dynamic> res = _unwrap(raw);
    final String? rd = _firstStr(res, <String>['respondData']);
    if (rd == null || rd.isEmpty) return;
    final dynamic objDyn = _safeJson(WatchCipher.aes256CbcDecryptBase64Key(rd, watchImei));
    if (objDyn is! Map) return;
    final int st = int.tryParse('${objDyn['serverTime'] ?? '0'}') ?? 0;
    final int span = int.tryParse('${objDyn['timeSpan'] ?? '0'}') ?? 0;
    if (st != 0) {
      int diff = st - _now().millisecondsSinceEpoch;
      if (diff.abs() <= span) diff = 0;
      timeBase = diff;
    }
  }

  Future<Map<String, dynamic>> createQrCode() async {
    final dynamic res = _business(await _post(pCreateQr, _bodyWatchInfo()), watchImei);
    return res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};
  }

  Future<Map<String, dynamic>> qrCodeStatus(String qrUuid) async {
    final String body = _bodyParams(
      <String, String>{'uuid': qrUuid},
      watchImei,
      watchImei,
      withIdentity: false,
      withAppChannel: false,
    );
    final dynamic stDyn = _business(await _post(pQrStatus, body), watchImei);
    final Map<String, dynamic> st = stDyn is Map ? Map<String, dynamic>.from(stDyn) : <String, dynamic>{};
    final String ch = '${st['appChannel'] ?? ''}'.trim();
    if (ch.isNotEmpty) appChannel = ch;
    return st;
  }

  Future<Map<String, dynamic>> getToken(String qrUuid) async {
    final String body = _bodyParams(
      <String, String>{'uuid': qrUuid},
      watchImei,
      watchImei,
      withIdentity: false,
      withAppChannel: true,
    );
    final dynamic infoDyn = _business(await _post(pToken, body), watchImei);
    final Map<String, dynamic> info =
        infoDyn is Map ? Map<String, dynamic>.from(infoDyn) : <String, dynamic>{};
    void take(String key, void Function(String) assign) {
      final dynamic v = info[key];
      if (v != null && '$v'.isNotEmpty) assign('$v');
    }

    take('signToken', (String v) => _signToken = _SecretText(v));
    take('encryToken', (String v) => _encryToken = _SecretText(v));
    take('appChannel', (String v) => appChannel = v);
    take('identifier', (String v) => identifier = v);
    take('identifierType', (String v) => identifierType = v);
    take('objective', (String v) => objective = v);
    take('vehicleBrand', (String v) => vehicleBrand = v);
    take('appVersion', (String v) => appVersion = v);
    take('softType', (String v) => softType = v);
    take('terminalType', (String v) => terminalType = v);
    return info;
  }

  Future<dynamic> vehicleInfo() async {
    if (_encryToken == null || _encryToken!.isEmpty) throw WatchApiError('缺少手表会话令牌');
    final String response = await _post(pVehicle, _bodyLoginParams());
    return _business(response, _encryToken!.reveal(), allowList: true);
  }

  Future<dynamic> watchBlueInfo() async {
    if (_encryToken == null || _encryToken!.isEmpty) throw WatchApiError('缺少手表会话令牌');
    final String response = await _post(pBlue, _bodyLoginParams());
    return _business(response, _encryToken!.reveal(), allowList: true);
  }
}
