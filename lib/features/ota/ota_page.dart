import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_state.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../core/ota/ota_errors.dart';
import '../../core/ota/firmware_release_service.dart'
    show isLocalFirmwareName, kLocalFirmwareExtensions;
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_controls.dart';
import '../../shared/widgets/miuix/miuix_indicators.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';

export '../../core/ota/firmware_release_service.dart'
    show isLocalFirmwareName, kLocalFirmwareExtensions;

/// 底部单个按钮的展示与交互规格；`onTap == null` 表示禁用态。
class _OtaButtonSpec {
  const _OtaButtonSpec({
    required this.label,
    this.onTap,
    this.variant = MiuixButtonVariant.primary,
  });

  final String label;
  final VoidCallback? onTap;
  final MiuixButtonVariant variant;
}

/// 底部左右两个按钮的状态机输出：左侧次按钮（本地升级 / 取消），右侧主按钮（阶段操作/状态）。
class _OtaButtonPair {
  const _OtaButtonPair({required this.leading, required this.primary});

  final _OtaButtonSpec leading;
  final _OtaButtonSpec primary;
}

/// 固件全屏页：云端检查更新（GitHub Release）+ 本地固件选择更新 + 升级状态卡 + 云端更新日志卡 + 设备信息卡。
/// 状态机：idle → checking/available（检测或选文件）→ 用户点击「立即升级」→ receiving → finished（自动重启）/ error。
class OtaPage extends StatefulWidget {
  const OtaPage({super.key});

  @override
  State<OtaPage> createState() => _OtaPageState();
}

class _OtaPageState extends State<OtaPage> {
  /// 连续点击「当前版本」达到该次数后展开设备信息卡的其余行。
  static const int _infoRevealTaps = 3;

  /// 两次点击间隔超过该时长则重新计数。
  static const Duration _infoTapWindow = Duration(seconds: 2);

  int _infoTapCount = 0;
  bool _infoRevealed = false;
  Timer? _infoTapTimer;

  @override
  void dispose() {
    _infoTapTimer?.cancel();
    super.dispose();
  }

  void _onVersionTap() {
    if (_infoRevealed) return;
    _infoTapCount += 1;
    _infoTapTimer?.cancel();
    if (_infoTapCount >= _infoRevealTaps) {
      setState(() {
        _infoRevealed = true;
        _infoTapCount = 0;
      });
      return;
    }
    _infoTapTimer = Timer(_infoTapWindow, () {
      _infoTapCount = 0;
    });
  }

  Future<void> _pickLocalFirmware(BuildContext context, AppState state) async {
    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: kLocalFirmwareExtensions,
      );
      if (file == null) return;
      // 部分 Android 文件管理器会忽略扩展名过滤，读取前再做一次后缀校验。
      if (!isLocalFirmwareName(file.name)) {
        if (context.mounted) showMiuixSnackBar(context, otaErrorLabel(OtaErrorCode.invalidPackage));
        return;
      }
      final List<int> bytes = await file.readAsBytes();
      if (!context.mounted) return;
      state.selectLocalFirmware(bytes, name: file.name);
    } catch (_) {
      if (context.mounted) showMiuixSnackBar(context, otaErrorLabel(OtaErrorCode.invalidPackage));
    }
  }

  /// 底部双按钮状态机（检查阶段与升级写入阶段共用同一套取消语义）：
  /// - 初始 idle：左 `本地升级`（次按钮），右 `检查更新`（主按钮）；
  /// - 检查阶段 checking：左 `取消`（abortOta 取消检查），右 `正在检查`（禁用）；
  /// - 检查完成 available：左 `取消`，右 `立即升级`；
  /// - 升级写入 receiving：左 `取消`（仍可 abortOta 取消写入），右 `正在升级`（禁用）；
  /// - 完成 finished：左 `取消`（禁用等待自动重启），右 `正在重启`（禁用）；
  /// - 失败 error：保留待重试有效固件（本地或云端已下载包）时左 `取消`，否则恢复 `本地升级`；右 `重试`。
  _OtaButtonPair _buttonsFor(OtaPhase phase, AppState state) {
    final _OtaButtonSpec leadingCancel = _OtaButtonSpec(
      label: '取消',
      variant: MiuixButtonVariant.secondary,
      onTap: state.abortOta,
    );
    final _OtaButtonSpec leadingLocal = _OtaButtonSpec(
      label: '本地升级',
      variant: MiuixButtonVariant.secondary,
      onTap: () => _pickLocalFirmware(context, state),
    );
    return switch (phase) {
      OtaPhase.idle => _OtaButtonPair(
          leading: leadingLocal,
          primary: _OtaButtonSpec(label: '检查更新', onTap: state.checkCloudUpdate),
        ),
      OtaPhase.checking => _OtaButtonPair(
          leading: leadingCancel,
          primary: const _OtaButtonSpec(label: '正在检查'),
        ),
      OtaPhase.downloading => _OtaButtonPair(
          leading: leadingCancel,
          primary: const _OtaButtonSpec(label: '正在下载'),
        ),
      OtaPhase.available => _OtaButtonPair(
          leading: leadingCancel,
          primary: _OtaButtonSpec(label: '立即升级', onTap: state.startPendingUpdate),
        ),
      OtaPhase.preparing => _OtaButtonPair(
          leading: leadingCancel,
          primary: const _OtaButtonSpec(label: '准备中'),
        ),
      OtaPhase.receiving => _OtaButtonPair(
          leading: leadingCancel,
          primary: const _OtaButtonSpec(label: '正在升级'),
        ),
      OtaPhase.finished => _OtaButtonPair(
          leading: const _OtaButtonSpec(label: '取消', variant: MiuixButtonVariant.secondary),
          primary: const _OtaButtonSpec(label: '正在重启'),
        ),
      OtaPhase.error => _OtaButtonPair(
          leading: state.hasPendingFirmware ? leadingCancel : leadingLocal,
          primary: _OtaButtonSpec(label: '重试', onTap: state.retryOta),
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    // 不订阅整体 AppState；只监听 OTA 状态机与设备信息版本，OTA 进度不触发其它页面重建。
    final AppState state = AppScope.read(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[state.otaController, state.deviceRevision]),
      builder: (BuildContext context, Widget? _) => _buildPage(context, state),
    );
  }

  Widget _buildPage(BuildContext context, AppState state) {
    final colors = context.colors;
    final OtaPhase phase = state.otaPhase;

    final Widget ring = switch (phase) {
      OtaPhase.idle => const MiuixProgressRing(
          icon: Icons.bolt_rounded,
          value: 0,
          size: 160,
          strokeWidth: 8,
          coreInset: 24,
          iconSize: 40,
        ),
      OtaPhase.checking => MiuixProgressRing(
          icon: Icons.sync_rounded,
          value: state.otaDownloadProgress > 0 ? state.otaDownloadProgress : 0.35,
          size: 160,
          strokeWidth: 8,
          coreInset: 24,
          iconSize: 40,
          centerLabel: state.otaDownloadProgress > 0
              ? '${(state.otaDownloadProgress * 100).round()}%'
              : null,
        ),
      OtaPhase.downloading => MiuixProgressRing(
          icon: Icons.cloud_download_rounded,
          value: state.otaDownloadProgress,
          size: 160,
          strokeWidth: 8,
          coreInset: 24,
          iconSize: 40,
          centerLabel: '${(state.otaDownloadProgress * 100).round()}%',
        ),
      OtaPhase.available => const MiuixProgressRing(
          icon: Icons.system_update_alt_rounded,
          value: 1,
          size: 160,
          strokeWidth: 8,
          coreInset: 24,
          iconSize: 40,
        ),
      OtaPhase.preparing => const MiuixProgressRing(
          icon: Icons.hourglass_top_rounded,
          value: 0.35,
          size: 160,
          strokeWidth: 8,
          coreInset: 24,
          iconSize: 40,
        ),
      OtaPhase.receiving => MiuixProgressRing(
          icon: Icons.bolt_rounded,
          value: state.otaProgress,
          size: 160,
          strokeWidth: 8,
          coreInset: 24,
          iconSize: 40,
          centerLabel: '${(state.otaProgress * 100).round()}%',
        ),
      OtaPhase.finished => const MiuixProgressRing(
          icon: Icons.check_rounded,
          value: 1,
          size: 160,
          strokeWidth: 8,
          coreInset: 24,
          iconSize: 40,
        ),
      OtaPhase.error => const MiuixProgressRing(
          icon: Icons.error_outline_rounded,
          value: 0,
          size: 160,
          strokeWidth: 8,
          coreInset: 24,
          iconSize: 40,
        ),
    };

    final String title = switch (phase) {
      OtaPhase.idle => state.version.isEmpty ? '已是最新' : '已是最新 ${state.version}',
      OtaPhase.checking => '检查中',
      OtaPhase.downloading => '下载中',
      OtaPhase.available => state.otaSource == 'local'
          ? (state.otaTargetVersion.isEmpty ? '已选择固件' : '已选择固件 ${state.otaTargetVersion}')
          : (state.otaTargetVersion.isEmpty ? '发现新版本' : '发现新版本 ${state.otaTargetVersion}'),
      OtaPhase.preparing => '准备升级',
      OtaPhase.receiving => '正在升级',
      OtaPhase.finished => '正在重启',
      OtaPhase.error => '升级失败',
    };

    final _OtaButtonPair buttons = _buttonsFor(phase, state);
    final bool showChangelog = phase == OtaPhase.available && state.otaChangelog.isNotEmpty;

    return MiuixScaffold(
      body: Column(
        children: <Widget>[
          MiuixSmallTopAppBar(
            title: '固件',
            onBack: () {
              if (phase == OtaPhase.preparing ||
                  phase == OtaPhase.receiving ||
                  phase == OtaPhase.downloading ||
                  phase == OtaPhase.checking ||
                  (phase == OtaPhase.available && state.otaSource == 'local')) {
                state.abortOta();
              }
              Navigator.of(context).pop();
            },
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                MiuixTokens.pagePadding,
                4,
                MiuixTokens.pagePadding,
                16,
              ),
              children: <Widget>[
                MiuixCard(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 28, 16, 24),
                    child: Column(
                      children: <Widget>[
                        ring,
                        const SizedBox(height: 20),
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: context.type.headline1.copyWith(color: colors.text, fontWeight: FontWeight.w500),
                        ),
                        if (phase == OtaPhase.error && state.otaError.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 8),
                          Text(
                            otaErrorLabel(state.otaError),
                            textAlign: TextAlign.center,
                            style: context.type.footnote1.copyWith(color: colors.error),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (showChangelog)
                  MiuixCard(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '更新日志',
                            style: context.type.subtitle.copyWith(color: colors.textSecondary),
                          ),
                          const SizedBox(height: 10),
                          for (final String line in state.otaChangelog)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Padding(
                                    padding: const EdgeInsets.only(top: 7),
                                    child: MiuixStatusDot(active: true, size: 5),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      line,
                                      style: context.type.footnote1.copyWith(color: colors.textSecondary),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                MiuixCard(
                  child: Column(
                    children: <Widget>[
                      MiuixPreferenceRow(
                        title: '当前版本',
                        value: state.version.isEmpty ? '—' : state.version,
                        onTap: _infoRevealed ? null : _onVersionTap,
                      ),
                      if (_infoRevealed) ...<Widget>[
                        const MiuixDivider(),
                        MiuixPreferenceRow(
                          title: '运行分区',
                          value: state.partition.isEmpty ? '—' : state.partition,
                        ),
                        const MiuixDivider(),
                        MiuixPreferenceRow(title: '协议版本', value: state.protocolVersion),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            minimum: const EdgeInsets.only(bottom: 16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: MiuixButton(
                      label: buttons.leading.label,
                      variant: buttons.leading.variant,
                      onTap: buttons.leading.onTap,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MiuixButton(
                      label: buttons.primary.label,
                      variant: buttons.primary.variant,
                      onTap: buttons.primary.onTap,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
