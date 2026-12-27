import 'package:material_ui/material_ui.dart';

import '../../app/app_info.dart';
import '../../app/app_routes.dart';
import '../../app/state/app_state.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../core/update/app_update_errors.dart';
import '../../core/update/app_update_service.dart';
import '../../shared/widgets/device_header_card.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_controls.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';
import 'app_update_sheet.dart';

/// Tab 3 · 设备：设备头部卡（名称 / MAC / 信号，点击进入配对子页）、固件/自动/命令/系统同卡、主题/日志/关于同卡。
class DevicesPage extends StatelessWidget {
  const DevicesPage({super.key});

  /// 未连接设备时禁止进入配置/固件页，弹窗引导用户前往配对页连接设备。
  Future<void> _openGuarded(
    BuildContext context,
    AppState state, {
    required String pageName,
    required AppPage page,
  }) async {
    if (!state.deviceConnected) {
      final bool? go = await showMiuixDialog(
        context: context,
        title: '请连接设备',
        message: '请先连接设备后再进入$pageName页。',
        confirmLabel: '去连接',
      );
      if (go == true && context.mounted) {
        await pushAppPage(context, AppPage.bindingList);
      }
      return;
    }
    await pushAppPage(context, page);
  }

  Future<void> _pickTheme(BuildContext context, AppState state) async {
    final AppThemeMode? picked = await showMiuixOptionSheet<AppThemeMode>(
      context: context,
      title: '主题',
      selected: state.theme.mode,
      options: const <MiuixOption<AppThemeMode>>[
        MiuixOption(
          label: '跟随系统',
          value: AppThemeMode.system,
          icon: Icons.brightness_auto_rounded,
        ),
        MiuixOption(
          label: '浅色模式',
          value: AppThemeMode.light,
          icon: Icons.light_mode_outlined,
        ),
        MiuixOption(
          label: '深色模式',
          value: AppThemeMode.dark,
          icon: Icons.dark_mode_outlined,
        ),
      ],
    );
    if (picked != null) state.theme.setMode(picked);
  }

  Future<void> _checkAppUpdate(BuildContext context, AppState state) async {
    if (state.appUpdateController.checking) return;
    final AppReleaseInfo? release = await state.appUpdateController.checkForUpdate();
    if (!context.mounted) return;
    final String? errorCode = state.appUpdateController.errorCode;
    if (errorCode != null) {
      showMiuixSnackBar(context, appUpdateErrorLabel(errorCode));
      return;
    }
    if (release == null) {
      showMiuixSnackBar(context, '已是最新版本');
      return;
    }
    await showMiuixBottomSheet<void>(
      context: context,
      builder: (BuildContext sheetContext) => AppUpdateSheet(release: release),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 仅监听自动配置、连接与配对控制器及主题，不订阅整体 AppState。
    final AppState state = AppScope.read(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        state.autoController,
        state.connectionController,
        state.bondsController,
        state.appUpdateController,
        state.theme,
      ]),
      builder: (BuildContext context, Widget? _) => _buildPage(context, state),
    );
  }

  Widget _buildPage(BuildContext context, AppState state) {
    final colors = context.colors;
    final bool autoOn =
        state.autoConfig.autoEnabled && (state.autoConfig.autoUnlock || state.autoConfig.autoLock);
    final bool connected = state.deviceConnected;

    return Column(
      children: <Widget>[
        MiuixLargeTopAppBar(title: '设备', trailing: MiuixStatusDot(active: state.anyConnected)),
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
                    MiuixArrowPreference(
                      title: 'USB 刷写',
                      icon: Icons.usb_rounded,
                      iconForeground: colors.teal,
                      iconBackground: colors.tealContainer,
                      value: 'OTG 直刷固件',
                      onTap: () => pushAppPage(context, AppPage.usbFlash),
                    ),
                    const MiuixDivider(indent: 64),
                    MiuixArrowPreference(
                      title: '固件',
                      icon: Icons.memory_rounded,
                      iconForeground: colors.teal,
                      iconBackground: colors.tealContainer,
                      value: connected ? (state.version.isEmpty ? '—' : state.version) : '请连接设备',
                      onTap: () => _openGuarded(
                        context,
                        state,
                        pageName: '固件',
                        page: AppPage.ota,
                      ),
                    ),
                    const MiuixDivider(indent: 64),
                    MiuixArrowPreference(
                      title: '自动',
                      icon: Icons.tune_rounded,
                      iconForeground: colors.orange,
                      iconBackground: colors.orangeContainer,
                      value: connected ? (autoOn ? '开' : '关') : '请连接设备',
                      onTap: () => _openGuarded(
                        context,
                        state,
                        pageName: '自动',
                        page: AppPage.automation,
                      ),
                    ),
                    const MiuixDivider(indent: 64),
                    MiuixArrowPreference(
                      title: '命令',
                      icon: Icons.power_settings_new_rounded,
                      iconForeground: colors.primary,
                      iconBackground: colors.primaryContainer,
                      value: connected ? null : '请连接设备',
                      onTap: () => _openGuarded(
                        context,
                        state,
                        pageName: '命令',
                        page: AppPage.command,
                      ),
                    ),
                    const MiuixDivider(indent: 64),
                    MiuixArrowPreference(
                      title: '系统',
                      icon: Icons.settings_rounded,
                      iconForeground: colors.textSecondary,
                      iconBackground: colors.cardHigh,
                      value: connected ? null : '请连接设备',
                      onTap: () => _openGuarded(
                        context,
                        state,
                        pageName: '系统',
                        page: AppPage.system,
                      ),
                    ),
                  ],
                ),
              ),
              MiuixCard(
                child: Column(
                  children: <Widget>[
                    MiuixArrowPreference(
                      title: '主题',
                      icon: Icons.brightness_6_outlined,
                      iconForeground: colors.primary,
                      iconBackground: colors.primaryContainer,
                      value: state.theme.label,
                      onTap: () => _pickTheme(context, state),
                    ),
                    const MiuixDivider(indent: 64),
                    MiuixArrowPreference(
                      title: '日志',
                      icon: Icons.article_outlined,
                      iconForeground: colors.purple,
                      iconBackground: colors.purpleContainer,
                      onTap: () => pushAppPage(context, AppPage.logs),
                    ),
                  ],
                ),
              ),
              MiuixCard(
                child: Column(
                  children: <Widget>[
                    MiuixArrowPreference(
                      title: '更新',
                      icon: Icons.system_update_alt_rounded,
                      iconForeground: colors.primary,
                      iconBackground: colors.primaryContainer,
                      value: state.appUpdateController.checking ? '检查中…' : kAppVersion,
                      onTap: state.appUpdateController.checking
                          ? null
                          : () => _checkAppUpdate(context, state),
                    ),
                    const MiuixDivider(indent: 64),
                    MiuixArrowPreference(
                      title: '关于',
                      icon: Icons.info_outline_rounded,
                      iconForeground: colors.textSecondary,
                      iconBackground: colors.cardHigh,
                      onTap: () => pushAppPage(context, AppPage.about),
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
