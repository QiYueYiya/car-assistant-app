import 'dart:async';
import 'dart:isolate';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';

import '../ble/ble_transport.dart';
import '../protocol/byd_models.dart';
import '../protocol/byd_protocol.dart';
import 'firmware_release_service.dart';
import '../models/models.dart';
import 'ota_errors.dart';

/// 大于该阈值时把固件 SHA-256 放到后台 isolate，避免阻塞 UI。
const int kOtaHashIsolateThreshold = 64 * 1024;

Future<List<int>> _sha256Isolate(Uint8List data) async {
  return sha256.convert(data).bytes;
}

Future<List<int>> computeSha256Bytes(Uint8List data) async {
  if (data.length < kOtaHashIsolateThreshold) {
    return sha256.convert(data).bytes;
  }
  return Isolate.run(() => _sha256Isolate(data));
}

/// 固件 OTA 状态机：云端 GitHub Release 下载/两层校验、本地 zip 暂存、
/// 分片写入、应用重启以及回连后的目标版本核验。
class OtaController extends ChangeNotifier {
  OtaController({
    required this._ble,
    required this._release,
    required this._readVersion,
    required this._refreshDevice,
  });

  final BleTransport _ble;
  final FirmwareReleaseService _release;
  final String Function() _readVersion;
  final Future<void> Function() _refreshDevice;

  OtaPhase phase = OtaPhase.idle;
  double progress = 0;
  double downloadProgress = 0;
  List<String> changelog = const <String>[];
  String targetVersion = '';
  String error = '';
  String source = '';
  int targetSize = 0;
  bool autoRebooting = false;

  Uint8List? _pendingBytes;
  FirmwareReleasePackage? _pendingPackage;
  int _targetVersionCode = 0;
  int _checkGeneration = 0;
  FirmwareDownloadCancelToken? _downloadCancel;

  int _sessionId = 0;
  int _chunkMax = 0;
  int _window = 8192;
  static const int _pipeline = 8;
  int _sent = 0;
  int _lastProgress = 0;
  bool _sending = false;
  bool _started = false;
  Completer<void>? _progressWaiter;
  Timer? _reconnectTimer;
  bool _disposed = false;
  DateTime _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);

  int get sessionId => _sessionId;

  bool get hasLocalFirmware => source == 'local' && _pendingBytes != null;
  bool get hasPendingFirmware => _pendingBytes != null;

  /// 设备类型来自固件 `system.info` 的 `0x0A`。
  String get deviceBoard => (_ble.info?.board ?? '').trim().toLowerCase();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _downloadCancel?.cancel();
    _completeWaiter();
    super.dispose();
  }

  /// 恢复出厂或断开时清理进行中的 OTA 状态。
  void reset() {
    _checkGeneration += 1;
    _downloadCancel?.cancel();
    _downloadCancel = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _completeWaiter();
    _clearPending();
    phase = OtaPhase.idle;
    progress = 0;
    downloadProgress = 0;
    autoRebooting = false;
    _started = false;
    _sending = false;
    _sessionId = 0;
    _chunkMax = 0;
    _targetVersionCode = 0;
    _notify();
  }

  void _clearPending() {
    _pendingBytes = null;
    _pendingPackage = null;
    targetSize = 0;
    targetVersion = '';
    changelog = const <String>[];
    error = '';
    source = '';
  }

  Future<void> checkCloudUpdate() async {
    if (phase == OtaPhase.checking || phase == OtaPhase.receiving) return;
    final int generation = ++_checkGeneration;
    _downloadCancel?.cancel();
    final FirmwareDownloadCancelToken cancel = FirmwareDownloadCancelToken();
    _downloadCancel = cancel;
    phase = OtaPhase.checking;
    progress = 0;
    downloadProgress = 0;
    error = '';
    source = 'cloud';
    changelog = const <String>[];
    targetVersion = '';
    targetSize = 0;
    autoRebooting = false;
    _pendingPackage = null;
    _pendingBytes = null;
    _targetVersionCode = 0;
    _notify();
    if (!_isConnected()) {
      _failCheck(generation, OtaErrorCode.notReady);
      return;
    }
    final String board = deviceBoard;
    if (board.isEmpty) {
      _failCheck(generation, OtaErrorCode.deviceTypeUnknown);
      return;
    }
    if (!kFirmwareBoards.contains(board)) {
      _failCheck(generation, OtaErrorCode.unsupportedBoard);
      return;
    }
    try {
      final FirmwareReleasePackage package = await _release.fetchLatestForBoard(
        board: board,
        cancelToken: cancel,
        onProgress: (int received, int? total) {
          if (_disposed || generation != _checkGeneration || phase != OtaPhase.checking) return;
          if (total != null && total > 0) {
            downloadProgress = (received / total).clamp(0.0, 1.0);
            _notify();
          }
        },
      );
      if (_disposed || generation != _checkGeneration || phase != OtaPhase.checking) return;
      final int installedCode = firmwareVersionCode(_readVersion());
      if (installedCode > 0 && package.manifest.versionCode < installedCode) {
        // 云端严格低于当前版本视为降级，直接拒绝（同版本按已是最新处理）。
        _failCheck(generation, OtaErrorCode.downgradeRejected);
        return;
      }
      if (installedCode > 0 && package.manifest.versionCode == installedCode) {
        phase = OtaPhase.idle;
        progress = 0;
        downloadProgress = 0;
        _clearPending();
        _notify();
        return;
      }
      _pendingPackage = package;
      _pendingBytes = package.firmware;
      _targetVersionCode = package.manifest.versionCode;
      targetVersion = package.manifest.version;
      changelog = package.manifest.changelog;
      targetSize = package.firmware.length;
      phase = OtaPhase.available;
      downloadProgress = 1;
      error = '';
      _notify();
    } on FirmwareReleaseException catch (e) {
      _failCheck(generation, e.code);
    } catch (_) {
      _failCheck(generation, OtaErrorCode.releaseFailed);
    } finally {
      if (identical(_downloadCancel, cancel)) _downloadCancel = null;
    }
  }

  bool _isConnected() => _ble.state == BydLinkState.ready;

  void _failCheck(int generation, String reason) {
    if (_disposed || generation != _checkGeneration || phase != OtaPhase.checking) return;
    _pendingPackage = null;
    _pendingBytes = null;
    _targetVersionCode = 0;
    phase = OtaPhase.error;
    error = reason;
    _notify();
  }

  /// 选择本地 GitHub Release zip 后解压并做固件级校验，仅暂存等待用户确认写入。
  void selectLocalFirmware(List<int> zipBytes, {required String name}) {
    _checkGeneration += 1;
    _downloadCancel?.cancel();
    source = 'local';
    targetVersion = name;
    targetSize = zipBytes.length;
    changelog = const <String>[];
    error = '';
    progress = 0;
    downloadProgress = 0;
    autoRebooting = false;
    _pendingPackage = null;
    _pendingBytes = null;
    _targetVersionCode = 0;
    phase = OtaPhase.error;

    final String board = deviceBoard;
    if (board.isEmpty) {
      error = OtaErrorCode.deviceTypeUnknown;
      _notify();
      return;
    }
    if (!kFirmwareBoards.contains(board)) {
      error = OtaErrorCode.unsupportedBoard;
      _notify();
      return;
    }
    if (!isLocalFirmwareName(name)) {
      error = OtaErrorCode.invalidPackage;
      _notify();
      return;
    }
    try {
      final FirmwareReleasePackage package = unpackFirmwareZip(
        zipBytes,
        zipName: name,
        expectedBoard: board,
        signingPublicKeyHex: _release.signingPublicKeyHex,
      );
      verifyFirmwareIntegrity(package.manifest, package.firmware);
      _pendingPackage = package;
      _pendingBytes = package.firmware;
      _targetVersionCode = package.manifest.versionCode;
      targetVersion = package.manifest.version;
      targetSize = package.firmware.length;
      changelog = package.manifest.changelog;
      phase = OtaPhase.available;
    } on FirmwareReleaseException catch (e) {
      error = e.code;
    } catch (_) {
      error = OtaErrorCode.invalidZip;
    }
    _notify();
  }

  /// 云端或本地暂存固件后的统一「立即升级」入口。
  Future<void> startPendingUpdate() async {
    if (phase != OtaPhase.available) return;
    if (source == 'local') {
      await startLocalUpdate();
      return;
    }
    await _startUpdate('cloud');
  }

  Future<void> startLocalUpdate() async {
    if (source != 'local' ||
        _pendingBytes == null ||
        phase == OtaPhase.receiving ||
        phase == OtaPhase.checking) {
      return;
    }
    await _startUpdate('local');
  }

  Future<void> _startUpdate(String src) async {
    final Uint8List? bytes = _pendingBytes;
    if (bytes == null || !(await _verifyPendingIntegrity())) return;
    source = src;
    error = '';
    autoRebooting = false;
    if (!_isConnected()) {
      phase = OtaPhase.error;
      error = OtaErrorCode.notReady;
      _notify();
      return;
    }
    phase = OtaPhase.receiving;
    progress = 0;
    _notify();
    await _startRealOta(bytes);
  }

  /// 写入前复验 manifest 签名与 firmware.bin 的 size 与 sha256。
  Future<bool> _verifyPendingIntegrity() async {
    final FirmwareReleasePackage? package = _pendingPackage;
    final Uint8List? bytes = _pendingBytes;
    if (package == null || bytes == null) {
      _failOta(OtaErrorCode.firmwareMissing);
      return false;
    }
    try {
      verifyManifestSignature(
        package.manifestBytes,
        package.signature,
        publicKeyHex: _release.signingPublicKeyHex,
      );
      verifyFirmwareIntegrity(package.manifest, bytes);
    } on FirmwareReleaseException catch (e) {
      _failOta(e.code);
      return false;
    }
    return true;
  }

  Future<void> _startRealOta(Uint8List bytes) async {
    try {
      final List<int> digest = await computeSha256Bytes(bytes);
      try {
        final BydOtaInfo info = await _ble.readOtaInfo().timeout(const Duration(seconds: 3));
        if (info.maxImageSize > 0 && bytes.length > info.maxImageSize) {
          _failOta('size_out_of_range');
          return;
        }
        if (!info.sha256) {
          _failOta('sha256_unsupported');
          return;
        }
        if (info.state == 'receiving' || info.state == 'finished') {
          _failOta('ota_busy');
          return;
        }
      } catch (_) {
        // 预检不阻断流程，由 ota.start 返回具体错误原因。
      }
      _started = false;
      _chunkMax = 0;
      _window = 8192;
      final BydReply r = await _requestOtaStart(bytes.length, digest);
      if (!r.ok) {
        _failOta(r.errorText);
        return;
      }
      _sessionId = r.tlv.u32(0x01) ?? 0;
      _chunkMax = r.tlv.u16(0x03) ?? 0;
      final int window = r.tlv.u32(0x04) ?? 0;
      if (window > 0) _window = window;
      _sent = 0;
      _lastProgress = 0;
      if (_chunkMax <= 0) {
        _failOta('invalid_chunk');
        return;
      }
      if (_started) unawaited(_pumpData());
    } catch (e) {
      _failOta(_errText(e));
    }
  }

  Future<BydReply> _requestOtaStart(int size, List<int> digest) async {
    Future<BydReply> send() => _ble.request(
          BydOp.otaStart,
          ota: true,
          timeout: const Duration(seconds: 8),
          build: (TlvWriter w) {
            w.u32(0x01, size);
            w.bytes(0x02, digest);
          },
        );
    _started = false;
    BydReply r = await send();
    if (!r.ok &&
        (r.errorText == 'control_busy' || r.errorText == 'ota_busy') &&
        phase == OtaPhase.receiving) {
      final Completer<void> delay = Completer<void>();
      Timer(const Duration(milliseconds: 400), () {
        if (!delay.isCompleted) delay.complete();
      });
      await delay.future;
      if (phase != OtaPhase.receiving) return r;
      _started = false;
      r = await send();
    }
    return r;
  }

  void onEvent(int opcode, TlvReader tlv) {
    switch (opcode) {
      case BydOp.evtOtaStarted:
        _started = true;
        final int startedWindow = tlv.u32(0x07) ?? 0;
        if (startedWindow > 0) _window = startedWindow;
        if (phase != OtaPhase.receiving) break;
        _notify();
        unawaited(_pumpData());
        break;
      case BydOp.evtOtaProgress:
        final int received = tlv.u32(0x03) ?? _sent;
        if (received > _lastProgress) _lastProgress = received;
        final int progressWindow = tlv.u32(0x07) ?? 0;
        if (progressWindow > 0) _window = progressWindow;
        final int size = _pendingBytes?.length ?? 0;
        if (size > 0) progress = (received / size).clamp(0.0, 1.0);
        _completeWaiter();
        // 进度事件最高 10 Hz 通知 UI，避免高频重建。
        final DateTime now = DateTime.now();
        if (now.difference(_lastProgressNotify).inMilliseconds >= 100 || received >= size) {
          _lastProgressNotify = now;
          _notify();
        }
        break;
      case BydOp.evtOtaDone:
        break;
      case BydOp.evtOtaError:
        _failOta(tlv.string(0x09) ?? OtaErrorCode.otaError);
        break;
      case BydOp.evtOtaAborted:
        _failOta(tlv.string(0x09) ?? 'aborted');
        break;
      default:
        break;
    }
  }

  Future<void> _pumpData() async {
    if (_sending || _chunkMax <= 0) return;
    final Uint8List? bytes = _pendingBytes;
    if (bytes == null) return;
    _sending = true;
    try {
      while (_sent < bytes.length && phase == OtaPhase.receiving) {
        final List<Future<void>> batch = <Future<void>>[];
        int batchBytes = 0;
        while (_sent < bytes.length &&
            batch.length < _pipeline &&
            _sent + batchBytes - _lastProgress < _window) {
          final int end = (_sent + _chunkMax).clamp(0, bytes.length);
          final Uint8List chunk = Uint8List.sublistView(bytes, _sent, end);
          batch.add(_ble.writeOtaData(encodeOtaDataFrame(_sent, chunk)));
          batchBytes += end - _sent;
          _sent = end;
        }
        if (batch.isEmpty) {
          await _waitWindowAck();
          continue;
        }
        for (final Future<void> write in batch) {
          await write;
        }
        if (_sent - _lastProgress >= _window) {
          await _waitWindowAck();
        }
      }
      if (phase == OtaPhase.receiving && _lastProgress < bytes.length) {
        await _waitWindowAck();
      }
      if (phase == OtaPhase.receiving && _sent >= bytes.length) {
        final BydReply f = await _ble.request(
          BydOp.otaFinish,
          ota: true,
          timeout: const Duration(seconds: 12),
          build: (TlvWriter w) => w.u32(0x01, _sessionId),
        );
        if (!f.ok) {
          _failOta(f.errorText);
          return;
        }
        final bool verified = f.tlv.boolean(0x02) ?? false;
        if (!verified) {
          _failOta(f.tlv.string(0x03) ?? 'verify_failed');
          return;
        }
        progress = 1;
        phase = OtaPhase.finished;
        _notify();
        unawaited(applyOta());
      }
    } catch (e) {
      _failOta(_errText(e));
    } finally {
      _sending = false;
    }
  }

  Future<void> _waitWindowAck() async {
    if (phase != OtaPhase.receiving) return;
    final Completer<void> waiter = Completer<void>();
    _progressWaiter = waiter;
    try {
      await waiter.future.timeout(const Duration(milliseconds: 1500), onTimeout: () {});
    } finally {
      if (identical(_progressWaiter, waiter)) _progressWaiter = null;
    }
    if (phase != OtaPhase.receiving) return;
    if (_sent - _lastProgress >= _window || _lastProgress < _sent) {
      try {
        final BydOtaInfo info = await _ble.readOtaInfo().timeout(const Duration(seconds: 2));
        if (info.received > _lastProgress) _lastProgress = info.received;
      } catch (e) {
        _failOta(_errText(e));
      }
    }
  }

  void _completeWaiter() {
    final Completer<void>? waiter = _progressWaiter;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
    _progressWaiter = null;
  }

  void _failOta(String reason) {
    _completeWaiter();
    autoRebooting = false;
    phase = OtaPhase.error;
    error = reason.isEmpty ? OtaErrorCode.otaError : reason;
    _notify();
  }

  String _errText(Object e) => e is BydBleException ? e.code : OtaErrorCode.otaError;

  Future<void> retryOta() async {
    if (phase != OtaPhase.error) return;
    if (source == 'local' && _pendingBytes != null) {
      await startLocalUpdate();
      return;
    }
    if (source == 'cloud' && _pendingPackage != null && _pendingBytes != null) {
      await _startUpdate('cloud');
      return;
    }
    await checkCloudUpdate();
  }

  Future<void> abortOta() async {
    _checkGeneration += 1;
    _downloadCancel?.cancel();
    _downloadCancel = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final int sessionId = _sessionId;
    phase = OtaPhase.idle;
    progress = 0;
    downloadProgress = 0;
    autoRebooting = false;
    _started = false;
    _sending = false;
    _sessionId = 0;
    _chunkMax = 0;
    _clearPending();
    _targetVersionCode = 0;
    _completeWaiter();
    _notify();
    if (sessionId != 0) {
      try {
        await _ble.request(
          BydOp.otaAbort,
          ota: true,
          timeout: const Duration(seconds: 4),
          build: (TlvWriter w) => w.u32(0x01, sessionId),
        );
      } catch (_) {
        // 断连或超时按已取消处理。
      }
    }
  }

  /// 升级成功后自动调用：下发 ota.apply，设备约 300 ms 后自行重启。
  Future<void> applyOta() async {
    if (phase != OtaPhase.finished || autoRebooting) return;
    autoRebooting = true;
    _notify();
    try {
      final BydReply r = await _ble.request(
        BydOp.otaApply,
        ota: true,
        timeout: const Duration(seconds: 8),
        build: (TlvWriter w) => w.u32(0x01, _sessionId),
      );
      if (!r.ok) {
        _failOta(r.errorText);
        return;
      }
    } catch (e) {
      _failOta(_errText(e));
      return;
    }
    autoRebooting = false;
    _notify();
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), () async {
      await _verifyAfterReconnect();
    });
  }

  /// 回连后必须读取到目标版本才算升级成功，否则进入 error。
  Future<void> _verifyAfterReconnect() async {
    if (_disposed) return;
    bool ready = _isConnected();
    for (int attempt = 0; attempt < 5 && !ready; attempt++) {
      try {
        await _ble.reconnectNow();
      } catch (_) {
        // 继续重试。
      }
      if (_disposed) return;
      ready = _isConnected();
      if (!ready) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        if (_disposed) return;
      }
    }
    if (!ready) {
      _failOta(OtaErrorCode.reconnectTimeout);
      return;
    }
    try {
      await _refreshDevice();
    } catch (_) {
      // 刷新失败仍尝试比较版本。
    }
    if (_disposed) return;
    final int actualCode = firmwareVersionCode(_readVersion());
    if (_targetVersionCode > 0 && actualCode != _targetVersionCode) {
      _failOta(OtaErrorCode.versionNotChanged);
      return;
    }
    phase = OtaPhase.idle;
    progress = 0;
    downloadProgress = 0;
    autoRebooting = false;
    _started = false;
    _sessionId = 0;
    _clearPending();
    _targetVersionCode = 0;
    _notify();
  }
}
