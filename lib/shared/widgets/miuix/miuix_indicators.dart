import 'package:material_ui/material_ui.dart';

import '../../../app/theme/theme_controller.dart';

/// 环形进度：轨道 outline、进度 primary、内圈 primaryContainer。
class MiuixProgressRing extends StatelessWidget {
  const MiuixProgressRing({
    super.key,
    required this.icon,
    required this.value,
    this.size = 96,
    this.strokeWidth = 3,
    this.coreInset = 10,
    this.iconSize = 32,
    this.centerLabel,
  });

  final IconData icon;
  final double value;
  final double size;
  final double strokeWidth;
  final double coreInset;
  final double iconSize;
  /// 非空时在圆环中心显示该文本（如百分比），替代默认图标。
  final String? centerLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          SizedBox(
            width: size,
            height: size,
            child: CircularProgressIndicator(
              value: value.clamp(0.0, 1.0),
              strokeWidth: strokeWidth,
              strokeCap: StrokeCap.round,
              color: colors.primary,
              backgroundColor: colors.outline,
            ),
          ),
          Container(
            width: size - coreInset * 2,
            height: size - coreInset * 2,
            decoration: BoxDecoration(color: colors.primaryContainer, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: centerLabel == null
                ? Icon(icon, size: iconSize, color: colors.primary)
                : Text(
                    centerLabel!,
                    style: context.type.title2.copyWith(
                      color: colors.text,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 6 位配对码：24sp 等宽数字、字距 3。
class MiuixPasskey extends StatelessWidget {
  const MiuixPasskey(this.value, {super.key});

  final String value;

  @override
  Widget build(BuildContext context) {
    return Text(
      value,
      style: context.type.passkey.copyWith(
        color: context.colors.text,
        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      ),
    );
  }
}

/// 双阈值滑块：橙点=远场、绿点=近场，拖动时保持 near > far。
class MiuixThresholdSlider extends StatefulWidget {
  const MiuixThresholdSlider({
    super.key,
    required this.far,
    required this.near,
    required this.onChanged,
  });

  final int far;
  final int near;
  final void Function(int far, int near) onChanged;

  static const int minValue = -110;
  static const int maxValue = -20;

  @override
  State<MiuixThresholdSlider> createState() => _MiuixThresholdSliderState();
}

class _MiuixThresholdSliderState extends State<MiuixThresholdSlider> {
  int _active = 0;

  double _fraction(int value) => (value - MiuixThresholdSlider.minValue) / (MiuixThresholdSlider.maxValue - MiuixThresholdSlider.minValue);

  int _valueAt(double dx, double width) {
    final double ratio = (dx / width).clamp(0.0, 1.0);
    return (MiuixThresholdSlider.minValue + ratio * (MiuixThresholdSlider.maxValue - MiuixThresholdSlider.minValue)).round();
  }

  void _update(Offset local, double width) {
    final int raw = _valueAt(local.dx, width);
    if (_active == 0) {
      final int far = raw.clamp(MiuixThresholdSlider.minValue, widget.near - 1);
      widget.onChanged(far, widget.near);
    } else {
      final int near = raw.clamp(widget.far + 1, -20);
      widget.onChanged(widget.far, near);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final double farFrac = _fraction(widget.far);
    final double nearFrac = _fraction(widget.near);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double width = constraints.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (TapDownDetails d) {
              final double dx = d.localPosition.dx;
              final double farX = farFrac * width;
              final double nearX = nearFrac * width;
              setState(() => _active = (dx - farX).abs() <= (dx - nearX).abs() ? 0 : 1);
              _update(d.localPosition, width);
            },
            onHorizontalDragStart: (DragStartDetails d) {
              final double dx = d.localPosition.dx;
              final double farX = farFrac * width;
              final double nearX = nearFrac * width;
              setState(() => _active = (dx - farX).abs() <= (dx - nearX).abs() ? 0 : 1);
            },
            onHorizontalDragUpdate: (DragUpdateDetails d) => _update(d.localPosition, width),
            child: SizedBox(
              height: 32,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: <Widget>[
                  Container(
                    height: 4,
                    decoration: BoxDecoration(color: colors.outline, borderRadius: BorderRadius.circular(2)),
                  ),
                  Positioned(
                    left: farFrac * width,
                    width: (nearFrac - farFrac) * width,
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(color: colors.green, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  Positioned(
                    left: farFrac * width - 10,
                    child: _Thumb(color: colors.orange),
                  ),
                  Positioned(
                    left: nearFrac * width - 10,
                    child: _Thumb(color: colors.green),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 2),
        boxShadow: const <BoxShadow>[
          BoxShadow(color: Color(0x22000000), blurRadius: 4, offset: Offset(0, 2)),
        ],
      ),
    );
  }
}
