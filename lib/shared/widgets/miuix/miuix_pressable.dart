import 'package:material_ui/material_ui.dart';

import '../../../app/theme/miuix_tokens.dart';

/// 统一按压反馈：scale(0.96) + 180ms 回弹，不依赖水波纹。
class MiuixPressable extends StatefulWidget {
  const MiuixPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.semanticLabel,
    this.selected,
    this.behavior = HitTestBehavior.opaque,
    this.pressedColor,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;
  final bool? selected;
  final HitTestBehavior behavior;

  /// 按下时叠加的反馈颜色（为空时仅保留缩放反馈）。
  final Color? pressedColor;

  @override
  State<MiuixPressable> createState() => _MiuixPressableState();
}

class _MiuixPressableState extends State<MiuixPressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onTap != null || widget.onLongPress != null;
    Widget content = AnimatedScale(
      scale: _pressed && enabled ? 0.96 : 1.0,
      duration: MiuixTokens.pressDuration,
      curve: Curves.easeOut,
      child: widget.child,
    );
    if (widget.pressedColor != null) {
      content = Stack(
        children: <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: MiuixTokens.pressDuration,
                color: _pressed && enabled ? widget.pressedColor : Colors.transparent,
              ),
            ),
          ),
          content,
        ],
      );
    }
    return Semantics(
      container: true,
      button: enabled,
      selected: widget.selected,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: widget.behavior,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onTapDown: enabled ? (_) => _setPressed(true) : null,
        onTapUp: enabled ? (_) => _setPressed(false) : null,
        onTapCancel: enabled ? () => _setPressed(false) : null,
        child: content,
      ),
    );
  }
}
