import 'dart:async';

import 'package:flutter/foundation.dart';

import '../logs/logs_controller.dart';
import '../models/models.dart';
import '../state/operation_result.dart';
import '../watch/watch_qr_service.dart';

/// 授权二维码会话控制器：获取/刷新/过期/扫码成功回调，独立通知。
class QrController extends ChangeNotifier {
  QrController({
    required this.service,
    required this.result,
    required this.logs,
    required this.saveKey,
  });

  final WatchQrService service;
  final OperationResult result;
  final LogsController logs;
  final KeyRecord? Function(WatchQrMaterial material) saveKey;

  String qrData = '';
  DateTime? qrFetchedAt;
  bool qrLoading = false;
  String qrStatus = '';
  bool qrError = false;
  bool qrExpired = false;
  bool _disposed = false;

  bool get qrLoaded => qrData.isNotEmpty && !qrExpired;

  /// 保存二维码时的文件名：以获取二维码的时间命名（yyyyMMdd_HHmmss）。
  String get qrFileName {
    final DateTime t = qrFetchedAt ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> fetchQr() async {
    if (qrLoading || qrData.isNotEmpty) return;
    _startQr();
  }

  Future<void> refreshQr() async {
    if (qrLoading) return;
    service.cancel();
    qrData = '';
    qrFetchedAt = null;
    qrExpired = false;
    _startQr();
  }

  void _startQr() {
    qrLoading = true;
    qrStatus = '正在初始化比亚迪授权通道…';
    qrError = false;
    qrExpired = false;
    notifyListeners();
    service.start(WatchQrListener(
      onStatus: _onQrStatus,
      onQrReady: _onQrReady,
      onSuccess: _onQrSuccess,
      onExpired: _onQrExpired,
      onStopped: _onQrStopped,
    ));
  }

  void _onQrStatus(String message, bool error) {
    if (_disposed) return;
    qrStatus = message;
    qrError = error;
    if (error && qrData.isEmpty) qrLoading = false;
    if (!error && message.startsWith('正在向比亚迪云端申请')) qrLoading = true;
    notifyListeners();
  }

  void _onQrReady(String payload, int round) {
    if (_disposed) return;
    qrData = payload;
    qrFetchedAt = DateTime.now();
    qrLoading = false;
    qrError = false;
    qrExpired = false;
    notifyListeners();
  }

  void _onQrExpired() {
    if (_disposed) return;
    qrExpired = true;
    qrLoading = false;
    qrError = false;
    notifyListeners();
  }

  void _onQrSuccess(WatchQrMaterial material) {
    if (_disposed) return;
    final KeyRecord? record = saveKey(material);
    if (record == null) {
      qrLoading = false;
      qrError = true;
      qrStatus = '钥匙资料不完整，请重新扫码。';
      notifyListeners();
      return;
    }
    qrLoading = false;
    qrError = false;
    qrExpired = false;
    qrStatus = material.family == 'legacy' ? '扫码成功，已保存 Legacy 钥匙' : '扫码成功，已保存 DK 钥匙';
    result.setResult('OK', null);
    final DateTime now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    logs.addLog(LogEntry(
      time: '${two(now.hour)}:${two(now.minute)}:${two(now.second)}',
      level: 'info',
      tag: 'key',
      message: 'qr key saved family=${record.family}',
    ));
    notifyListeners();
  }

  void _onQrStopped() {
    if (_disposed) return;
    qrLoading = false;
    notifyListeners();
  }

  /// 清空二维码状态并取消进行中的云端会话（恢复出厂等场景）。
  void resetState({bool notify = true}) {
    service.cancel();
    qrData = '';
    qrFetchedAt = null;
    qrLoading = false;
    qrStatus = '';
    qrError = false;
    qrExpired = false;
    if (notify) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    service.dispose();
    super.dispose();
  }
}
