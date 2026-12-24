import 'package:material_ui/material_ui.dart';

import '../../app/state/app_state.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_controls.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';
import '../../shared/widgets/miuix/miuix_pressable.dart';
import '../../shared/widgets/device_header_card.dart';

/// Tab 1 · 车控：设备头部卡（点击进入配对子页）+ 控车卡（锁态、解锁/上锁大图标一行、四个功能入口一行）。
class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  String _formatStayRemaining(int seconds) {
    final int h = seconds ~/ 3600;
    final int m = (seconds % 3600) ~/ 60;
    final int s = seconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    if (h > 0) return '$h 小时 ${two(m)} 分';
    return '${two(m)}:${two(s)}';
  }

  String _stayErrorText(String code) => switch (code) {
        'invalid_stay_minutes' => '驻留时长无效',
        'busy' => '设备忙碌，请稍后再试',
        'not_ready' => '设备未就绪',
        'ota_busy' => 'OTA 升级中，暂不可用',
        '' => '操作失败',
        _ => code,
      };

  Future<void> _pickStay(BuildContext context, AppState state) async {
    if (state.stayActive) {
      final bool? ok = await showMiuixDialog(
        context: context,
        title: '结束临时驻留',
        message: '结束后需重新靠近才会触发自动解锁或锁车。',
        confirmLabel: '结束驻留',
      );
      if (ok != true) return;
      final bool done = await state.setStay(false);
      if (context.mounted) {
        showMiuixSnackBar(context, done ? '临时驻留已结束' : _stayErrorText(state.lastResult));
      }
      return;
    }
    final int? minutes = await showMiuixHourMinutePicker(
      context: context,
      title: '驻留时长',
      minutes: state.stayMinutes,
    );
    if (minutes == null) return;
    final bool started = await state.setStay(true, minutes: minutes);
    if (context.mounted) {
      showMiuixSnackBar(context, started ? '临时驻留已开启' : _stayErrorText(state.lastResult));
    }
  }

  @override
  Widget build(BuildContext context) {
    // 仅监听控车、连接与配对控制器，不订阅整体 AppState。
    final AppState state = AppScope.read(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        state.controlController,
        state.connectionController,
        state.bondsController,
      ]),
      builder: (BuildContext context, Widget? _) => _buildPage(context, state),
    );
  }

  Widget _buildPage(BuildContext context, AppState state) {
    final colors = context.colors;
    final LockPhase phase = state.lockPhase;
    final bool connected = state.bleConnected || phase != LockPhase.unknown;
    final String stateText = switch (phase) {
      LockPhase.unknown => connected ? '在线' : '未连接',
      LockPhase.unlocked => '已解锁',
      LockPhase.locked => '已上锁',
      LockPhase.busy => '执行中',
    };
    final bool unlocked = phase == LockPhase.unlocked;
    final bool busy = phase == LockPhase.busy;
    final bool actionsDisabled = busy || !connected;

    return Column(
      children: <Widget>[
        MiuixLargeTopAppBar(title: '车控', trailing: MiuixStatusDot(active: state.anyConnected)),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              MiuixTokens.pagePadding,
              2,
              MiuixTokens.pagePadding,
              MiuixTokens.pagePadding,
            ),
            children: <Widget>[
              const DeviceHeaderCard(),
              MiuixCard(
                child: Column(
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 26, 16, 0),
                      child: Column(
                        children: <Widget>[
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: connected ? colors.primaryContainer : colors.cardHigh,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              unlocked ? Icons.lock_open_rounded : Icons.lock_rounded,
                              size: 28,
                              color: connected ? colors.primary : colors.textTertiary,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(stateText, style: context.type.title3.copyWith(color: colors.text)),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: _PrimaryAction(
                              label: '解锁',
                              icon: Icons.lock_open_rounded,
                              onTap: actionsDisabled ? null : state.unlock,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _PrimaryAction(
                              label: '上锁',
                              icon: Icons.lock_rounded,
                              onTap: actionsDisabled ? null : state.lock,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 20, 16, 0),
                      child: MiuixDivider(indent: 0),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: _ActionEntry(
                              label: '空调',
                              icon: Icons.ac_unit_rounded,
                              foreground: colors.primary,
                              background: colors.primaryContainer,
                              onTap: () async {
                                await state.quickAction('ac');
                                if (context.mounted) {
                                  showMiuixSnackBar(context, controlResultText(state.lastResult));
                                }
                              },
                            ),
                          ),
                          Expanded(
                            child: _ActionEntry(
                              label: '熄火',
                              icon: Icons.power_settings_new_rounded,
                              foreground: colors.orange,
                              background: colors.orangeContainer,
                              onTap: () async {
                                await state.quickAction('power_off');
                                if (context.mounted) {
                                  showMiuixSnackBar(context, controlResultText(state.lastResult));
                                }
                              },
                            ),
                          ),
                          Expanded(
                            child: _ActionEntry(
                              label: '关窗',
                              icon: Icons.window_rounded,
                              foreground: colors.teal,
                              background: colors.tealContainer,
                              onTap: () async {
                                await state.quickAction('close_windows');
                                if (context.mounted) {
                                  showMiuixSnackBar(context, controlResultText(state.lastResult));
                                }
                              },
                            ),
                          ),
                          Expanded(
                            child: _ActionEntry(
                              label: '开后备箱',
                              icon: Icons.luggage_rounded,
                              foreground: colors.purple,
                              background: colors.purpleContainer,
                              onTap: () async {
                                await state.quickAction('trunk');
                                if (context.mounted) {
                                  showMiuixSnackBar(context, controlResultText(state.lastResult));
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const MiuixDivider(),
                    MiuixPreferenceRow(
                      title: state.stayActive ? '临时驻留中' : '临时驻留',
                      value: state.stayBusy
                          ? '处理中…'
                          : state.stayActive
                              ? '剩余 ${_formatStayRemaining(state.stayRemainingSec)}'
                              : '暂停自动解锁 / 锁车',
                      trailing: Icon(Icons.chevron_right_rounded, size: 20, color: colors.textTertiary),
                      onTap: connected && !state.stayBusy ? () => _pickStay(context, state) : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PrimaryAction extends StatelessWidget {
  const _PrimaryAction({required this.label, required this.icon, this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bool enabled = onTap != null;
    return MiuixPressable(
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: 72,
        decoration: BoxDecoration(
          color: enabled ? colors.primary : colors.disabledPrimary,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon, size: 28, color: enabled ? colors.onPrimary : colors.card),
            const SizedBox(height: 6),
            Text(
              label,
              style: context.type.footnote1.copyWith(
                color: enabled ? colors.onPrimary : colors.card,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionEntry extends StatelessWidget {
  const _ActionEntry({
    required this.label,
    required this.icon,
    required this.foreground,
    required this.background,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color foreground;
  final Color background;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MiuixPressable(
      onTap: onTap,
      semanticLabel: label,
      child: Column(
        children: <Widget>[
          MiuixIconBox(
            icon: icon,
            foreground: foreground,
            background: background,
            size: MiuixTokens.actionIconBoxSize,
            iconSize: 22,
            radius: MiuixTokens.radiusIconBox,
          ),
          const SizedBox(height: 8),
          Text(label, style: context.type.footnote1.copyWith(color: context.colors.text)),
        ],
      ),
    );
  }
}
