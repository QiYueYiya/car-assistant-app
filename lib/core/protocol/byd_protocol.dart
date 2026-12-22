import 'dart:convert';
import 'dart:typed_data';

/// 固件协议版本（见开发指南 4.5）。
const int kBydProtocolVersion = 1;

/// 帧类型。
class BydFrameType {
  static const int request = 1;
  static const int response = 2;
  static const int event = 3;
}

/// 帧标志位。
class BydFrameFlag {
  static const int first = 1;
  static const int last = 2;
}

/// 状态码（见开发指南 4.4）。
class BydStatusCode {
  static const int ok = 0;
  static const int invalidArg = 1;
  static const int unauthorized = 2;
  static const int notReady = 3;
  static const int busy = 4;
  static const int unsupported = 5;
  static const int notFound = 6;
  static const int storageError = 7;
  static const int internal = 8;
}

/// 固件操作码（见开发指南 4.6–4.12）。
class BydOp {
  static const int systemHello = 0x0101;
  static const int systemInfo = 0x0102;
  static const int systemStatus = 0x0103;
  static const int systemReboot = 0x0104;
  static const int systemFactoryReset = 0x0105;

  static const int controlUnlock = 0x0201;
  static const int controlLock = 0x0202;
  static const int controlAc = 0x0203;
  static const int controlPowerOff = 0x0204;
  static const int controlCloseWindows = 0x0205;
  static const int controlCancel = 0x0206;
  static const int controlLockState = 0x0207;
  static const int controlGetResult = 0x0208;
  static const int controlOpenTrunk = 0x0209;
  static const int controlSetStay = 0x020A;

  static const int keySetLegacy = 0x0302;
  static const int keySetDk = 0x0303;
  static const int keySetFamily = 0x0304;
  static const int keyClear = 0x0305;

  static const int bleGetStatus = 0x0401;
  static const int blePairStart = 0x0402;
  static const int blePairStop = 0x0403;

  static const int autoGetConfig = 0x0501;
  static const int autoSetConfig = 0x0502;
  static const int autoReset = 0x0503;
  static const int autoGetStatus = 0x0504;

  static const int logSetLevel = 0x0601;
  static const int logStream = 0x0602;

  static const int otaInfo = 0x0701;
  static const int otaStart = 0x0702;
  static const int otaFinish = 0x0703;
  static const int otaAbort = 0x0704;
  static const int otaApply = 0x0705;

  static const int evtControlResult = 0x8001;
  static const int evtControlLockState = 0x8002;
  static const int evtPhone = 0x8003;
  static const int evtAuto = 0x8004;
  static const int evtLog = 0x8005;

  // 0x8102 started；APP 收到后才能发送 OTA_DATA 分片。
  static const int evtOtaStarted = 0x8102;
  static const int evtOtaProgress = 0x8103;
  static const int evtOtaDone = 0x8104;
  static const int evtOtaError = 0x8105;
  static const int evtOtaAborted = 0x8106;
}

/// CRC16/CCITT-FALSE 查表（多项式 0x1021，初值 0xFFFF）。
final Uint16List _crcTable = _buildCrcTable();

Uint16List _buildCrcTable() {
  final Uint16List table = Uint16List(256);
  for (int i = 0; i < 256; i++) {
    int crc = i << 8;
    for (int bit = 0; bit < 8; bit++) {
      crc = (crc & 0x8000) != 0 ? ((crc << 1) ^ 0x1021) & 0xFFFF : (crc << 1) & 0xFFFF;
    }
    table[i] = crc;
  }
  return table;
}

int _crc16Update(int crc, Uint8List data, int start, int end) {
  int c = crc;
  for (int i = start; i < end; i++) {
    c = ((c << 8) & 0xFFFF) ^ _crcTable[((c >> 8) ^ data[i]) & 0xFF];
  }
  return c;
}

/// CRC16/CCITT-FALSE（多项式 0x1021，初值 0xFFFF）。
int crc16CcittFalse(List<int> data) {
  final Uint8List bytes = data is Uint8List ? data : Uint8List.fromList(data);
  return _crc16Update(0xFFFF, bytes, 0, bytes.length);
}

/// 协议帧：10 字节头 + 负载 + 2 字节 CRC。
class BydFrame {
  const BydFrame({
    required this.type,
    required this.flags,
    required this.status,
    required this.seq,
    required this.opcode,
    required this.payload,
  });

  final int type;
  final int flags;
  final int status;
  final int seq;
  final int opcode;
  final List<int> payload;

  bool get isFirst => flags & BydFrameFlag.first != 0;
  bool get isLast => flags & BydFrameFlag.last != 0;

  /// 编码单帧：预分配输出缓冲一次写入。
  static Uint8List encode({
    required int type,
    required int flags,
    int status = 0,
    required int seq,
    required int opcode,
    required List<int> payload,
  }) {
    final int total = 12 + payload.length;
    final Uint8List out = Uint8List(total);
    out[0] = kBydProtocolVersion;
    out[1] = type;
    out[2] = flags;
    out[3] = status;
    out[4] = seq & 0xFF;
    out[5] = (seq >> 8) & 0xFF;
    out[6] = opcode & 0xFF;
    out[7] = (opcode >> 8) & 0xFF;
    out[8] = payload.length & 0xFF;
    out[9] = (payload.length >> 8) & 0xFF;
    out.setRange(10, 10 + payload.length, payload);
    final int crc = _crc16Update(0xFFFF, out, 0, 10 + payload.length);
    out[10 + payload.length] = crc & 0xFF;
    out[11 + payload.length] = (crc >> 8) & 0xFF;
    return out;
  }

  /// 解码单帧；版本不匹配、长度不足、CRC 错误返回 null。
  static BydFrame? decode(List<int> raw) {
    final Uint8List bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
    if (bytes.length < 12 || bytes[0] != kBydProtocolVersion) return null;
    final int payloadLen = bytes[8] | (bytes[9] << 8);
    if (bytes.length != 10 + payloadLen + 2) return null;
    final int crc = bytes[10 + payloadLen] | (bytes[11 + payloadLen] << 8);
    if (crc != _crc16Update(0xFFFF, bytes, 0, 10 + payloadLen)) return null;
    return BydFrame(
      type: bytes[1],
      flags: bytes[2],
      status: bytes[3],
      seq: bytes[4] | (bytes[5] << 8),
      opcode: bytes[6] | (bytes[7] << 8),
      payload: Uint8List.sublistView(bytes, 10, 10 + payloadLen),
    );
  }
}

/// 将消息按 [maxPayload] 分片为若干帧字节（FIRST/LAST 正确置位）。
List<Uint8List> encodeMessage({
  required int type,
  required int seq,
  required int opcode,
  required List<int> payload,
  required int maxPayload,
  int status = 0,
}) {
  final int limit = maxPayload < 1 ? 1 : maxPayload;
  final List<Uint8List> frames = <Uint8List>[];
  if (payload.isEmpty) {
    frames.add(BydFrame.encode(
      type: type,
      flags: BydFrameFlag.first | BydFrameFlag.last,
      status: status,
      seq: seq,
      opcode: opcode,
      payload: const <int>[],
    ));
    return frames;
  }
  for (int offset = 0; offset < payload.length; offset += limit) {
    final int end = (offset + limit).clamp(0, payload.length);
    final bool first = offset == 0;
    final bool last = end >= payload.length;
    final int flags = (first ? BydFrameFlag.first : 0) | (last ? BydFrameFlag.last : 0);
    frames.add(BydFrame.encode(
      type: type,
      flags: flags,
      status: status,
      seq: seq,
      opcode: opcode,
      payload: payload is Uint8List
          ? Uint8List.sublistView(payload, offset, end)
          : payload.sublist(offset, end),
    ));
  }
  return frames;
}

/// OTA_DATA 分片帧：offset u32 + len u16 + data + crc16。
Uint8List encodeOtaDataFrame(int offset, List<int> data) {
  final int total = 4 + 2 + data.length + 2;
  final Uint8List out = Uint8List(total);
  out[0] = offset & 0xFF;
  out[1] = (offset >> 8) & 0xFF;
  out[2] = (offset >> 16) & 0xFF;
  out[3] = (offset >> 24) & 0xFF;
  out[4] = data.length & 0xFF;
  out[5] = (data.length >> 8) & 0xFF;
  out.setRange(6, 6 + data.length, data);
  final int crc = _crc16Update(0xFFFF, out, 0, 6 + data.length);
  out[6 + data.length] = crc & 0xFF;
  out[7 + data.length] = (crc >> 8) & 0xFF;
  return out;
}

/// TLV 写入器。
class TlvWriter {
  final BytesBuilder _builder = BytesBuilder();

  void u8(int tag, int value) => _field(tag, <int>[value & 0xFF]);

  void boolean(int tag, bool value) => _field(tag, <int>[value ? 1 : 0]);

  void u16(int tag, int value) => _field(tag, <int>[value & 0xFF, (value >> 8) & 0xFF]);

  void u32(int tag, int value) => _field(tag, <int>[
        value & 0xFF,
        (value >> 8) & 0xFF,
        (value >> 16) & 0xFF,
        (value >> 24) & 0xFF,
      ]);

  void i8(int tag, int value) => _field(tag, <int>[value & 0xFF]);

  void i32(int tag, int value) {
    final ByteData data = ByteData(4)..setInt32(0, value, Endian.little);
    _field(tag, data.buffer.asUint8List());
  }

  void string(int tag, String value) => _field(tag, utf8.encode(value));

  void bytes(int tag, List<int> value) => _field(tag, value);

  void _field(int tag, List<int> value) {
    _builder.addByte(tag & 0xFF);
    _builder.add(<int>[value.length & 0xFF, (value.length >> 8) & 0xFF]);
    _builder.add(value);
  }

  Uint8List toBytes() => _builder.toBytes();
}

/// TLV 读取器；解析失败返回 null。字段以偏移视图引用原始字节，避免逐字段复制。
class TlvReader {
  TlvReader._(this._data, this._fields);

  final Uint8List _data;
  final Map<int, (int, int)> _fields;

  static TlvReader? parse(List<int> data) {
    final Uint8List bytes = data is Uint8List ? data : Uint8List.fromList(data);
    final Map<int, (int, int)> fields = <int, (int, int)>{};
    int offset = 0;
    while (offset < bytes.length) {
      if (offset + 3 > bytes.length) return null;
      final int tag = bytes[offset];
      final int len = bytes[offset + 1] | (bytes[offset + 2] << 8);
      offset += 3;
      if (offset + len > bytes.length) return null;
      if (fields.containsKey(tag)) return null; // 重复 tag 视为非法报文
      fields[tag] = (offset, len);
      offset += len;
    }
    return TlvReader._(bytes, fields);
  }

  static final TlvReader empty = TlvReader._(Uint8List(0), <int, (int, int)>{});

  bool contains(int tag) => _fields.containsKey(tag);

  List<int>? bytes(int tag) {
    final (int, int)? span = _fields[tag];
    if (span == null) return null;
    return Uint8List.sublistView(_data, span.$1, span.$1 + span.$2);
  }

  int? u8(int tag) {
    final (int, int)? span = _fields[tag];
    if (span == null || span.$2 != 1) return null;
    return _data[span.$1];
  }

  bool? boolean(int tag) {
    final int? v = u8(tag);
    if (v == null) return null;
    return v != 0;
  }

  int? u16(int tag) {
    final (int, int)? span = _fields[tag];
    if (span == null || span.$2 != 2) return null;
    return _data[span.$1] | (_data[span.$1 + 1] << 8);
  }

  int? u32(int tag) {
    final (int, int)? span = _fields[tag];
    if (span == null || span.$2 != 4) return null;
    final int o = span.$1;
    return (_data[o] | (_data[o + 1] << 8) | (_data[o + 2] << 16) | (_data[o + 3] << 24)) & 0xFFFFFFFF;
  }

  int? i8(int tag) {
    final int? v = u8(tag);
    if (v == null) return null;
    return v >= 0x80 ? v - 0x100 : v;
  }

  int? i32(int tag) {
    final (int, int)? span = _fields[tag];
    if (span == null || span.$2 != 4) return null;
    return ByteData.sublistView(_data, span.$1, span.$1 + 4).getInt32(0, Endian.little);
  }

  String? string(int tag) {
    final (int, int)? span = _fields[tag];
    if (span == null) return null;
    return utf8.decode(Uint8List.sublistView(_data, span.$1, span.$1 + span.$2), allowMalformed: true);
  }
}

/// 请求响应。
class BydReply {
  const BydReply({required this.status, required this.tlv, required this.opcode});

  final int status;
  final TlvReader tlv;
  final int opcode;

  bool get ok => status == BydStatusCode.ok;

  String get reason => tlv.string(0xFE) ?? '';

  /// 统一错误原因：优先 reason，否则 `status=N`。
  String get errorText {
    if (reason.isNotEmpty) return reason;
    return status == BydStatusCode.ok ? '' : 'status=$status';
  }
}
