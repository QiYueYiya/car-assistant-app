// WBSK 外层容器（padding / CBC / 密钥脱壳）的纯 Dart 实现。
// 只依赖 dart:typed_data，可直接用在 Flutter 或 Dart VM。
// 白盒块核心由 lib/wbsk_crypto.dart（VM 解释执行路线）实现 BlockCipher。
import 'dart:typed_data';

const int kBlock = 16;

/// 从 .so 里就地取白盒表（文件偏移已在逆向中确认）。
class WbskTables {
  final Uint8List so;
  WbskTables(this.so);

  static const int offPad = 0xb250; // 256 B，padding 字节表
  static const int offT0 = 0xb350; // 64 KiB
  static const int offT1 = 0x1b350;
  static const int offT2 = 0x2b350;
  static const int offT3 = 0x3b350;
  static const int offT4 = 0x4b350;
  static const int offT5 = 0x5c350;
  static const int offE = 0x6c350; // 256 x u32
  static const int offF = 0x6c750;
  static const int offG = 0x6cb50;
  static const int offH = 0x6cf50;
  static const int offA = 0x5b350;
  static const int offB = 0x5b750;
  static const int offC = 0x5bb50;
  static const int offD = 0x5bf50;

  late final ByteData _bd = ByteData.sublistView(so);

  int padByte(int padLen) => so[offPad + padLen];
  int big(int base, int hi, int lo) => so[base + (hi << 8) + lo];
  int small(int base, int idx) => _bd.getUint32(base + idx * 4, Endian.little);
}

/// 把 180 字节的 wb_enc0/wb_dec0/... 还原成 176 字节白盒轮密钥材料。
/// raw[i] = blob[i+4] ^ blob[(i+4) % 3]
Uint8List unmaskKey(String hex) {
  final h = hex.trim();
  if (h.length.isOdd) throw ArgumentError('key hex length');
  final b = Uint8List(h.length ~/ 2);
  for (var i = 0; i < b.length; i++) {
    b[i] = int.parse(h.substring(i * 2, i * 2 + 2), radix: 16);
  }
  if (b.length != 180) throw ArgumentError('expect 180-byte wb key, got ${b.length}');
  final raw = Uint8List(b.length - 4);
  for (var i = 0; i < raw.length; i++) {
    raw[i] = b[i + 4] ^ b[(i + 4) % 3];
  }
  return raw;
}

/// 明文 → 补位后的整块明文。padLen = 16 - len % 16（已是整块时补满 16）。
/// 补的每个字节都是 padTable[padLen]（不是 PKCS#7 的 padLen 本身）。
Uint8List padPlain(Uint8List data, WbskTables tables) {
  final rem = data.length % kBlock;
  final padLen = kBlock - rem; // rem==0 -> 16
  final out = Uint8List(data.length + padLen)..setRange(0, data.length, data);
  final v = tables.padByte(padLen);
  out.fillRange(data.length, out.length, v);
  return out;
}

/// 解密后去掉填充（仅用于 `.so` 原生输出的原始填充明文，不含任何外部预/后映射）。
///
/// 原生 0x10dc 后处理规则：取末字节 p，若 1 <= p <= n 则截掉末尾 p 字节
/// （p == n 时长度可为 0）；否则**原样返回全部字节**（不报错、也不验证
/// 被截掉的字节内容）。注意上限是 n 而不是块长 16：实测 48B 输出末字节 27
/// 时原生返回前 21B；随机 16B 输出的去填充长度 0..16 均会出现。
Uint8List trimPadded(Uint8List decodedPadded) {
  final n = decodedPadded.length;
  if (n == 0) return decodedPadded;
  final p = decodedPadded[n - 1];
  if (p >= 1 && p <= n) {
    return Uint8List.sublistView(decodedPadded, 0, n - p);
  }
  return decodedPadded;
}

/// 白盒块密码本体的接口（单块 16 字节）。
abstract class BlockCipher {
  Uint8List encryptBlock(Uint8List block16);
  Uint8List decryptBlock(Uint8List block16);
}

/// CBC 加密（对应 0x1a00 循环）：C_i = E(P_i ^ C_{i-1})，C_{-1} = iv。
Uint8List cbcEncrypt(BlockCipher c, Uint8List padded, Uint8List iv) {
  if (padded.length % kBlock != 0) throw ArgumentError('padded not aligned');
  if (iv.length != kBlock) throw ArgumentError('iv must be 16 bytes');
  final out = Uint8List(padded.length);
  var prev = iv;
  final blk = Uint8List(kBlock);
  for (var o = 0; o < padded.length; o += kBlock) {
    for (var i = 0; i < kBlock; i++) {
      blk[i] = padded[o + i] ^ prev[i];
    }
    final ct = c.encryptBlock(blk);
    if (ct.length != kBlock) throw StateError('encryptBlock must return 16 bytes');
    out.setRange(o, o + kBlock, ct);
    prev = Uint8List.fromList(ct);
  }
  return out;
}

/// CBC 解密（对应 0x5744 循环）：P_i = D(C_i) ^ C_{i-1}。返回的仍是带填充的明文。
Uint8List cbcDecrypt(BlockCipher c, Uint8List cipherText, Uint8List iv) {
  if (cipherText.length % kBlock != 0) throw ArgumentError('cipher not aligned');
  if (iv.length != kBlock) throw ArgumentError('iv must be 16 bytes');
  final out = Uint8List(cipherText.length);
  var prev = iv;
  for (var o = 0; o < cipherText.length; o += kBlock) {
    final cur = Uint8List.sublistView(cipherText, o, o + kBlock);
    final pt = c.decryptBlock(Uint8List.fromList(cur));
    for (var i = 0; i < kBlock; i++) {
      out[o + i] = pt[i] ^ prev[i];
    }
    prev = cur;
  }
  return out;
}
