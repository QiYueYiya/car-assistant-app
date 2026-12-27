import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
/// 控车占用时排队等待启动、分片写入、应用重启以及回连后的目标版本核验。
class OtaController extends ChangeNotifier {
  OtaController({
    required this._ble,
    required this._release,
    required this._readVersion,
    required this._refreshDevice,
  });

  static const String _pendingVerifyPrefKey = 'ota_pending_verify_v1';
  static const int _verifyTimeoutSeconds = 40;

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
  FirmwareReleaseInfo? _pendingRelease;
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
  bool _pendingStart = false;
  Completer<void>? _progressWaiter;
  Timer? _prepareTimer;
  bool _disposed = false;
  DateTime _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);

  int _startGeneration = 0;
  int _verifyGeneration = 0;
  int _readyEpochAtApply = 0;
  bool _needsVerify = false;
  bool _hasPersistedVerify = false;
  bool _verifyLoopActive = false;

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
    _startGeneration += 1;
    _verifyGeneration += 1;
    _prepareTimer?.cancel();
    _prepareTimer = null;
    _downloadCancel?.cancel();
    _completeWaiter();
    super.dispose();
  }

  void _cancelPrepareTimer() {
    _prepareTimer?.cancel();
    _prepareTimer = null;
  }

  Future<void> _persistPendingVerify() async {
    if (_targetVersionCode <= 0) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _pendingVerifyPrefKey,
        jsonEncode(<String, dynamic>{
          'version': targetVersion,
          'code': _targetVersionCode,
          'source': source,
        }),
      );
    } catch (_) {
      // 本地存储不可用时忽略，当前进程仍会完成核验。
    }
  }

  Future<void> _clearPersistedVerify() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pendingVerifyPrefKey);
    } catch (_) {
      // 忽略存储异常。
    }
  }

  /// 恢复上次未完成的升级结果核验记录；等设备连接就绪或已连接时自动核验。
  Future<void> restorePendingVerification() async {
    if (_disposed || phase != OtaPhase.idle) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(_pendingVerifyPrefKey);
      if (raw == null || raw.isEmpty) return;
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final int code = (decoded['code'] as num?)?.toInt() ?? 0;
      final String version = (decoded['version'] as String?) ?? '';
      if (code <= 0) return;
      if (_disposed || phase != OtaPhase.idle) return;
      source = (decoded['source'] as String?) ?? 'cloud';
      targetVersion = version;
      _targetVersionCode = code;
      _needsVerify = true;
      _hasPersistedVerify = true;
      if (_ble.state == BydLinkState.ready) {
        onDeviceReady();
      }
    } catch (_) {
      // 记录损坏时清理，避免反复失败。
      unawaited(_clearPersistedVerify());
    }
  }

  /// 设备连接就绪时由连接控制器调用：恢复记录的待核验升级在此启动确认。
  void onDeviceReady() {
    if (_disposed || !_hasPersistedVerify || phase != OtaPhase.idle) return;
    if (!_needsVerify || _targetVersionCode <= 0) return;
    _hasPersistedVerify = false;
    _cancelPrepareTimer();
    _verifyGeneration += 1;
    final int gen = _verifyGeneration;
    phase = OtaPhase.finished;
    autoRebooting = false;
    error = '';
    _notify();
    unawaited(_verifyAfterReconnect(gen, requireNewSession: false, timeoutSeconds: _verifyTimeoutSeconds));
  }

  /// 恢复出厂或断开时清理进行中的 OTA 状态。
  void reset() {
    _checkGeneration += 1;
    _startGeneration += 1;
    _verifyGeneration += 1;
    _downloadCancel?.cancel();
    _downloadCancel = null;
    _cancelPrepareTimer();
    _completeWaiter();
    _clearPending();
    phase = OtaPhase.idle;
    progress = 0;
    downloadProgress = 0;
    autoRebooting = false;
    _started = false;
    _sending = false;
    _pendingStart = false;
    _needsVerify = false;
    _hasPersistedVerify = false;
    _sessionId = 0;
    _chunkMax = 0;
    _targetVersionCode = 0;
    unawaited(_clearPersistedVerify());
    _notify();
  }

  void _clearPending() {
    _pendingBytes = null;
    _pendingPackage = null;
    _pendingRelease = null;
    targetSize = 0;
    targetVersion = '';
    changelog = const <String>[];
    error = '';
    source = '';
  }

  Future<void> checkCloudUpdate() async {
    if (phase == OtaPhase.checking ||
        phase == OtaPhase.downloading ||
        phase == OtaPhase.preparing ||
        phase == OtaPhase.receiving ||
        phase == OtaPhase.finished) {
      return;
    }
    final int generation = ++_checkGeneration;
    _downloadCancel?.cancel();
    _downloadCancel = null;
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
    _pendingRelease = null;
    _targetVersionCode = 0;
    _pendingStart = false;
    _needsVerify = false;
    _hasPersistedVerify = false;
    _cancelPrepareTimer();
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
      // 仅查询最新 Release 标签与资产元数据，不下载压缩包；直接与设备固件版本比对。
      final FirmwareReleaseInfo info = await _release.fetchLatestReleaseInfo(board: board);
      if (_disposed || generation != _checkGeneration || phase != OtaPhase.checking) return;
      final int installedCode = firmwareVersionCode(_readVersion());
      if (installedCode > 0 && info.versionCode < installedCode) {
        // 云端严格低于当前版本视为降级，直接拒绝（同版本按已是最新处理）。
        _failCheck(generation, OtaErrorCode.downgradeRejected);
        return;
      }
      if (installedCode > 0 && info.versionCode == installedCode) {
        phase = OtaPhase.idle;
        progress = 0;
        downloadProgress = 0;
        _clearPending();
        unawaited(_clearPersistedVerify());
        _notify();
        return;
      }
      _pendingRelease = info;
      _targetVersionCode = info.versionCode;
      targetVersion = info.version;
      changelog = info.changelog;
      targetSize = info.zipSize;
      phase = OtaPhase.available;
      downloadProgress = 0;
      error = '';
      _notify();
    } on FirmwareReleaseException catch (e) {
      _failCheck(generation, e.code);
    } catch (_) {
      _failCheck(generation, OtaErrorCode.releaseFailed);
    }
  }

  bool _isConnected() => _ble.state == BydLinkState.ready;

  void _failCheck(int generation, String reason) {
    if (_disposed || generation != _checkGeneration || phase != OtaPhase.checking) return;
    _pendingPackage = null;
    _pendingBytes = null;
    _pendingRelease = null;
    _targetVersionCode = 0;
    phase = OtaPhase.error;
    error = reason;
    _notify();
  }

  /// 选择本地 GitHub Release zip 后解压并做固件级校验，仅暂存等待用户确认写入。
  void selectLocalFirmware(List<int> zipBytes, {required String name}) {
    _checkGeneration += 1;
    _startGeneration += 1;
    _verifyGeneration += 1;
    _downloadCancel?.cancel();
    _cancelPrepareTimer();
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
    _pendingRelease = null;
    _targetVersionCode = 0;
    _pendingStart = false;
    _needsVerify = false;
    _hasPersistedVerify = false;
    _started = false;
    _chunkMax = 0;
    _sessionId = 0;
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

  /// 云端或本地暂存固件后的统一「立即升级」入口；云端仅在此时才开始下载固件包。
  Future<void> startPendingUpdate() async {
    if (phase != OtaPhase.available) return;
    if (source == 'local') {
      await startLocalUpdate();
      return;
    }
    await _startCloudUpdate();
  }

  /// 点击「立即升级」后下载并校验 Release 固件包，随后进入 OTA 写入。
  Future<void> _startCloudUpdate() async {
    final FirmwareReleaseInfo? info = _pendingRelease;
    if (info == null) {
      _failOta(OtaErrorCode.releaseFailed);
      return;
    }
    if (!_isConnected()) {
      _failOta(OtaErrorCode.notReady);
      return;
    }
    final int generation = ++_checkGeneration;
    _downloadCancel?.cancel();
    final FirmwareDownloadCancelToken cancel = FirmwareDownloadCancelToken();
    _downloadCancel = cancel;
    phase = OtaPhase.downloading;
    progress = 0;
    downloadProgress = 0;
    error = '';
    _notify();
    try {
      final FirmwareReleasePackage package = await _release.downloadReleasePackage(
        info,
        cancelToken: cancel,
        onProgress: (int received, int? total) {
          if (_disposed || generation != _checkGeneration || phase != OtaPhase.downloading) return;
          final int? totalBytes =
              (total != null && total > 0) ? total : (info.zipSize > 0 ? info.zipSize : null);
          if (totalBytes != null) {
            downloadProgress = (received / totalBytes).clamp(0.0, 1.0);
            _notify();
          }
        },
      );
      if (_disposed || generation != _checkGeneration || phase != OtaPhase.downloading) return;
      final int installedCode = firmwareVersionCode(_readVersion());
      if (installedCode > 0 && package.manifest.versionCode < installedCode) {
        _failOta(OtaErrorCode.downgradeRejected);
        return;
      }
      if (installedCode > 0 && package.manifest.versionCode == installedCode) {
        phase = OtaPhase.idle;
        progress = 0;
        downloadProgress = 0;
        _clearPending();
        unawaited(_clearPersistedVerify());
        _notify();
        return;
      }
      _pendingPackage = package;
      _pendingBytes = package.firmware;
      _targetVersionCode = package.manifest.versionCode;
      targetVersion = package.manifest.version;
      if (package.manifest.changelog.isNotEmpty) changelog = package.manifest.changelog;
      targetSize = package.firmware.length;
      downloadProgress = 1;
      phase = OtaPhase.available;
      error = '';
      _notify();
      await _startUpdate('cloud');
    } on FirmwareReleaseException catch (e) {
      if (_disposed || generation != _checkGeneration) return;
      _failOta(e.code == 'cancelled' ? OtaErrorCode.cancelled : e.code);
    } catch (_) {
      if (_disposed || generation != _checkGeneration) return;
      _failOta(OtaErrorCode.downloadFailed);
    } finally {
      if (identical(_downloadCancel, cancel)) _downloadCancel = null;
    }
  }

  Future<void> startLocalUpdate() async {
    if (source != 'local' ||
        _pendingBytes == null ||
        phase == OtaPhase.preparing ||
        phase == OtaPhase.receiving ||
        phase == OtaPhase.downloading ||
        phase == OtaPhase.checking ||
        phase == OtaPhase.finished) {
      return;
    }
    await _startUpdate('local');
  }

  Future<void> _startUpdate(String src) async {
    final Uint8List? bytes = _pendingBytes;
    if (bytes == null || !(await _verifyPendingIntegrity())) return;
    _cancelPrepareTimer();
    _completeWaiter();
    _startGeneration += 1;
    _verifyGeneration += 1;
    final int startGen = _startGeneration;
    source = src;
    error = '';
    autoRebooting = false;
    _pendingStart = false;
    _needsVerify = false;
    _hasPersistedVerify = false;
    _started = false;
    _chunkMax = 0;
    _sessionId = 0;
    _sent = 0;
    _lastProgress = 0;
    _window = 8192;
    unawaited(_clearPersistedVerify());
    if (!_isConnected()) {
      phase = OtaPhase.error;
      error = OtaErrorCode.notReady;
      _notify();
      return;
    }
    phase = OtaPhase.preparing;
    progress = 0;
    _notify();
    await _startRealOta(bytes, startGen);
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

  Future<void> _startRealOta(Uint8List bytes, int startGen) async {
    try {
      final List<int> digest = await computeSha256Bytes(bytes);
      if (_disposed || startGen != _startGeneration) return;
      try {
        final BydOtaInfo info = await _ble.readOtaInfo().timeout(const Duration(seconds: 3));
        if (_disposed || startGen != _startGeneration) return;
        if (info.maxImageSize > 0 && bytes.length > info.maxImageSize) {
          _failOta('size_out_of_range');
          return;
        }
        if (!info.sha256) {
          _failOta('sha256_unsupported');
          return;
        }
        if (info.state == 'receiving' || info.state == 'finished' || info.state == 'pending') {
          _failOta('ota_busy');
          return;
        }
      } catch (_) {
        // 预检不阻断流程，由 ota.start 返回具体错误原因。
      }
      final BydReply r = await _requestOtaStart(bytes.length, digest);
      if (_disposed || startGen != _startGeneration) return;
      if (!r.ok) {
        _failOta(r.errorText);
        return;
      }
      final String state = r.tlv.string(0x06) ?? '';
      final int sessionId = r.tlv.u32(0x01) ?? 0;
      final int chunkMax = r.tlv.u16(0x03) ?? 0;
      final int window = r.tlv.u32(0x04) ?? 0;
      if (window > 0) _window = window;
      if (state == 'pending') {
        // 固件已受理并排队，等待其发出 evtOtaStarted 后再开始发送分片。
        _pendingStart = true;
        _sessionId = 0;
        _chunkMax = 0;
        _startPrepareTimer(startGen, r.tlv.u32(0x08) ?? 0);
        _notify();
        return;
      }
      _pendingStart = false;
      if (sessionId <= 0) {
        _failOta(OtaErrorCode.invalidSession);
        return;
      }
      _sessionId = sessionId;
      if (chunkMax > 0) _chunkMax = chunkMax;
      if (_chunkMax <= 0) {
        _failOta('invalid_chunk');
        return;
      }
      if (_started) {
        _enterReceiving();
      } else {
        _notify();
      }
    } catch (e) {
      if (_disposed || startGen != _startGeneration) return;
      _failOta(_errText(e));
    }
  }

  void _startPrepareTimer(int startGen, int serverTimeoutMs) {
    _prepareTimer?.cancel();
    final int waitMs = (serverTimeoutMs > 0 ? serverTimeoutMs : 20000) + 3000;
    _prepareTimer = Timer(Duration(milliseconds: waitMs), () {
      if (_disposed || startGen != _startGeneration) return;
      if (phase == OtaPhase.preparing && _pendingStart) {
        _pendingStart = false;
        _failOta('pending_timeout');
      }
    });
  }

  Future<BydReply> _requestOtaStart(int size, List<int> digest) {
    return _ble.request(
      BydOp.otaStart,
      ota: true,
      timeout: const Duration(seconds: 8),
      build: (TlvWriter w) {
        w.u32(0x01, size);
        w.bytes(0x02, digest);
      },
    );
  }

  void _enterReceiving() {
    if (_disposed) return;
    if (phase == OtaPhase.receiving) {
      _notify();
      unawaited(_pumpData());
      return;
    }
    if (_chunkMax <= 0) {
      _failOta('invalid_chunk');
      return;
    }
    phase = OtaPhase.receiving;
    progress = 0;
    _notify();
    unawaited(_pumpData());
  }

  void onEvent(int opcode, TlvReader tlv) {
    switch (opcode) {
      case BydOp.evtOtaStarted:
        if (_disposed || (phase != OtaPhase.preparing && phase != OtaPhase.receiving)) break;
        _started = true;
        _pendingStart = false;
        _cancelPrepareTimer();
        final int session = tlv.u32(0x01) ?? 0;
        if (session > 0) _sessionId = session;
        final int chunkMax = tlv.u16(0x06) ?? 0;
        if (chunkMax > 0) _chunkMax = chunkMax;
        final int startedWindow = tlv.u32(0x07) ?? 0;
        if (startedWindow > 0) _window = startedWindow;
        _enterReceiving();
        break;
      case BydOp.evtOtaProgress:
        if (_disposed || phase != OtaPhase.receiving) break;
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
      case BydOp.evtOtaError:
        if (_disposed || (phase != OtaPhase.preparing && phase != OtaPhase.receiving)) break;
        _failOta(tlv.string(0x09) ?? OtaErrorCode.otaError);
        break;
      case BydOp.evtOtaAborted:
        if (_disposed || (phase != OtaPhase.preparing && phase != OtaPhase.receiving)) break;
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
        _needsVerify = true;
        phase = OtaPhase.finished;
        _notify();
        unawaited(_persistPendingVerify());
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
    _cancelPrepareTimer();
    _pendingStart = false;
    _startGeneration += 1;
    autoRebooting = false;
    phase = OtaPhase.error;
    error = reason.isEmpty ? OtaErrorCode.otaError : reason;
    _notify();
  }

  String _errText(Object e) => e is BydBleException ? e.code : OtaErrorCode.otaError;

  Future<void> retryOta() async {
    if (phase != OtaPhase.error) return;
    if (_needsVerify && _targetVersionCode > 0) {
      if (_isConnected()) {
        try {
          final BydSystemInfo info = await _ble.readSystemInfo(timeout: const Duration(seconds: 4));
          if (_versionMatches(info.firmwareVersion)) {
            await _completeVerificationSuccess();
            return;
          }
        } catch (_) {
          // 读取失败时继续尝试核验或重新升级。
        }
        if (_pendingPackage != null && _pendingBytes != null) {
          await _startUpdate(source == 'local' ? 'local' : 'cloud');
        } else {
          _needsVerify = false;
          _targetVersionCode = 0;
          targetVersion = '';
          unawaited(_clearPersistedVerify());
          phase = OtaPhase.idle;
          _clearPending();
          _notify();
          await checkCloudUpdate();
        }
        return;
      }
      _verifyGeneration += 1;
      final int gen = _verifyGeneration;
      phase = OtaPhase.finished;
      autoRebooting = false;
      error = '';
      _notify();
      await _verifyAfterReconnect(gen, requireNewSession: false, timeoutSeconds: 15);
      return;
    }
    if (source == 'local' && _pendingBytes != null) {
      await startLocalUpdate();
      return;
    }
    if (source == 'cloud' && _pendingPackage != null && _pendingBytes != null) {
      await _startUpdate('cloud');
      return;
    }
    if (source == 'cloud' && _pendingRelease != null) {
      await _startCloudUpdate();
      return;
    }
    await checkCloudUpdate();
  }

  Future<void> abortOta() async {
    _checkGeneration += 1;
    _startGeneration += 1;
    _verifyGeneration += 1;
    _downloadCancel?.cancel();
    _downloadCancel = null;
    _cancelPrepareTimer();
    final int sessionId = _sessionId;
    final bool hadQueuedStart = _pendingStart || (phase == OtaPhase.preparing && _sessionId == 0);
    final bool shouldAbortRemote =
        sessionId != 0 || hadQueuedStart || phase == OtaPhase.receiving || phase == OtaPhase.finished;
    phase = OtaPhase.idle;
    progress = 0;
    downloadProgress = 0;
    autoRebooting = false;
    _started = false;
    _sending = false;
    _pendingStart = false;
    _needsVerify = false;
    _hasPersistedVerify = false;
    _sessionId = 0;
    _chunkMax = 0;
    _clearPending();
    _targetVersionCode = 0;
    _completeWaiter();
    unawaited(_clearPersistedVerify());
    _notify();
    if (shouldAbortRemote) {
      try {
        await _ble.request(
          BydOp.otaAbort,
          ota: true,
          timeout: const Duration(seconds: 4),
          build: (TlvWriter w) {
            if (sessionId != 0) w.u32(0x01, sessionId);
          },
        );
      } catch (_) {
        // 断连或超时按已取消处理。
      }
    }
  }

  bool _versionMatches(String firmwareVersion) {
    final String value = firmwareVersion.trim();
    if (value.isEmpty) return false;
    final int code = firmwareVersionCode(value);
    if (_targetVersionCode > 0) return code == _targetVersionCode;
    return targetVersion.isNotEmpty && value == targetVersion;
  }

  Future<void> _completeVerificationSuccess() async {
    if (_disposed) return;
    _cancelPrepareTimer();
    _completeWaiter();
    phase = OtaPhase.idle;
    progress = 0;
    downloadProgress = 0;
    autoRebooting = false;
    _started = false;
    _pendingStart = false;
    _needsVerify = false;
    _hasPersistedVerify = false;
    _sessionId = 0;
    _chunkMax = 0;
    _clearPending();
    _targetVersionCode = 0;
    try {
      await _refreshDevice();
    } catch (_) {
      // 刷新设备信息失败不影响升级成功判定。
    }
    if (_disposed) return;
    await _clearPersistedVerify();
    _notify();
  }

  /// 升级成功后自动调用：下发 ota.apply，设备延时重启后核验新版本。
  Future<void> applyOta() async {
    if (phase != OtaPhase.finished || autoRebooting) return;
    autoRebooting = true;
    _needsVerify = true;
    _readyEpochAtApply = _ble.readyEpoch;
    _verifyGeneration += 1;
    final int gen = _verifyGeneration;
    _notify();
    String explicitError = '';
    try {
      final BydReply r = await _ble.request(
        BydOp.otaApply,
        ota: true,
        timeout: const Duration(seconds: 8),
        build: (TlvWriter w) => w.u32(0x01, _sessionId),
      );
      if (!r.ok) {
        // reboot_pending 表示此前 apply 已受理，按已应用处理，继续核验版本。
        if (r.errorText != 'reboot_pending') explicitError = r.errorText;
      }
    } catch (_) {
      // 响应可能因设备重启丢失，不直接判失败，交给版本核验确认结果。
    }
    if (_disposed || gen != _verifyGeneration) return;
    if (explicitError.isNotEmpty) {
      autoRebooting = false;
      _needsVerify = false;
      unawaited(_clearPersistedVerify());
      _failOta(explicitError);
      return;
    }
    autoRebooting = false;
    _notify();
    await _verifyAfterReconnect(gen, requireNewSession: true, timeoutSeconds: _verifyTimeoutSeconds);
  }

  /// 重启后必须在新会话中读取到目标版本才算升级成功。
  Future<bool> _verifyAfterReconnect(
    int gen, {
    bool requireNewSession = true,
    int timeoutSeconds = _verifyTimeoutSeconds,
  }) async {
    if (_disposed || gen != _verifyGeneration || phase != OtaPhase.finished) return false;
    if (_verifyLoopActive) return false;
    _verifyLoopActive = true;
    try {
      if (requireNewSession) {
        // 给设备重启留出时间；若旧 GATT 连接仍未断开则主动丢弃，避免读取旧版本。
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (_disposed || gen != _verifyGeneration || phase != OtaPhase.finished) return false;
        if (_ble.state == BydLinkState.ready && _ble.readyEpoch <= _readyEpochAtApply) {
          try {
            _ble.markDisconnected('ota_reboot');
          } catch (_) {
            // 忽略主动断连异常。
          }
        }
      }
      final Stopwatch elapsed = Stopwatch()..start();
      int freshMismatch = 0;
      bool sawNewSession = !requireNewSession;
      const List<int> retryDelaysMs = <int>[800, 1200, 1600, 2000, 2500];
      int attempt = 0;
      while (!_disposed && gen == _verifyGeneration && phase == OtaPhase.finished) {
        if (_ble.state == BydLinkState.ready) {
          if (requireNewSession && _ble.readyEpoch <= _readyEpochAtApply) {
            // 仍是升级前的旧会话：强制断开后重连。
            try {
              _ble.markDisconnected('ota_reboot');
            } catch (_) {
              // 忽略。
            }
          } else {
            if (_ble.readyEpoch > _readyEpochAtApply) sawNewSession = true;
            try {
              final BydSystemInfo info = await _ble.readSystemInfo(timeout: const Duration(seconds: 4));
              if (_disposed || gen != _verifyGeneration || phase != OtaPhase.finished) return false;
              if (_versionMatches(info.firmwareVersion)) {
                await _completeVerificationSuccess();
                return true;
              }
              freshMismatch += 1;
              if (!requireNewSession && freshMismatch >= 2) {
                _failVerify(gen, OtaErrorCode.versionNotChanged);
                return false;
              }
              if (sawNewSession && freshMismatch >= 3) {
                _failVerify(gen, OtaErrorCode.versionNotChanged);
                return false;
              }
            } catch (_) {
              // 读取失败通常因设备正在重启，继续重连核验。
            }
          }
        } else {
          try {
            await _ble.reconnectNow();
          } catch (_) {
            // 继续下一轮重试。
          }
          if (_disposed || gen != _verifyGeneration || phase != OtaPhase.finished) return false;
          if (_ble.state == BydLinkState.ready) {
            continue;
          }
        }
        if (elapsed.elapsedMilliseconds >= timeoutSeconds * 1000) {
          _failVerify(gen, sawNewSession ? OtaErrorCode.versionNotChanged : OtaErrorCode.reconnectTimeout);
          return false;
        }
        final int delayMs = retryDelaysMs[attempt < retryDelaysMs.length ? attempt : retryDelaysMs.length - 1];
        attempt += 1;
        await Future<void>.delayed(Duration(milliseconds: delayMs));
      }
      return false;
    } finally {
      _verifyLoopActive = false;
    }
  }

  void _failVerify(int gen, String reason) {
    if (_disposed || gen != _verifyGeneration || phase != OtaPhase.finished) return;
    // 保留待核验记录与标志，支持重试或 APP 重启后继续确认。
    _failOta(reason);
  }
}
