// ignore_for_file: constant_identifier_names, unused_field
// AArch64 解释器：只实现 libwbsk_crypto_tool.so 的块加解密函数
// (0x1a00..0x9440) 实际用到的指令子集。纯 Dart，无 FFI。
//
// 指令清单来自 wbsk-analysis/build_ir.py 对 objdump 文本的翻译
// (assets/wbsk_ir.json)；ROM 镜像是从 unicorn 内存中导出的已重定位镜像
// (assets/wbsk_rom.bin, 0x10000000..+0x7e000)。
import 'dart:convert';
import 'dart:typed_data';

class Arm64Vm {
  static const int MASK64 = 0xFFFFFFFFFFFFFFFF;

  final int base;
  final Map<int, List<dynamic>> ir;
  final Map<int, Uint8List> _pages = {};
  /// 由父实例共享的写时复制页；首次写入前不复制字节。
  final Set<int> _sharedPages = <int>{};

  final List<int> x = List<int>.filled(32, 0); // 31 = 保留(SP 单独存)
  int sp = 0;
  int pc = 0; // 相对 base 的偏移
  final List<int> vlo = List<int>.filled(32, 0);
  final List<int> vhi = List<int>.filled(32, 0);
  int fN = 0, fZ = 0, fC = 0, fV = 0;
  int steps = 0;
  /// 可选：每步执行前记录 [pc, x0..x30, sp]，用于与 native 对拍。
  List<List<int>>? trace;

  Arm64Vm({required this.base, required Uint8List rom, required String irJson})
      : ir = parseIr(irJson) {
    _loadRom(rom);
  }

  /// 用已解析好的 IR 构造（多个模板/实例共享同一份只读 IR，避免重复解析 JSON）。
  Arm64Vm.compile({required this.base, required Uint8List rom, required this.ir}) {
    _loadRom(rom);
  }

  static Map<int, List<dynamic>> parseIr(String irJson) {
    final out = <int, List<dynamic>>{};
    final m = jsonDecode(irJson) as Map<String, dynamic>;
    (m['ins'] as Map<String, dynamic>).forEach((k, v) {
      out[int.parse(k)] = v as List<dynamic>;
    });
    return out;
  }

  /// 以当前实例为模板复制一份独立执行上下文（页、寄存器、SP、标志）。
  /// 用于按块反复调用同一入口快照；IR 只读共享。调用前后模板本身不被修改。
  Arm64Vm fork() {
    final c = Arm64Vm.compile(base: base, rom: Uint8List(0), ir: ir);
    // 共享页表引用，写入时由 _pgrw 按页复制（COW），避免每 16 字节块复制整份 ROM。
    c._pages.addAll(_pages);
    c._sharedPages.addAll(_pages.keys);
    c.x.setAll(0, x);
    c.vlo.setAll(0, vlo);
    c.vhi.setAll(0, vhi);
    c.sp = sp;
    c.pc = pc;
    c.fN = fN;
    c.fZ = fZ;
    c.fC = fC;
    c.fV = fV;
    c.steps = 0;
    return c;
  }

  void writeBytes(int addr, List<int> data) {
    for (var i = 0; i < data.length; i++) {
      w8(addr + i, data[i]);
    }
  }

  Uint8List readBytes(int addr, int len) {
    final out = Uint8List(len);
    for (var i = 0; i < len; i++) {
      out[i] = r8(addr + i);
    }
    return out;
  }

  void _loadRom(Uint8List rom) {
    for (var off = 0; off < rom.length; off += 4096) {
      final page = Uint8List(4096);
      final n = (rom.length - off) < 4096 ? (rom.length - off) : 4096;
      page.setRange(0, n, rom, off);
      _pages[(base + off) >> 12] = page;
    }
  }

  // ---------- memory ----------
  Uint8List _pg(int addr) {
    final p = _pages[addr >> 12];
    if (p == null) {
      throw StateError('unmapped read 0x${addr.toRadixString(16)} at pc=0x${pc.toRadixString(16)}');
    }
    return p;
  }

  Uint8List _pgrw(int addr) {
    final idx = addr >> 12;
    var p = _pages[idx];
    if (p == null) {
      p = Uint8List(4096);
      _pages[idx] = p;
      return p;
    }
    if (_sharedPages.remove(idx)) {
      p = Uint8List.fromList(p);
      _pages[idx] = p;
    }
    return p;
  }

  int r8(int a) => _pg(a)[a & 0xfff];
  int r16(int a) => r8(a) | (r8(a + 1) << 8);
  int r32(int a) {
    final p = _pg(a);
    final o = a & 0xfff;
    if (o <= 0xffc) {
      return p[o] | (p[o + 1] << 8) | (p[o + 2] << 16) | (p[o + 3] << 24);
    }
    return r8(a) | (r8(a + 1) << 8) | (r8(a + 2) << 16) | (r8(a + 3) << 24);
  }

  int r64(int a) => r32(a) | (r32(a + 4) << 32);

  void w8(int a, int v) {
    _pgrw(a)[a & 0xfff] = v & 0xff;
  }

  void w16(int a, int v) {
    w8(a, v);
    w8(a + 1, v >> 8);
  }

  void w32(int a, int v) {
    final p = _pgrw(a);
    final o = a & 0xfff;
    if (o <= 0xffc) {
      p[o] = v & 0xff;
      p[o + 1] = (v >> 8) & 0xff;
      p[o + 2] = (v >> 16) & 0xff;
      p[o + 3] = (v >> 24) & 0xff;
    } else {
      w8(a, v);
      w8(a + 1, v >> 8);
      w8(a + 2, v >> 16);
      w8(a + 3, v >> 24);
    }
  }

  void w64(int a, int v) {
    w32(a, v & 0xffffffff);
    w32(a + 4, (v >>> 32) & 0xffffffff);
  }

  // ---------- registers ----------
  int rx(int r) => r <= 30 ? x[r] : (r == 32 ? sp : 0);
  void wx(int r, int v) {
    v &= MASK64;
    if (r <= 30) {
      x[r] = v;
    } else if (r == 32) {
      sp = v;
    }
  }

  int rw(int r) => rx(r) & 0xffffffff;
  void ww(int r, int v) => wx(r, v & 0xffffffff);

  static int s32(int v) {
    v &= 0xffffffff;
    return (v & 0x80000000) != 0 ? v - 0x100000000 : v;
  }

  static int s16(int v) {
    v &= 0xffff;
    return (v & 0x8000) != 0 ? v - 0x10000 : v;
  }

  void setV(int n, int lo, [int hi = 0]) {
    vlo[n] = lo & MASK64;
    vhi[n] = hi & MASK64;
  }

  int _ea(int b, int kind, int ix, int sh) {
    final a = rx(b);
    switch (kind) {
      case 0: // imm
        return a + ix;
      case 1: // x reg
        return a + rx(ix);
      case 2: // sxtw
        return a + (s32(rw(ix)) << sh);
      case 3: // uxtw
        return a + ((rw(ix) << sh) & 0xffffffffffffffff);
      default:
        throw StateError('bad ea kind $kind');
    }
  }

  void _cmp32(int ua, int ub) {
    ua &= 0xffffffff;
    ub &= 0xffffffff;
    final res = (ua - ub) & 0xffffffff;
    fN = (res >>> 31) & 1;
    fZ = res == 0 ? 1 : 0;
    fC = (ua >>> 0) >= (ub >>> 0) ? 1 : 0;
    fV = (((ua ^ ub) & (ua ^ res)) >>> 31) & 1;
  }

  bool _cond(int c) {
    switch (c) {
      case 0: return fZ == 1;
      case 1: return fZ == 0;
      case 2: return fC == 1;
      case 3: return fC == 0;
      case 4: return fN == 1;
      case 5: return fN == 0;
      case 8: return fC == 1 && fZ == 0;
      case 9: return !(fC == 1 && fZ == 0);
      case 10: return fN == fV;
      case 11: return fN != fV;
      case 12: return fZ == 1 || fN != fV;
      case 13: return fZ == 0 && fN == fV;
      default: throw StateError('cond $c');
    }
  }

  static const _kImm = 0, _kReg = 1, _kSxtw = 2, _kUxtw = 3;

  /// 从 entryPc 开始执行，直到 RET。返回 x0。
  int run(int entryPc, {int maxSteps = 20000000}) {
    pc = entryPc;
    while (true) {
      if (++steps > maxSteps) {
        throw StateError('step limit at pc=0x${pc.toRadixString(16)}');
      }
      trace?.add([pc, ...x.sublist(0, 31), sp]);
      final ins = ir[pc];
      if (ins == null) throw StateError('no ir at pc=0x${pc.toRadixString(16)}');
      final op = ins[0] as String;
      final npc = pc + 4;
      switch (op) {
        case 'ADD64I':
          wx(ins[1] as int, rx(ins[2] as int) + (ins[3] as int));
          break;
        case 'ADD32I':
          ww(ins[1] as int, rw(ins[2] as int) + (ins[3] as int));
          break;
        case 'ADD64R':
          wx(ins[1] as int, rx(ins[2] as int) + rx(ins[3] as int));
          break;
        case 'ADD32R':
          ww(ins[1] as int, rw(ins[2] as int) + rw(ins[3] as int));
          break;
        case 'ADD32S':
          ww(ins[1] as int, rw(ins[2] as int) + (rw(ins[3] as int) << (ins[4] as int)));
          break;
        case 'ADD64E':
          {
            final rd = ins[1] as int, rn = ins[2] as int, rm = ins[3] as int;
            final e = ins[4] as String, sh = ins[5] as int;
            int v;
            switch (e) {
              case 'sxth':
                v = s16(rw(rm));
                break;
              case 'sxtb':
                v = (rw(rm) & 0xff);
                if (v & 0x80 != 0) v -= 0x100;
                break;
              case 'uxtb':
                v = rw(rm) & 0xff;
                break;
              case 'uxtw':
                v = rw(rm);
                break;
              case 'sxtw':
                v = s32(rw(rm));
                break;
              default:
                throw StateError('ext $e');
            }
            wx(rd, rx(rn) + (v << sh));
          }
          break;
        case 'ADRX':
          wx(ins[1] as int, base + (ins[2] as int));
          break;
        case 'ASR32I':
          ww(ins[1] as int, s32(rw(ins[2] as int)) >> (ins[3] as int));
          break;
        case 'B':
          pc = ins[1] as int;
          continue;
        case 'BCOND':
          if (_cond(ins[1] as int)) {
            pc = ins[2] as int;
            continue;
          }
          break;
        case 'BR':
          pc = rx(ins[1] as int) - base;
          continue;
        case 'RET':
          return x[0];
        case 'CMP32I':
          _cmp32(rw(ins[1] as int), ins[2] as int);
          break;
        case 'CMP32R':
          _cmp32(rw(ins[1] as int), rw(ins[2] as int));
          break;
        case 'CSEL32':
          ww(ins[1] as int, _cond(ins[4] as int) ? rw(ins[2] as int) : rw(ins[3] as int));
          break;
        case 'FMOV_DX':
          setV(ins[1] as int, rx(ins[2] as int));
          break;
        case 'FMOV_XD':
          wx(ins[1] as int, vlo[ins[2] as int]);
          break;
        case 'FMOV_SS':
          setV(ins[1] as int, vlo[ins[2] as int] & 0xffffffff);
          break;
        case 'FMOV_SW':
          setV(ins[1] as int, rw(ins[2] as int) & 0xffffffff);
          break;
        case 'FMOV_WS':
          ww(ins[1] as int, vlo[ins[2] as int] & 0xffffffff);
          break;
        case 'LDP_D':
          {
            final a = rx(ins[3] as int) + (ins[4] as int);
            final v1 = r64(a), v2 = r64(a + 8);
            setV(ins[1] as int, v1);
            setV(ins[2] as int, v2);
          }
          break;
        case 'LDP_X':
          {
            final a = rx(ins[3] as int) + (ins[4] as int);
            final v1 = r64(a), v2 = r64(a + 8);
            wx(ins[1] as int, v1);
            wx(ins[2] as int, v2);
          }
          break;
        case 'STP_D':
          {
            final a = rx(ins[3] as int) + (ins[4] as int);
            w64(a, vlo[ins[1] as int]);
            w64(a + 8, vlo[ins[2] as int]);
          }
          break;
        case 'STP_X':
          {
            final a = rx(ins[3] as int) + (ins[4] as int);
            w64(a, rx(ins[1] as int));
            w64(a + 8, rx(ins[2] as int));
          }
          break;
        case 'LDR_VB':
          setV(ins[1] as int, r8(_ea(ins[2] as int, ins[3] as int, ins[4] as int, ins[5] as int)));
          break;
        case 'LDR_VS':
          setV(ins[1] as int, r32(_ea(ins[2] as int, ins[3] as int, ins[4] as int, ins[5] as int)));
          break;
        case 'LDR_W':
          ww(ins[1] as int, r32(_ea(ins[2] as int, ins[3] as int, ins[4] as int, ins[5] as int)));
          break;
        case 'LDR_X':
          wx(ins[1] as int, r64(_ea(ins[2] as int, ins[3] as int, ins[4] as int, ins[5] as int)));
          break;
        case 'STR_VS':
          w32(_ea(ins[2] as int, ins[3] as int, ins[4] as int, ins[5] as int), vlo[ins[1] as int] & 0xffffffff);
          break;
        case 'STR_W':
          w32(_ea(ins[2] as int, ins[3] as int, ins[4] as int, ins[5] as int), rw(ins[1] as int));
          break;
        case 'STR_X':
          w64(_ea(ins[2] as int, ins[3] as int, ins[4] as int, ins[5] as int), rx(ins[1] as int));
          break;
        case 'LDRB':
          ww(ins[1] as int, r8(_ea(ins[2] as int, ins[3] as int, ins[4] as int, ins[5] as int)));
          break;
        case 'STRB':
          w8(_ea(ins[2] as int, ins[3] as int, ins[4] as int, ins[5] as int), rw(ins[1] as int) & 0xff);
          break;
        case 'LDRH':
          ww(ins[1] as int, r16(_ea(ins[2] as int, ins[3] as int, ins[4] as int, ins[5] as int)));
          break;
        case 'LSL32I':
          ww(ins[1] as int, rw(ins[2] as int) << (ins[3] as int));
          break;
        case 'LSR32I':
          ww(ins[1] as int, rw(ins[2] as int) >>> (ins[3] as int));
          break;
        case 'MOV32I':
          ww(ins[1] as int, ins[2] as int);
          break;
        case 'MOV32R':
          ww(ins[1] as int, rw(ins[2] as int));
          break;
        case 'MOV64R':
          wx(ins[1] as int, rx(ins[2] as int));
          break;
        case 'MSUB32':
          ww(ins[1] as int, rw(ins[4] as int) - rw(ins[2] as int) * rw(ins[3] as int));
          break;
        case 'MUL32':
          ww(ins[1] as int, rw(ins[2] as int) * rw(ins[3] as int));
          break;
        case 'VSHL':
          {
            final d = ins[1] as int, s = ins[2] as int, sh = ins[3] as int;
            final l0 = vlo[s] & 0xffffffff, l1 = (vlo[s] >>> 32) & 0xffffffff;
            final r0 = (l0 << sh) & 0xffffffff, r1 = (l1 << sh) & 0xffffffff;
            setV(d, r0 | (r1 << 32));
          }
          break;
        case 'VUSHR':
          {
            final d = ins[1] as int, s = ins[2] as int, sh = ins[3] as int;
            final l0 = vlo[s] & 0xffffffff, l1 = (vlo[s] >>> 32) & 0xffffffff;
            final r0 = l0 >>> sh, r1 = l1 >>> sh;
            setV(d, r0 | (r1 << 32));
          }
          break;
        case 'VSSHR':
          {
            final d = ins[1] as int, s = ins[2] as int, sh = ins[3] as int;
            final l0 = s32(vlo[s]), l1 = s32(vlo[s] >>> 32);
            final r0 = (l0 >> sh) & 0xffffffff, r1 = (l1 >> sh) & 0xffffffff;
            setV(d, r0 | (r1 << 32));
          }
          break;
        case 'SUB64I':
          wx(ins[1] as int, rx(ins[2] as int) - (ins[3] as int));
          break;
        case 'SUB32I':
          ww(ins[1] as int, rw(ins[2] as int) - (ins[3] as int));
          break;
        case 'SUB64R':
          wx(ins[1] as int, rx(ins[2] as int) - rx(ins[3] as int));
          break;
        case 'SUB32R':
          ww(ins[1] as int, rw(ins[2] as int) - rw(ins[3] as int));
          break;
        case 'SUB32S':
          {
            final rd = ins[1] as int, rn = ins[2] as int, rm = ins[3] as int;
            final e = ins[4] as String, sh = ins[5] as int;
            final m = e == 'lsl' ? (rw(rm) << sh) : (rw(rm) >>> sh);
            ww(rd, rw(rn) - m);
          }
          break;
        case 'UBFX':
          {
            final rd = ins[1] as int, rn = ins[2] as int, lsb = ins[3] as int, width = ins[4] as int;
            final v = (rx(rn) >>> lsb) & ((1 << width) - 1);
            if (ins[5] == 1) {
              ww(rd, v);
            } else {
              wx(rd, v);
            }
          }
          break;
        case 'UBFIZ':
          {
            final rd = ins[1] as int, rn = ins[2] as int, lsb = ins[3] as int, width = ins[4] as int;
            ww(rd, (rw(rn) & ((1 << width) - 1)) << lsb);
          }
          break;
        case 'UMOV':
          ww(ins[1] as int, vlo[ins[2] as int] & 0xff);
          break;
        case 'UXTB':
          ww(ins[1] as int, rw(ins[2] as int) & 0xff);
          break;
        default:
          throw StateError('unhandled op $op at pc=0x${pc.toRadixString(16)}');
      }
      pc = npc;
    }
  }
}
