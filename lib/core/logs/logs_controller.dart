import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../storage/serial_queue.dart';

/// 日志级别对应的固件数值（log.stream 0x02）。
int logLevelIndex(String level) => switch (level) {
      'error' => 0,
      'warn' => 1,
      'info' => 2,
      _ => 3,
    };

/// 日志控制器：日志列表、显示/保存设置、防抖落盘与过期清理。
/// 日志高频追加只通知独立的 [logsRevision]，设置变更通知本控制器监听者；
/// AppState 仅转发接口并监听设置变更，避免日志流触发整棵应用重建。
class LogsController extends ChangeNotifier {
  LogsController({
    required this.isConnected,
    required this.applyRemoteLevel,
  });

  final bool Function() isConnected;
  final Future<void> Function(String level) applyRemoteLevel;
  final SerialQueue _persistQueue = SerialQueue();

  static const String _pageSizePrefKey = 'log_page_size';
  static const String _retentionPrefKey = 'log_retention';
  static const List<int> pageSizes = <int>[50, 100, 150];

  String logLevel = 'info';
  final List<LogEntry> logs = <LogEntry>[];

  /// 日志独立通知器：高频日志只通知日志页，不触发整棵应用重建。
  final ValueNotifier<int> logsRevision = ValueNotifier<int>(0);

  int logPageSize = 50;
  LogRetention logRetention = LogRetention.forever;

  Timer? _persistTimer;
  bool _persistPending = false;
  bool _disposed = false;

  String get logLevelLabel => logLevelLabelOf(logLevel);

  String logLevelLabelOf(String level) => logLevelText(level);

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  /// 启动时并行加载日志与设置；期间不逐项通知，由调用方统一通知一次。
  Future<void> load() async {
    await Future.wait<void>(<Future<void>>[
      _loadLogRetention(),
      _loadLogPageSize(),
      _loadLogs(),
    ]);
    if (!_disposed) notifyListeners();
  }

  Future<void> setLogLevel(String level) async {
    if (isConnected()) {
      try {
        await applyRemoteLevel(level);
      } catch (_) {
        // 设置失败保留本地显示，不阻断界面。
      }
    }
    logLevel = level;
    notifyListeners();
  }

  void setLogPageSize(int size) {
    if (!pageSizes.contains(size) || logPageSize == size) return;
    logPageSize = size;
    notifyListeners();
    unawaited(_persistLogPageSize());
  }

  void setLogRetention(LogRetention value) {
    if (logRetention == value) return;
    logRetention = value;
    _pruneExpiredLogs(DateTime.now());
    notifyListeners();
    unawaited(_persistLogRetention());
    unawaited(_persistLogs());
  }

  /// 追加一条软件日志并自动补齐时间戳与显示时间。
  void addAppLog({
    required String level,
    required String tag,
    required String message,
    DateTime? at,
  }) {
    final DateTime now = at ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    addLog(LogEntry(
      time: '${two(now.hour)}:${two(now.minute)}:${two(now.second)}',
      level: level,
      tag: tag,
      message: message,
      timestamp: now.millisecondsSinceEpoch,
    ));
  }

  void addLog(LogEntry entry) {
    if (_disposed) return;
    final DateTime now = DateTime.now();
    logs.insert(0, entry.timestamp > 0 ? entry : entry.withTimestamp(now.millisecondsSinceEpoch));
    _pruneExpiredLogs(now);
    if (logs.length > 1000) {
      logs.removeRange(1000, logs.length);
    }
    logsRevision.value += 1;
    _schedulePersist();
  }

  /// 恢复出厂等场景清空全部日志并立即落盘。
  void clearAll() {
    logs.clear();
    logsRevision.value += 1;
    _persistTimer?.cancel();
    _persistTimer = null;
    unawaited(_persistLogs());
  }

  /// 日志落盘防抖 500 ms，批量写入一次，避免每条日志全量重写与并发写竞争。
  void _schedulePersist() {
    _persistPending = true;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 500), () {
      _persistTimer = null;
      if (_persistPending) unawaited(_persistLogs());
    });
  }

  void _pruneExpiredLogs(DateTime now) {
    final Duration? window = logRetention.duration;
    if (window == null) return;
    final int cutoff = now.subtract(window).millisecondsSinceEpoch;
    logs.removeWhere((LogEntry e) => e.timestamp > 0 && e.timestamp < cutoff);
  }

  Future<void> _loadLogRetention() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? saved = prefs.getString(_retentionPrefKey);
      if (saved == null) return;
      for (final LogRetention retention in LogRetention.values) {
        if (retention.name == saved) {
          logRetention = retention;
          break;
        }
      }
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  Future<void> _persistLogRetention() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(_retentionPrefKey, logRetention.name);
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  Future<void> _loadLogPageSize() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final int? saved = prefs.getInt(_pageSizePrefKey);
      if (saved != null && pageSizes.contains(saved)) {
        logPageSize = saved;
      }
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  Future<void> _persistLogPageSize() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_pageSizePrefKey, logPageSize);
    } catch (_) {
      // 忽略存储不可用。
    }
  }

  Future<File?> _logsFile() async {
    try {
      final Directory dir = await getApplicationDocumentsDirectory();
      return File('${dir.path}${Platform.pathSeparator}logs.jsonl');
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadLogs() async {
    try {
      final File? file = await _logsFile();
      if (file == null || !await file.exists()) return;
      final List<String> lines = await file.readAsLines();
      final List<LogEntry> loaded = <LogEntry>[];
      for (final String line in lines) {
        if (line.trim().isEmpty) continue;
        final dynamic decoded = jsonDecode(line);
        if (decoded is Map<String, dynamic>) {
          final LogEntry? entry = LogEntry.fromJson(decoded);
          if (entry != null) loaded.add(entry);
        }
      }
      if (_disposed) return;
      if (loaded.isNotEmpty) {
        logs
          ..clear()
          ..addAll(loaded.reversed.take(1000));
        final int before = logs.length;
        _pruneExpiredLogs(DateTime.now());
        logsRevision.value += 1;
        if (logs.length != before) unawaited(_persistLogs());
      }
    } catch (_) {
      // 忽略读取失败。
    }
  }

  Future<void> _persistLogs() {
    _persistPending = false;
    final String content = logs.reversed.map((LogEntry e) => jsonEncode(e.toJson())).join('\n');
    // 先做快照，再交给串行队列写入，避免并发写同一文件乱序。
    return _persistQueue.run<void>(() async {
      try {
        final File? file = await _logsFile();
        if (file == null) return;
        await file.writeAsString(content, flush: true);
      } catch (_) {
        // 忽略写入失败。
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _persistTimer?.cancel();
    _persistTimer = null;
    if (_persistPending) unawaited(_persistLogs());
    logsRevision.dispose();
    super.dispose();
  }
}
