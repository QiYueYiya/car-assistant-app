import 'package:material_ui/material_ui.dart';

import '../../app/app_routes.dart';
import '../../app/state/app_state.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_controls.dart';
import '../../shared/widgets/miuix/miuix_pressable.dart';

/// 设备信息行：车控/设备页头部卡片与配对子页设备卡片共用，展示名称、完整 MAC 与信号强度。
class DeviceInfoRow extends StatelessWidget {
  const DeviceInfoRow({
    super.key,
    required this.name,
    required this.mac,
    required this.rssi,
    this.connected = false,
    this.selected = false,
    this.icon = Icons.bluetooth_rounded,
    this.iconSize = 44,
    this.iconRadius = 14,
    this.badge,
    this.badgeColor,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.semanticLabel,
  });

  final String name;
  final String mac;
  final int? rssi;
  final bool connected;
  final bool selected;
  final IconData icon;
  final double iconSize;
  final double iconRadius;
  final String? badge;
  final Color? badgeColor;

  /// 卡片右侧附加操作（例如连接 / 断开按钮）。
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final Widget row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: <Widget>[
          Container(
            width: iconSize,
            height: iconSize,
            decoration: BoxDecoration(
              color: selected
                  ? colors.card
                  : connected
                      ? colors.primaryContainer
                      : colors.cardHigh,
              borderRadius: BorderRadius.circular(iconRadius),
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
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
                const SizedBox(height: 2),
                Text(
                  mac,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.type.footnote1.copyWith(
                    color: colors.textTertiary,
                    fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
                if ((badge != null && badge!.isNotEmpty) || rssi != null) ...<Widget>[
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      if (badge != null && badge!.isNotEmpty)
                        Text(
                          badge!,
                          style: context.type.footnote2.copyWith(color: badgeColor ?? colors.primary),
                        ),
                      if (badge != null && badge!.isNotEmpty && rssi != null) const SizedBox(width: 8),
                      if (rssi != null)
                        Text(
                          '$rssi dBm',
                          style: context.type.footnote2.copyWith(
                            color: colors.textTertiary,
                            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...<Widget>[
            const SizedBox(width: 10),
            trailing!,
          ],
        ],
      ),
    );
    if (onTap == null && onLongPress == null) return row;
    return MiuixPressable(
      semanticLabel: semanticLabel ?? name,
      onTap: onTap,
      onLongPress: onLongPress,
      selected: selected,
      pressedColor: colors.text.withValues(alpha: 0.06),
      child: row,
    );
  }
}

/// 设备头部卡片：车控页与设备页共用，沿用 MIUIX 卡片（16dp 圆角、卡片底色、无边框），
/// 图标 + 连接状态 + 设备名 + 实时信号强度/引导语 + 箭头，点击进入配对子页。
class DeviceHeaderCard extends StatelessWidget {
  const DeviceHeaderCard({super.key});

  void _openPairPage(BuildContext context) {
    pushAppPage(context, AppPage.bindingList);
  }

  @override
  Widget build(BuildContext context) {
    // 仅监听连接与配对控制器，不订阅整体 AppState。
    final AppState state = AppScope.read(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        state.connectionController,
        state.bondsController,
      ]),
      builder: (BuildContext context, Widget? _) => _buildCard(context, state),
    );
  }

  Widget _buildCard(BuildContext context, AppState state) {
    final colors = context.colors;
    final bool connected = state.deviceConnected;
    final String title = connected
        ? (state.bleName.isEmpty ? '已连接设备' : state.bleName)
        : '未连接设备';
    final int? rssi = connected ? state.rssi : null;
    final String subtitle = connected
        ? (rssi == null ? '信号强度获取中…' : '信号强度 $rssi dBm')
        : '点击进入配对页面';

    return MiuixCard(
      child: MiuixPressable(
        onTap: () => _openPairPage(context),
        semanticLabel: '设备',
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
          child: Row(
            children: <Widget>[
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: connected ? colors.primaryContainer : colors.cardHigh,
                  borderRadius: BorderRadius.circular(MiuixTokens.radiusIconBox),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.bluetooth_rounded,
                  size: 24,
                  color: connected ? colors.primary : colors.textTertiary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        MiuixStatusDot(active: connected, size: 6),
                        const SizedBox(width: 6),
                        Text(
                          connected ? '已连接' : '未连接',
                          style: context.type.footnote2.copyWith(
                            color: connected ? colors.primary : colors.textTertiary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.type.headline1.copyWith(color: colors.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.type.footnote1.copyWith(
                        color: connected && rssi != null ? colors.textSecondary : colors.textTertiary,
                        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, size: 20, color: colors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
