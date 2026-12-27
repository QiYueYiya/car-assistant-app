import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_state.dart';
import '../../core/device/bonds_controller.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_controls.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';
import '../../shared/widgets/miuix/miuix_pressable.dart';
import '../../shared/widgets/device_header_card.dart';

/// 配对子页：已绑定设备在上、扫描结果在下；未连接时进入自动扫描 15 秒，已连接时不主动扫描。
class BindingListPage extends StatefulWidget {
  const BindingListPage({super.key});

  @override
  State<BindingListPage> createState() => _BindingListPageState();
}

class _BindingListPageState extends State<BindingListPage> with WidgetsBindingObserver {
  AppState? _state;

  /// 已收到 BOOT 确认事件、等待系统配对弹窗关闭后再展示的提示。
  String? _pendingBootPromptName;
  Timer? _bootPromptFallback;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _state = AppScope.read(context);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final AppState? state = _state;
      // 已连接设备时不再主动扫描，由用户手动点击右上角扫描按钮触发。
      if (state != null && !state.deviceConnected) state.startScan();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bootPromptFallback?.cancel();
    _bootPromptFallback = null;
    _pendingBootPromptName = null;
    // dispose 期间组件树处于锁定状态，直接 notifyListeners 会触发 markNeedsBuild 异常，
    // 因此延后到当前帧结束后再停止扫描。
    final AppState? state = _state;
    WidgetsBinding.instance.addPostFrameCallback((_) => state?.stopScan());
    super.dispose();
  }

  /// 系统配对弹窗出现（inactive/paused）后，等它关闭回到 resumed 时再展示 BOOT 提示，
  /// 避免 APP 自己的提示抢在系统配对请求之前出现。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_pendingBootPromptName == null) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _bootPromptFallback?.cancel();
      _bootPromptFallback = null;
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    final String? deviceName = _pendingBootPromptName;
    _pendingBootPromptName = null;
    _bootPromptFallback?.cancel();
    _bootPromptFallback = null;
    final AppState? appState = _state;
    if (deviceName == null || !mounted) return;
    if (appState == null || !appState.awaitingBootConfirm || !appState.pairingBusy) return;
    unawaited(_showBootPrompt(appState, deviceName));
  }

  /// 点击扫描结果：先发起配对请求（连接并触发系统配对），等待系统弹窗同意关闭后再弹出 BOOT 提示。
  Future<void> _confirmPair(AppState state, ScanDevice device) async {
    if (state.pairingBusy) return;
    bool promptHandled = false;
    void onBondsChanged() {
      if (!state.awaitingBootConfirm) {
        _pendingBootPromptName = null;
        _bootPromptFallback?.cancel();
        _bootPromptFallback = null;
        return;
      }
      if (promptHandled || _pendingBootPromptName != null) return;
      promptHandled = true;
      _pendingBootPromptName = device.name;
      final AppLifecycleState? lifecycle = WidgetsBinding.instance.lifecycleState;
      final bool systemDialogShowing =
          lifecycle == AppLifecycleState.inactive || lifecycle == AppLifecycleState.paused;
      if (systemDialogShowing || !mounted) return;
      // 兜底：若个别 ROM 未让 APP 进入后台，仍能在短时间内展示 BOOT 提示。
      _bootPromptFallback?.cancel();
      _bootPromptFallback = Timer(const Duration(seconds: 2), () {
        _bootPromptFallback = null;
        final String? deviceName = _pendingBootPromptName;
        _pendingBootPromptName = null;
        if (deviceName == null || !mounted) return;
        if (!state.awaitingBootConfirm || !state.pairingBusy) return;
        unawaited(_showBootPrompt(state, deviceName));
      });
    }

    state.bondsController.addListener(onBondsChanged);
    try {
      await state.pairDevice(device);
    } finally {
      state.bondsController.removeListener(onBondsChanged);
      _bootPromptFallback?.cancel();
      _bootPromptFallback = null;
      _pendingBootPromptName = null;
    }
    if (!mounted) return;
    final String code = state.lastResult;
    if (code == 'OK') {
      showMiuixSnackBar(context, '配对成功');
    } else if (code == 'cancelled') {
      showMiuixSnackBar(context, '已取消配对');
    } else if (code.isNotEmpty) {
      showMiuixSnackBar(context, connectionResultText(code));
    }
  }

  Future<void> _showBootPrompt(AppState state, String deviceName) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: context.colors.scrim,
      builder: (BuildContext dialogContext) => _PairBootDialog(
        controller: state.bondsController,
        deviceName: deviceName,
      ),
    );
  }

  /// 连接指定已绑定设备（卡片右侧「连接」按钮）。
  Future<void> _connectBond(AppState state, BondEntry bond) async {
    if (state.pairingBusy) return;
    final bool ok = await state.selectBond(bond.id);
    if (!mounted) return;
    if (!ok) {
      final String code = state.lastResult;
      showMiuixSnackBar(context, code.isEmpty ? '连接失败' : connectionResultText(code));
    }
  }

  /// 断开当前连接（卡片右侧「断开」按钮，直接执行无需二次弹窗）。
  Future<void> _disconnectBond(AppState state, BondEntry bond) async {
    if (state.pairingBusy) return;
    await state.disconnectDevice();
    if (!mounted) return;
    if (state.bleConnected) {
      showMiuixSnackBar(context, '断开失败');
      return;
    }
    showMiuixSnackBar(context, '已断开连接');
    // 断开后自动扫描以刷新其它已绑定设备的信号值。
    state.startScan();
  }

  Future<void> _editBond(AppState state, BondEntry bond) async {
    final String? action = await showMiuixBottomSheet<String>(
      context: context,
      builder: (BuildContext sheetContext) => _BondEditSheet(
        bondId: bond.id,
        initialName: state.bondDisplayName(bond),
        mac: state.bondFullMac(bond),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'save') {
      // 名称已由抽屉内保存处理；这里仅提示保存成功。
      showMiuixSnackBar(context, actionResultText(state.lastResult, fallback: '保存失败，请重试'));
      return;
    }
    if (action == 'delete') {
      final bool android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      final bool? ok = await showMiuixDialog(
        context: context,
        title: '删除设备',
        message: android
            ? '将同时解除系统蓝牙配对，再次使用需重新配对。'
            : '仅从 APP 移除记录，系统蓝牙中的配对需在系统设置里手动忽略。',
        confirmLabel: '删除',
        danger: true,
      );
      if (ok != true || !mounted) return;
      await state.removeBond(bond.id);
      if (!mounted) return;
      if (state.lastSystemUnbindFailed) {
        showMiuixSnackBar(
          context,
          android ? '已从 APP 移除；系统配对未解除，请到系统蓝牙设置手动取消' : '已从 APP 移除；请在系统蓝牙设置中手动忽略该设备',
        );
      } else {
        showMiuixSnackBar(context, '已删除');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 仅监听配对/扫描控制器，不订阅整体 AppState。
    final AppState state = AppScope.read(context);
    return ListenableBuilder(
      listenable: state.bondsController,
      builder: (BuildContext context, Widget? _) => _buildPage(context, state),
    );
  }

  Widget _buildPage(BuildContext context, AppState state) {
    final colors = context.colors;
    return MiuixScaffold(
      body: Column(
        children: <Widget>[
          MiuixSmallTopAppBar(
            title: '配对',
            onBack: () => Navigator.of(context).pop(),
            actions: <Widget>[
              MiuixIconButton(
                icon: state.scanning ? Icons.stop_rounded : Icons.refresh_rounded,
                tooltip: state.scanning ? '停止' : '扫描',
                onTap: () => state.scanning ? state.stopScan() : state.startScan(),
              ),
            ],
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                MiuixTokens.pagePadding,
                0,
                MiuixTokens.pagePadding,
                24,
              ),
              children: <Widget>[
                if (state.bonds.isNotEmpty) ...<Widget>[
                  const MiuixSmallTitle('已绑定'),
                  for (final BondEntry bond in <BondEntry>[
                    ...state.bonds.where((BondEntry b) => state.isBondSelected(b.id)),
                    ...state.bonds.where((BondEntry b) => !state.isBondSelected(b.id)),
                  ])
                    Builder(
                      builder: (BuildContext context) {
                        // 已连接或正在连接时高亮，点击连接后立即反馈。
                        final bool connected = bond.connected;
                        final bool connecting = state.bondsController.isBondConnecting(bond);
                        final bool selected =
                            (state.isBondSelected(bond.id) && connected) || connecting;
                        final int? rssi = state.bondRssi(bond);
                        // 未扫描到信号的未连接设备禁用连接按钮；已连接设备始终允许断开。
                        final bool actionEnabled = !state.pairingBusy &&
                            !connecting &&
                            (connected || rssi != null);
                        final Color cardColor = selected
                            ? Color.lerp(colors.card, colors.primary, colors.isDark ? 0.32 : 0.16)!
                            : colors.card;
                        return MiuixCard(
                          child: ColoredBox(
                            color: cardColor,
                            child: _BondInfoRow(
                              name: state.bondDisplayName(bond),
                              rssi: rssi,
                              connected: connected || connecting,
                              selected: selected,
                              semanticLabel: state.bondDisplayName(bond),
                              trailing: _BondActionButton(
                                connected: connected,
                                connecting: connecting,
                                enabled: actionEnabled,
                                onTap: connected
                                    ? () => _disconnectBond(state, bond)
                                    : () => _connectBond(state, bond),
                              ),
                              onTap: () => _editBond(state, bond),
                              onLongPress: () => _editBond(state, bond),
                            ),
                          ),
                        );
                      },
                    ),
                ],
                MiuixSmallTitle(state.scanning ? '扫描中 ${state.scanRemaining} s' : '扫描已停止'),
                if (state.scanResults.isEmpty)
                  MiuixCard(
                    child: SizedBox(
                      height: 72,
                      child: Center(
                        child: Text(
                          '暂无设备',
                          style: context.type.footnote1.copyWith(color: colors.textTertiary),
                        ),
                      ),
                    ),
                  ),
                for (final ScanDevice device in state.scanResults)
                  Builder(
                    builder: (BuildContext context) {
                      final bool pairingThis = state.pairingBusy &&
                          state.bondsController.pairingMac == normalizeMac(device.mac);
                      final bool bonded = state.isBonded(device);
                      final String? badge = pairingThis
                          ? (state.awaitingBootConfirm ? '等待BOOT确认' : '正在配对')
                          : (bonded ? '已绑定' : null);
                      return MiuixCard(
                        child: DeviceInfoRow(
                          name: device.name,
                          mac: device.mac,
                          rssi: device.rssi,
                          connected: bonded || pairingThis,
                          iconSize: 42,
                          iconRadius: 13,
                          badge: badge,
                          badgeColor: colors.primary,
                          semanticLabel: device.name,
                          onTap: state.pairingBusy ? null : () => _confirmPair(state, device),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 已绑定设备长按弹窗：显示 MAC、可修改设备名称（仅本地保存），提供删除与保存按钮。
class _BondEditSheet extends StatefulWidget {
  const _BondEditSheet({
    required this.bondId,
    required this.initialName,
    required this.mac,
  });

  final int bondId;
  final String initialName;
  final String mac;

  @override
  State<_BondEditSheet> createState() => _BondEditSheetState();
}

class _BondEditSheetState extends State<_BondEditSheet> {
  late final TextEditingController _name = TextEditingController(text: widget.initialName);
  late final TextEditingController _mac = TextEditingController(text: widget.mac);

  @override
  void dispose() {
    _name.dispose();
    _mac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.read(context);
    final colors = context.colors;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
            child: Text('编辑设备', style: context.type.title4.copyWith(color: colors.text)),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('设备名称', style: context.type.footnote1.copyWith(color: colors.textTertiary)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: TextField(
              controller: _name,
              style: context.type.body1.copyWith(color: colors.text),
              cursorColor: colors.primary,
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('MAC 地址', style: context.type.footnote1.copyWith(color: colors.textTertiary)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: colors.cardHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: TextField(
              controller: _mac,
              enabled: false,
              readOnly: true,
              canRequestFocus: false,
              enableInteractiveSelection: false,
              style: context.type.body1.copyWith(
                color: colors.textSecondary,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
              decoration: const InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              Expanded(
                child: MiuixButton(
                  label: '删除',
                  variant: MiuixButtonVariant.danger,
                  onTap: () => Navigator.of(context).pop('delete'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MiuixButton(
                  label: '保存',
                  onTap: () {
                    state.renameBond(widget.bondId, _name.text);
                    Navigator.of(context).pop('save');
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 已绑定设备卡片行：仅显示名称与信号值（MAC 在编辑弹窗中查看），右侧放置操作按钮。
class _BondInfoRow extends StatelessWidget {
  const _BondInfoRow({
    required this.name,
    required this.rssi,
    required this.connected,
    required this.selected,
    required this.trailing,
    required this.onTap,
    required this.onLongPress,
    required this.semanticLabel,
  });

  final String name;
  final int? rssi;
  final bool connected;
  final bool selected;
  final Widget trailing;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final Widget row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: <Widget>[
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: selected
                  ? colors.card
                  : connected
                      ? colors.primaryContainer
                      : colors.cardHigh,
              borderRadius: BorderRadius.circular(13),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.bluetooth_rounded,
              size: 22,
              color: connected ? colors.primary : colors.textSecondary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.type.headline2.copyWith(
                    color: colors.text,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (rssi != null) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    '$rssi dBm',
                    style: context.type.footnote1.copyWith(
                      color: colors.textTertiary,
                      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          trailing,
        ],
      ),
    );
    return MiuixPressable(
      semanticLabel: semanticLabel,
      onTap: onTap,
      onLongPress: onLongPress,
      selected: selected,
      pressedColor: colors.text.withValues(alpha: 0.06),
      child: row,
    );
  }
}

/// 已绑定卡片右侧连接/断开按钮：按下时明显缩放并变色反馈。
class _BondActionButton extends StatefulWidget {
  const _BondActionButton({
    required this.connected,
    required this.connecting,
    required this.enabled,
    required this.onTap,
  });

  final bool connected;
  final bool connecting;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_BondActionButton> createState() => _BondActionButtonState();
}

class _BondActionButtonState extends State<_BondActionButton> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bool connected = widget.connected;
    final bool loading = widget.connecting;
    final bool active = widget.enabled && !loading;
    final Color baseBackground = loading
        ? colors.primary
        : active
            ? (connected ? colors.error : colors.primary)
            : colors.cardHigh;
    final Color background = _pressed && active
        ? (connected
            ? Color.lerp(colors.error, Colors.black, 0.22)!
            : Color.lerp(colors.primary, colors.text, 0.22)!)
        : baseBackground;
    final Color foreground = loading
        ? colors.onPrimary
        : active
            ? colors.onPrimary
            : colors.disabledText;
    return Semantics(
      button: true,
      enabled: active,
      label: loading ? '连接中' : (connected ? '断开' : '连接'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active ? widget.onTap : null,
        onTapDown: active ? (_) => _setPressed(true) : null,
        onTapUp: active ? (_) => _setPressed(false) : null,
        onTapCancel: active ? () => _setPressed(false) : null,
        child: AnimatedScale(
          scale: _pressed && active ? 0.9 : 1.0,
          duration: MiuixTokens.pressDuration,
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: MiuixTokens.pressDuration,
            curve: Curves.easeOut,
            height: 34,
            constraints: const BoxConstraints(minWidth: 64),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(17),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (loading)
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: foreground),
                  )
                else
                  Icon(
                    connected ? Icons.link_off_rounded : Icons.link_rounded,
                    size: 15,
                    color: foreground,
                  ),
                const SizedBox(width: 5),
                Text(
                  connected ? '断开' : '连接',
                  style: context.type.body2.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 配对 BOOT 确认弹窗：配对请求被设备接受后展示，配对完成/取消时自动关闭。
class _PairBootDialog extends StatefulWidget {
  const _PairBootDialog({
    required this.controller,
    required this.deviceName,
  });

  final BondsController controller;
  final String deviceName;

  @override
  State<_PairBootDialog> createState() => _PairBootDialogState();
}

class _PairBootDialogState extends State<_PairBootDialog> {
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (_closing || !mounted) return;
    if (!widget.controller.awaitingBootConfirm || !widget.controller.pairingBusy) {
      _close();
    }
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  void _cancel() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop();
    unawaited(widget.controller.abortPairing());
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: colors.card,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 30),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 24, 18, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '按下设备 BOOT 按键确认配对',
                textAlign: TextAlign.center,
                style: context.type.title4.copyWith(color: colors.text),
              ),
              const SizedBox(height: 8),
              Text(
                '请在 10 秒内单击设备「${widget.deviceName}」的 BOOT 按键确认配对。',
                textAlign: TextAlign.center,
                style: context.type.footnote1.copyWith(color: colors.textSecondary),
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: MiuixPressable(
                      onTap: _cancel,
                      semanticLabel: '取消',
                      child: SizedBox(
                        height: 44,
                        child: Center(
                          child: Text(
                            '取消',
                            style: context.type.button.copyWith(color: colors.text),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: MiuixPressable(
                      onTap: _close,
                      semanticLabel: '确定',
                      child: SizedBox(
                        height: 44,
                        child: Center(
                          child: Text(
                            '确定',
                            style: context.type.button.copyWith(color: colors.primary),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
