import 'package:material_ui/material_ui.dart';

import '../../../app/theme/theme_controller.dart';
import 'miuix_pressable.dart';

enum MiuixButtonVariant { primary, secondary, danger }

/// 48dp 胶囊按钮：primary / secondary / danger，禁用态取 disabledPrimary。
class MiuixButton extends StatelessWidget {
  const MiuixButton({
    super.key,
    required this.label,
    this.onTap,
    this.variant = MiuixButtonVariant.primary,
    this.expanded = true,
    this.height = 48,
  });

  final String label;
  final VoidCallback? onTap;
  final MiuixButtonVariant variant;
  final bool expanded;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bool enabled = onTap != null;
    final Color background = switch (variant) {
      MiuixButtonVariant.primary => enabled ? colors.primary : colors.disabledPrimary,
      MiuixButtonVariant.secondary => enabled ? colors.secondary : colors.cardHigh,
      MiuixButtonVariant.danger => enabled ? colors.error : colors.disabledPrimary,
    };
    final Color foreground = switch (variant) {
      MiuixButtonVariant.primary => enabled ? colors.onPrimary : colors.card,
      MiuixButtonVariant.secondary => enabled ? colors.text : colors.disabledText,
      MiuixButtonVariant.danger => colors.onPrimary,
    };
    final Widget button = MiuixPressable(
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        height: height,
        width: expanded ? double.infinity : null,
        padding: expanded ? null : const EdgeInsets.symmetric(horizontal: 24),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: context.type.button.copyWith(color: foreground),
        ),
      ),
    );
    return button;
  }
}

/// 40dp 图标按钮：普通态透明底，soft 态 cardHigh 底 + 12dp 圆角。
class MiuixIconButton extends StatelessWidget {
  const MiuixIconButton({
    super.key,
    required this.icon,
    this.onTap,
    this.tooltip,
    this.soft = false,
    this.size = 40,
    this.iconSize = 24,
    this.color,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool soft;
  final double size;
  final double iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: tooltip ?? '',
      child: MiuixPressable(
        onTap: onTap,
        semanticLabel: tooltip,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: soft ? colors.cardHigh : Colors.transparent,
            borderRadius: BorderRadius.circular(soft ? 12 : 999),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: iconSize, color: color ?? colors.text),
        ),
      ),
    );
  }
}

/// MIUIX 开关：52×32dp 轨道 + 28dp 白色滑块。
class MiuixSwitch extends StatelessWidget {
  const MiuixSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bool enabled = onChanged != null;
    final Color track = value
        ? (enabled ? colors.primary : colors.disabledPrimary)
        : colors.secondary;
    return Semantics(
      toggled: value,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: SizedBox(
          width: 52,
          height: 32,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              color: track,
              borderRadius: BorderRadius.circular(16),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF),
                    shape: BoxShape.circle,
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: const Color(0x33000000),
                        blurRadius: 3,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 状态圆点：在线绿 / 配对橙 / 中性描边。
class MiuixStatusDot extends StatelessWidget {
  const MiuixStatusDot({super.key, this.active = false, this.orange = false, this.size = 8});

  final bool active;
  final bool orange;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final Color color = orange ? colors.orange : (active ? colors.green : colors.outline);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// 功能图标底：36/42dp 圆角方块，浅色容器 + 前景色。
class MiuixIconBox extends StatelessWidget {
  const MiuixIconBox({
    super.key,
    required this.icon,
    required this.foreground,
    required this.background,
    this.size = 36,
    this.iconSize = 20,
    this.radius = 11,
  });

  final IconData icon;
  final Color foreground;
  final Color background;
  final double size;
  final double iconSize;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(radius)),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: foreground),
    );
  }
}
