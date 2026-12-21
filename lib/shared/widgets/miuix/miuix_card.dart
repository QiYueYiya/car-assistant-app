import 'package:material_ui/material_ui.dart';

import '../../../app/theme/miuix_tokens.dart';
import '../../../app/theme/theme_controller.dart';
import 'miuix_controls.dart';
import 'miuix_pressable.dart';

/// 16dp 圆角卡片，背景取 surfaceContainer，不使用阴影。
class MiuixCard extends StatelessWidget {
  const MiuixCard({
    super.key,
    required this.child,
    this.margin = const EdgeInsets.only(bottom: MiuixTokens.cardGap),
  });

  final Widget child;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(MiuixTokens.radiusCard),
        child: ColoredBox(
          color: context.colors.card,
          child: child,
        ),
      ),
    );
  }
}

class MiuixDivider extends StatelessWidget {
  const MiuixDivider({super.key, this.indent = MiuixTokens.rowPadding});

  final double indent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: indent),
      child: SizedBox(
        height: 1,
        child: ColoredBox(color: context.colors.divider),
      ),
    );
  }
}

class MiuixSmallTitle extends StatelessWidget {
  const MiuixSmallTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Text(
        title,
        style: context.type.subtitle.copyWith(color: context.colors.textSecondary),
      ),
    );
  }
}

/// 通用设置行：最小高 56dp、左右 16dp；可选 leading / value / trailing。
class MiuixPreferenceRow extends StatelessWidget {
  const MiuixPreferenceRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.value,
    this.trailing,
    this.onTap,
    this.minHeight = MiuixTokens.rowMinHeight,
    this.semanticLabel,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final double minHeight;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final Widget row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: MiuixTokens.rowPadding),
        child: Row(
          children: <Widget>[
            if (leading != null) ...<Widget>[leading!, const SizedBox(width: 12)],
            Expanded(
              child: subtitle == null
                  ? Text(
                      title,
                      style: context.type.body1.copyWith(color: context.colors.text),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          title,
                          style: context.type.body1.copyWith(color: context.colors.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: context.type.footnote1.copyWith(color: context.colors.textTertiary),
                        ),
                      ],
                    ),
            ),
            if (value != null) ...<Widget>[
              const SizedBox(width: 8),
              Text(value!, style: context.type.body2.copyWith(color: context.colors.textTertiary)),
            ],
            if (trailing != null) ...<Widget>[const SizedBox(width: 8), trailing!],
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return MiuixPressable(onTap: onTap, semanticLabel: semanticLabel ?? title, child: row);
  }
}

/// 导航行：图标底 + 标题 + 值 + 箭头。
class MiuixArrowPreference extends StatelessWidget {
  const MiuixArrowPreference({
    super.key,
    required this.title,
    required this.icon,
    required this.iconForeground,
    required this.iconBackground,
    this.value,
    this.onTap,
  });

  final String title;
  final IconData icon;
  final Color iconForeground;
  final Color iconBackground;
  final String? value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return MiuixPreferenceRow(
      title: title,
      leading: MiuixIconBox(icon: icon, foreground: iconForeground, background: iconBackground),
      value: value,
      trailing: Icon(Icons.chevron_right_rounded, size: 20, color: context.colors.textTertiary),
      onTap: onTap,
    );
  }
}

/// 缩进子项开关行：用于父开关下的从属选项（如靠近解锁 → 解锁开空调）。
class MiuixSubPreference extends StatelessWidget {
  const MiuixSubPreference({
    super.key,
    required this.title,
    required this.value,
    this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return MiuixPreferenceRow(
      title: title,
      minHeight: 48,
      semanticLabel: title,
      trailing: MiuixSwitch(
        value: value,
        onChanged: onChanged,
        semanticLabel: title,
      ),
      onTap: onChanged == null ? null : () => onChanged!(!value),
    );
  }
}

/// 开关行：整行可点，点击切换；onChanged 为空时禁用。
class MiuixSwitchPreference extends StatelessWidget {
  const MiuixSwitchPreference({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return MiuixPreferenceRow(
      title: title,
      subtitle: subtitle,
      trailing: MiuixSwitch(
        value: value,
        onChanged: onChanged,
        semanticLabel: title,
      ),
      onTap: onChanged == null ? null : () => onChanged!(!value),
      semanticLabel: title,
    );
  }
}
