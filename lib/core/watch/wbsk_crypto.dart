// WBSK 全链路纯 Dart 实现：白盒块核心（ARM64 解释执行）+ 外层容器语义。
//
// 对拍目标：libwbsk_crypto_tool.so 的 6 个 JNI 导出
//   aesEncryptByteArr / aesDecryptByteArr
//   commonEncryptByteArr / commonDecryptByteArr
//   aesEncryptStringWithBase64 / aesDecryptStringWithBase64
//
// 路线说明：白盒块函数 0x1a00（加密，原地）与 0x5744（解密，x0 输入 / x1 输出）
// 是一整套平坦化查表网络，本实现不做数学还原，而是用 arm64_vm.dart 解释执行
// 从原生 .so 捕获的入口快照（assets/wbsk_templates.json）。
// 每个 16 字节块 = 一次 fork + 一次 VM 运行，结果与原生逐字节一致。
import 'dart:convert';
import 'dart:typed_data';

import 'arm64_vm.dart';
import 'wbsk_container.dart';

Uint8List _hexToBytes(String s) {
  if (s.length.isOdd) throw FormatException('odd hex length');
  final out = Uint8List(s.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(s.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// 单个入口快照：可重复 fork 执行同一白盒块函数。
class _BlockTemplate {
  final Arm64Vm vm;
  final int entry;
  final int inAddr;
  final int outAddr;
  final bool decrypting;

  _BlockTemplate(this.vm, this.entry, this.inAddr, this.outAddr, this.decrypting);

  Uint8List run(Uint8List block16) {
    if (block16.length != 16) {
      throw ArgumentError('block must be 16 bytes, got ${block16.length}');
    }
    final v = vm.fork();
    v.writeBytes(inAddr, block16);
    v.run(entry);
    return v.readBytes(outAddr, 16);
  }
}

class _KeyedCipher implements BlockCipher {
  final _BlockTemplate tpl;
  final bool encrypt;
  _KeyedCipher(this.tpl, this.encrypt);

  @override
  Uint8List encryptBlock(Uint8List block16) {
    if (!encrypt) throw StateError('this cipher only supports decryptBlock');
    return tpl.run(block16);
  }

  @override
  Uint8List decryptBlock(Uint8List block16) {
    if (encrypt) throw StateError('this cipher only supports encryptBlock');
    return tpl.run(block16);
  }
}

/// 与 libwbsk_crypto_tool.so 对拍的纯 Dart API。
///
/// 支持的密钥：wb_enc0 / wb_enc1（仅加密方向）与 wb_dec0 / wb_dec1（仅解密方向）。
/// 直接实现 [BlockCipher] 时固定使用主密钥对 wb_enc0 / wb_dec0。
class WbskCrypto implements BlockCipher {
  static const int base = 0x10000000;

  final Uint8List _padTable;
  final Map<String, _BlockTemplate> _encByKey = {};
  final Map<String, _BlockTemplate> _decByKey = {};
  _BlockTemplate? _defaultEnc;
  _BlockTemplate? _defaultDec;

  WbskCrypto._(this._padTable);

  /// 从资源加载：
  /// - [rom]：assets/wbsk_rom.bin
  /// - [irJson]：assets/wbsk_ir.json
  /// - [templatesJson]：assets/wbsk_templates.json
  factory WbskCrypto.fromAssets({
    required Uint8List rom,
    required String irJson,
    required String templatesJson,
  }) {
    final j = jsonDecode(templatesJson) as Map<String, dynamic>;
    if (j['format'] != 1) throw StateError('unsupported templates format');
    final crypto = WbskCrypto._(_hexToBytes(j['pad_table'] as String));
    final ir = Arm64Vm.parseIr(irJson);
    final templates = j['templates'] as Map<String, dynamic>;

    final built = <String, _BlockTemplate>{};
    templates.forEach((tag, raw) {
      final cap = raw as Map<String, dynamic>;
      final vm = Arm64Vm.compile(base: base, rom: rom, ir: ir);
      final regs = cap['regs'] as Map<String, dynamic>;
      final lo = cap['stack_lo'] as int;
      vm.writeBytes(lo, _hexToBytes(cap['stack'] as String));
      (cap['dumps'] as Map<String, dynamic>).forEach((name, d) {
        final hex = (d as Map<String, dynamic>)['hex'];
        if (hex == null) return;
        vm.writeBytes(d['addr'] as int, _hexToBytes(hex as String));
      });
      for (var i = 0; i <= 30; i++) {
        vm.x[i] = regs['x$i'] as int;
      }
      vm.sp = regs['sp'] as int;
      final entry = (regs['pc'] as int) - base;
      final decrypting = tag.startsWith('dec');
      final inAddr = regs['x0'] as int;
      // 加密块原地写回 x0；解密块写 x1（入口时 x1==x5==x23==0x30000120）。
      final outAddr = decrypting ? regs['x1'] as int : regs['x0'] as int;
      built[tag] = _BlockTemplate(vm, entry, inAddr, outAddr, decrypting);
    });

    final keys = j['keys'] as Map<String, dynamic>;
    keys.forEach((name, raw) {
      final kv = raw as Map<String, dynamic>;
      final tag = kv['template'] as String;
      final tpl = built[tag];
      if (tpl == null) throw StateError('missing template $tag for $name');
      final keyHex = (kv['key_hex'] as String).trim().toLowerCase();
      if (name.startsWith('wb_enc')) {
        crypto._encByKey[keyHex] = tpl;
      } else if (name.startsWith('wb_dec')) {
        crypto._decByKey[keyHex] = tpl;
      }
    });
    crypto._defaultEnc = built['enc0'];
    crypto._defaultDec = built['dec0'];
    return crypto;
  }

  // ---------------- 容器语义 ----------------

  Uint8List _pad(Uint8List data) {
    final padLen = kBlock - (data.length % kBlock); // 整块时补满 16
    final out = Uint8List(data.length + padLen)..setRange(0, data.length, data);
    out.fillRange(data.length, out.length, _padTable[padLen]);
    return out;
  }

  bool _isEncKey(String keyHex) =>
      _encByKey.containsKey(keyHex.trim().toLowerCase());
  bool _isDecKey(String keyHex) =>
      _decByKey.containsKey(keyHex.trim().toLowerCase());

  Uint8List? _encryptBytes(Uint8List data, String keyHex, Uint8List? iv) {
    final tpl = _encByKey[keyHex.trim().toLowerCase()];
    if (tpl == null) return null;
    if (iv != null && iv.length != kBlock) return null;
    final padded = _pad(data);
    final cipher = _KeyedCipher(tpl, true);
    if (iv == null) {
      // 无 IV → ECB（每块独立）。
      final out = Uint8List(padded.length);
      for (var o = 0; o < padded.length; o += kBlock) {
        final ct = cipher.encryptBlock(Uint8List.sublistView(padded, o, o + kBlock));
        out.setRange(o, o + kBlock, ct);
      }
      return out;
    }
    return cbcEncrypt(cipher, padded, iv);
  }

  Uint8List? _decryptBytes(Uint8List cipherText, String keyHex, Uint8List? iv) {
    final tpl = _decByKey[keyHex.trim().toLowerCase()];
    if (tpl == null) return null;
    if (iv != null && iv.length != kBlock) return null;
    if (cipherText.isEmpty) return Uint8List(0); // 原生空输入返回空数组
    if (cipherText.length % kBlock != 0) return null;
    final cipher = _KeyedCipher(tpl, false);
    final Uint8List raw;
    if (iv == null) {
      raw = Uint8List(cipherText.length);
      for (var o = 0; o < cipherText.length; o += kBlock) {
        final pt = cipher.decryptBlock(Uint8List.fromList(
            Uint8List.sublistView(cipherText, o, o + kBlock)));
        raw.setRange(o, o + kBlock, pt);
      }
    } else {
      raw = cbcDecrypt(cipher, cipherText, iv);
    }
    return trimPadded(raw);
  }

  // ---------------- 6 个 JNI 导出对应的 API ----------------

  /// `aesEncryptByteArr`：补位 → CBC（[iv] 非空）或 ECB（[iv] == null）。
  /// [iv] 长度非 16、密钥不受支持时返回 null（对齐原生）。
  Uint8List? aesEncryptByteArr(Uint8List data, String keyHex, Uint8List? iv) =>
      _encryptBytes(data, keyHex, iv);

  /// `aesDecryptByteArr`：CBC/ECB → 原生去填充规则。失败返回 null。
  Uint8List? aesDecryptByteArr(Uint8List data, String keyHex, Uint8List? iv) =>
      _decryptBytes(data, keyHex, iv);

  /// `commonEncryptByteArr`：与 aes 加密相同，但 [iv] == null 时返回 null。
  Uint8List? commonEncryptByteArr(Uint8List data, String keyHex, Uint8List? iv) {
    if (iv == null) return null;
    return _encryptBytes(data, keyHex, iv);
  }

  /// `commonDecryptByteArr`：与 aes 解密相同，但 [iv] == null 时返回 null。
  Uint8List? commonDecryptByteArr(Uint8List data, String keyHex, Uint8List? iv) {
    if (iv == null) return null;
    return _decryptBytes(data, keyHex, iv);
  }

  /// `aesEncryptStringWithBase64`：UTF-8 → 同 aesEncryptByteArr → 标准 Base64。
  /// iv 长度非法时抛 [ArgumentError]（原生此处会异常退出）；密钥不支持返回 null。
  String? aesEncryptStringWithBase64(String plaintext, String keyHex, Uint8List? iv) {
    if (iv != null && iv.length != kBlock) {
      throw ArgumentError('iv must be 16 bytes');
    }
    final ct = _encryptBytes(Uint8List.fromList(utf8.encode(plaintext)), keyHex, iv);
    if (ct == null) return null;
    return base64.encode(ct);
  }

  /// `aesDecryptStringWithBase64`：Base64 解码 → 同 aesDecryptByteArr →
  /// 取到第一个 0x00 为止 → 严格 UTF-8 解码。非法 Base64 / 密钥 / UTF-8 返回 null。
  String? aesDecryptStringWithBase64(String base64Text, String keyHex, Uint8List? iv) {
    if (iv != null && iv.length != kBlock) {
      throw ArgumentError('iv must be 16 bytes');
    }
    final Uint8List decoded;
    try {
      decoded = base64.decode(base64Text.trim());
    } on FormatException {
      return null;
    }
    final raw = _decryptBytes(decoded, keyHex, iv);
    if (raw == null) return null;
    var end = raw.length;
    for (var i = 0; i < raw.length; i++) {
      if (raw[i] == 0) {
        end = i;
        break;
      }
    }
    try {
      return utf8.decode(Uint8List.sublistView(raw, 0, end));
    } on FormatException {
      return null;
    }
  }

  // ---------------- BlockCipher（主密钥对 wb_enc0 / wb_dec0） ----------------

  /// 使用主密钥 wb_enc0 的单块加密。其它密钥请用 [aesEncryptByteArr]。
  @override
  Uint8List encryptBlock(Uint8List block16) {
    final tpl = _defaultEnc;
    if (tpl == null) throw StateError('no wb_enc0 template');
    return tpl.run(block16);
  }

  /// 使用主密钥 wb_dec0 的单块解密。
  @override
  Uint8List decryptBlock(Uint8List block16) {
    final tpl = _defaultDec;
    if (tpl == null) throw StateError('no wb_dec0 template');
    return tpl.run(block16);
  }

  /// 是否收录了某个密钥（wb_enc*/wb_dec*）。
  bool supportsKey(String keyHex) => _isEncKey(keyHex) || _isDecKey(keyHex);
}
