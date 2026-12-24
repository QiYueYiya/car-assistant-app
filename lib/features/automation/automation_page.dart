import 'package:material_ui/material_ui.dart';

import '../../app/state/app_state.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';

/// 自动二级页：总开关、靠近操作、远离操作、灵敏度与采样、时间限制分组卡片，改动即整包提交。
class AutomationPage extends StatelessWidget {
  const AutomationPage({super.key});

  Future<void> _pickWheel(
    BuildContext context,
    AppState state, {
    required String title,
    required int min,
    required int max,
    required int value,
    String unit = '',
    bool reversed = false,
    int step = 1,
    required AutoConfig Function(AutoConfig config, int value) apply,
  }) async {
    final int? picked = await showMiuixWheelPicker(
      context: context,
      title: title,
      min: min,
      max: max,
      value: value,
      unit: unit,
      reversed: reversed,
      step: step,
    );
    if (picked == null) return;
    state.updateAutoWith((AutoConfig config) => apply(config, picked));
  }

  Future<bool> _confirmEnable(
    BuildContext context, {
    required String title,
    required String message,
  }) async {
    final bool? ok = await showMiuixDialog(
      context: context,
      title: title,
      message: message,
      confirmLabel: '开启',
    );
    return ok == true;
  }

  Future<void> _setAutoEnabled(BuildContext context, AppState state, bool value) async {
    if (value) {
      final bool ok = await _confirmEnable(
        context,
        title: '开启自动控车',
        message: '开启后设备将根据蓝牙信号强度自动执行解锁/锁车等动作，请确保车辆周边环境安全并了解误触发风险。',
      );
      if (!ok) return;
    }
    await state.updateAutoWith((AutoConfig c) => c.copyWith(autoEnabled: value));
  }

  Future<void> _setAutoUnlock(BuildContext context, AppState state, bool value) async {
    if (value) {
      final bool ok = await _confirmEnable(
        context,
        title: '开启自动解锁',
        message: '携带钥匙靠近车辆到设定距离将自动解锁，可能因信号波动提前触发，确认开启？',
      );
      if (!ok) return;
    }
    await state.updateAutoWith(
      (AutoConfig c) => c.copyWith(autoUnlock: value, unlockAc: value ? c.unlockAc : false),
    );
  }

  Future<void> _setAutoLock(BuildContext context, AppState state, bool value) async {
    if (value) {
      final bool ok = await _confirmEnable(
        context,
        title: '开启自动锁车',
        message: '携带钥匙远离车辆到设定距离将自动锁车，离开前请确认车辆已熄火且车内无人员滞留，确认开启？',
      );
      if (!ok) return;
    }
    await state.updateAutoWith((AutoConfig c) => c.copyWith(autoLock: value));
  }

  @override
  Widget build(BuildContext context) {
    // 仅监听自动化配置与临时驻留状态，不订阅整体 AppState。
    final AppState state = AppScope.read(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[state.autoController, state.stayRevision]),
      builder: (BuildContext context, Widget? _) => _buildPage(context, state),
    );
  }

  Widget _buildPage(BuildContext context, AppState state) {
    final colors = context.colors;
    final AutoConfig c = state.autoConfig;
    final Icon chevron = Icon(Icons.chevron_right_rounded, size: 20, color: colors.textTertiary);

    return MiuixScaffold(
      body: Column(
        children: <Widget>[
          MiuixSmallTopAppBar(
            title: '自动',
            onBack: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                MiuixTokens.pagePadding,
                4,
                MiuixTokens.pagePadding,
                24,
              ),
              children: <Widget>[
                if (state.stayActive) ...<Widget>[
                  MiuixCard(
                    child: SizedBox(
                      height: 48,
                      child: Center(
                        child: Text(
                          '临时驻留中，自动控车已暂停',
                          style: context.type.footnote1.copyWith(color: colors.orange),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
                MiuixCard(
                  child: MiuixSwitchPreference(
                    title: '总开关',
                    value: c.autoEnabled,
                    onChanged: (bool v) => _setAutoEnabled(context, state, v),
                  ),
                ),
                const MiuixSmallTitle('靠近操作'),
                MiuixCard(
                  child: Column(
                    children: <Widget>[
                      MiuixSwitchPreference(
                        title: '解锁',
                        value: c.autoUnlock,
                        onChanged: (bool v) => _setAutoUnlock(context, state, v),
                      ),
                      const MiuixDivider(),
                      MiuixSwitchPreference(
                        title: '开空调',
                        value: c.unlockAc,
                        onChanged: c.autoUnlock
                            ? (bool v) => state.updateAutoWith((AutoConfig cfg) => cfg.copyWith(unlockAc: v))
                            : null,
                      ),
                    ],
                  ),
                ),
                const MiuixSmallTitle('远离操作'),
                MiuixCard(
                  child: Column(
                    children: <Widget>[
                      MiuixSwitchPreference(
                        title: '锁车',
                        value: c.autoLock,
                        onChanged: (bool v) => _setAutoLock(context, state, v),
                      ),
                      const MiuixDivider(),
                      MiuixSwitchPreference(
                        title: '关窗',
                        value: c.lockCloseWindows,
                        onChanged: c.autoLock
                            ? (bool v) => state.updateAutoWith((AutoConfig cfg) => cfg.copyWith(lockCloseWindows: v))
                            : null,
                      ),
                      const MiuixDivider(),
                      MiuixSwitchPreference(
                        title: '熄火',
                        value: c.lockPowerOff,
                        onChanged: c.autoLock
                            ? (bool v) => state.updateAutoWith((AutoConfig cfg) => cfg.copyWith(lockPowerOff: v))
                            : null,
                      ),
                    ],
                  ),
                ),
                const MiuixSmallTitle('灵敏度与采样'),
                MiuixCard(
                  child: Column(
                    children: <Widget>[
                      MiuixPreferenceRow(
                        title: '靠近灵敏度',
                        value: '${c.near} dBm',
                        trailing: chevron,
                        onTap: () => _pickWheel(
                          context,
                          state,
                          title: '靠近灵敏度',
                          min: -100,
                          max: -20,
                          value: c.near,
                          unit: 'dBm',
                          reversed: true,
                          apply: (AutoConfig config, int v) => config.withThresholds(near: v),
                        ),
                      ),
                      const MiuixDivider(),
                      MiuixPreferenceRow(
                        title: '远离灵敏度',
                        value: '${c.far} dBm',
                        trailing: chevron,
                        onTap: () => _pickWheel(
                          context,
                          state,
                          title: '远离灵敏度',
                          min: -110,
                          max: -1,
                          value: c.far,
                          unit: 'dBm',
                          reversed: true,
                          apply: (AutoConfig config, int v) => config.withThresholds(far: v),
                        ),
                      ),
                      const MiuixDivider(),
                      MiuixPreferenceRow(
                        title: '靠近采样',
                        value: '${c.nearSamples} 次',
                        trailing: chevron,
                        onTap: () => _pickWheel(
                          context,
                          state,
                          title: '靠近采样',
                          min: 1,
                          max: 3,
                          value: c.nearSamples,
                          unit: '次',
                          apply: (AutoConfig config, int v) => config.copyWith(nearSamples: v),
                        ),
                      ),
                      const MiuixDivider(),
                      MiuixPreferenceRow(
                        title: '远离采样',
                        value: '${c.farSamples} 次',
                        trailing: chevron,
                        onTap: () => _pickWheel(
                          context,
                          state,
                          title: '远离采样',
                          min: 1,
                          max: 3,
                          value: c.farSamples,
                          unit: '次',
                          apply: (AutoConfig config, int v) => config.copyWith(farSamples: v),
                        ),
                      ),
                    ],
                  ),
                ),
                const MiuixSmallTitle('时间限制'),
                MiuixCard(
                  child: Column(
                    children: <Widget>[
                      MiuixPreferenceRow(
                        title: '联动间隔',
                        value: '${c.lockStepMs} 毫秒',
                        trailing: chevron,
                        onTap: () => _pickWheel(
                          context,
                          state,
                          title: '联动间隔',
                          min: 0,
                          max: 3000,
                          step: 100,
                          value: c.lockStepMs,
                          unit: '毫秒',
                          apply: (AutoConfig config, int v) => config.copyWith(lockStepMs: v),
                        ),
                      ),
                      const MiuixDivider(),
                      MiuixPreferenceRow(
                        title: '动作间隔',
                        value: '${c.cooldown} 秒',
                        trailing: chevron,
                        onTap: () => _pickWheel(
                          context,
                          state,
                          title: '动作间隔',
                          min: 5,
                          max: 3600,
                          value: c.cooldown,
                          unit: '秒',
                          apply: (AutoConfig config, int v) => config.copyWith(cooldown: v),
                        ),
                      ),
                      const MiuixDivider(),
                      MiuixPreferenceRow(
                        title: '失联判定',
                        value: '${c.timeout} 秒',
                        trailing: chevron,
                        onTap: () => _pickWheel(
                          context,
                          state,
                          title: '失联判定',
                          min: 8,
                          max: 300,
                          value: c.timeout,
                          unit: '秒',
                          apply: (AutoConfig config, int v) => config.copyWith(timeout: v),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
