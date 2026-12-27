import 'package:material_ui/material_ui.dart';

import '../../app/state/app_state.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';

/// 命令二级页：熄火命令与关窗命令二选一，同时作用于车控快捷操作与自动化。
class CommandPage extends StatelessWidget {
  const CommandPage({super.key});

  Future<void> _pickOption(
    BuildContext context,
    AppState state, {
    required String title,
    required IconData icon,
    required List<int> values,
    required int selected,
    required String Function(int value) label,
    required AutoConfig Function(AutoConfig config, int value) apply,
  }) async {
    final int? picked = await showMiuixOptionSheet<int>(
      context: context,
      title: title,
      options: values
          .map(
            (int v) => MiuixOption<int>(label: label(v), value: v, icon: icon),
          )
          .toList(),
      selected: selected,
    );
    if (picked == null) return;
    state.updateAutoWith((AutoConfig current) => apply(current, picked));
  }

  @override
  Widget build(BuildContext context) {
    // 仅监听自动化配置控制器，不订阅整体 AppState。
    final AppState state = AppScope.read(context);
    return ListenableBuilder(
      listenable: state.autoController,
      builder: (BuildContext context, Widget? _) => _buildPage(context, state),
    );
  }

  Widget _buildPage(BuildContext context, AppState state) {
    final colors = context.colors;
    final AutoConfig c = state.autoConfig;
    final Icon chevron = Icon(
      Icons.chevron_right_rounded,
      size: 20,
      color: colors.textTertiary,
    );

    return MiuixScaffold(
      body: Column(
        children: <Widget>[
          MiuixSmallTopAppBar(
            title: '命令',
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
                MiuixCard(
                  child: Column(
                    children: <Widget>[
                      MiuixPreferenceRow(
                        title: '熄火命令',
                        value: c.powerCmd == 0x08 ? '默认(0x08)' : '备选(0x09)',
                        trailing: chevron,
                        onTap: () => _pickOption(
                          context,
                          state,
                          title: '熄火命令',
                          icon: Icons.power_settings_new_rounded,
                          values: const <int>[0x08, 0x09],
                          selected: c.powerCmd,
                          label: (int v) => v == 0x08 ? '默认(0x08)' : '备选(0x09)',
                          apply: (AutoConfig config, int v) =>
                              config.copyWith(powerCmd: v),
                        ),
                      ),
                      const MiuixDivider(),
                      MiuixPreferenceRow(
                        title: '关窗命令',
                        value: c.windowCmd == 0x0C ? '默认(0x0C)' : '备选(0x0B)',
                        trailing: chevron,
                        onTap: () => _pickOption(
                          context,
                          state,
                          title: '关窗命令',
                          icon: Icons.window_rounded,
                          values: const <int>[0x0C, 0x0B],
                          selected: c.windowCmd,
                          label: (int v) => v == 0x0C ? '默认(0x0C)' : '备选(0x0B)',
                          apply: (AutoConfig config, int v) =>
                              config.copyWith(windowCmd: v),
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
