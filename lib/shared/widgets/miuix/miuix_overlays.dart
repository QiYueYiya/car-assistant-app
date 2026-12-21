import 'package:material_ui/material_ui.dart';

import '../../../app/theme/theme_controller.dart';
import 'miuix_card.dart';
import 'miuix_controls.dart';
import 'miuix_pressable.dart';

class MiuixOption<T> {
  const MiuixOption({required this.label, required this.value, required this.icon});

  final String label;
  final T value;
  final IconData icon;
}

/// 底部抽屉：顶部 28dp 圆角、拖拽条、surfaceContainer 背景。
Future<T?> showMiuixBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: context.colors.scrim,
    builder: (BuildContext sheetContext) {
      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetContext).bottom),
        child: Container(
          decoration: BoxDecoration(
            color: sheetContext.colors.card,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: EdgeInsets.fromLTRB(16, 8, 16, 22 + MediaQuery.paddingOf(sheetContext).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: sheetContext.colors.outline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              builder(sheetContext),
            ],
          ),
        ),
      );
    },
  );
}

/// 胶囊选项抽屉：56dp 选项行 + 选中勾 + 48dp 取消行。
Future<T?> showMiuixOptionSheet<T>({
  required BuildContext context,
  required String title,
  required List<MiuixOption<T>> options,
  required T selected,
  String cancelLabel = '取消',
}) {
  return showMiuixBottomSheet<T>(
    context: context,
    builder: (BuildContext sheetContext) {
      final colors = sheetContext.colors;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
            child: Text(title, style: sheetContext.type.title4.copyWith(color: colors.text)),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: ColoredBox(
              color: colors.surface,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: List<Widget>.generate(options.length, (int index) {
                  final MiuixOption<T> option = options[index];
                  final bool isSelected = option.value == selected;
                  return Column(
                    children: <Widget>[
                      if (index > 0) const MiuixDivider(indent: 62),
                      MiuixPressable(
                        onTap: () => Navigator.of(sheetContext).pop(option.value),
                        selected: isSelected,
                        semanticLabel: option.label,
                        child: SizedBox(
                          height: 56,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Row(
                              children: <Widget>[
                                MiuixIconBox(
                                  icon: option.icon,
                                  foreground: colors.textSecondary,
                                  background: colors.cardHigh,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    option.label,
                                    style: sheetContext.type.body1.copyWith(color: colors.text),
                                  ),
                                ),
                                if (isSelected) Icon(Icons.check_rounded, size: 20, color: colors.primary),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                }),
              ),
            ),
          ),
          const SizedBox(height: 10),
          MiuixButton(
            label: cancelLabel,
            variant: MiuixButtonVariant.secondary,
            onTap: () => Navigator.of(sheetContext).pop(),
          ),
        ],
      );
    },
  );
}

/// 强确认弹窗：宽 300dp、28dp 圆角、横排文本按钮。
Future<bool?> showMiuixDialog({
  required BuildContext context,
  required String title,
  String? message,
  String confirmLabel = '确认',
  String cancelLabel = '取消',
  bool danger = false,
}) {
  return showDialog<bool>(
    context: context,
    barrierColor: context.colors.scrim,
    builder: (BuildContext dialogContext) {
      final colors = dialogContext.colors;
      return Dialog(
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
                title,
                textAlign: TextAlign.center,
                style: dialogContext.type.title4.copyWith(color: colors.text),
              ),
              if (message != null && message.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: dialogContext.type.footnote1.copyWith(color: colors.textSecondary),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: MiuixPressable(
                      onTap: () => Navigator.of(dialogContext).pop(false),
                      semanticLabel: cancelLabel,
                      child: SizedBox(
                        height: 44,
                        child: Center(
                          child: Text(
                            cancelLabel,
                            style: dialogContext.type.button.copyWith(color: colors.text),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: MiuixPressable(
                      onTap: () => Navigator.of(dialogContext).pop(true),
                      semanticLabel: confirmLabel,
                      child: SizedBox(
                        height: 44,
                        child: Center(
                          child: Text(
                            confirmLabel,
                            style: dialogContext.type.button.copyWith(color: danger ? colors.error : colors.primary),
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
      );
    },
  );
}

/// 一行失败原因 Snackbar：surfaceContainerHigh 底 + onSurface 文字。
void showMiuixSnackBar(BuildContext context, String message) {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(message, style: context.type.body2.copyWith(color: context.colors.text)),
      backgroundColor: context.colors.cardHigh,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.all(16),
      duration: const Duration(seconds: 2),
    ),
  );
}

/// 滚轮选择器抽屉：连续整数范围，顶部数值可点按直接输入，确认后返回所选值。
/// [reversed] 为 true 时选项倒序排列（最大值在上、最小值在下）。
Future<int?> showMiuixWheelPicker({
  required BuildContext context,
  required String title,
  required int min,
  required int max,
  required int value,
  String unit = '',
  bool reversed = false,
  int step = 1,
}) {
  return showMiuixBottomSheet<int>(
    context: context,
    builder: (BuildContext sheetContext) => _MiuixWheelPickerSheet(
      title: title,
      min: min,
      max: max,
      initial: value,
      unit: unit,
      reversed: reversed,
      step: step > 0 ? step : 1,
    ),
  );
}

/// 时/分双滚轮选择器：左侧小时（0..24）、右侧分钟（5 分钟一档），双轮循环滚动。
/// 选中 24 小时时分钟固定为 0；0 小时 0 分钟时「确认」禁用。返回总分钟数。
Future<int?> showMiuixHourMinutePicker({
  required BuildContext context,
  required String title,
  required int minutes,
}) {
  return showMiuixBottomSheet<int>(
    context: context,
    builder: (BuildContext sheetContext) => _MiuixHourMinutePickerSheet(
      title: title,
      initialMinutes: minutes,
    ),
  );
}

class _MiuixHourMinutePickerSheet extends StatefulWidget {
  const _MiuixHourMinutePickerSheet({
    required this.title,
    required this.initialMinutes,
  });

  final String title;
  final int initialMinutes;

  @override
  State<_MiuixHourMinutePickerSheet> createState() => _MiuixHourMinutePickerSheetState();
}

class _MiuixHourMinutePickerSheetState extends State<_MiuixHourMinutePickerSheet> {
  static const double _itemExtent = 52;
  static const int _hourCount = 25;
  static const int _minuteCount = 12;

  late int _hour;
  late int _minuteIndex;
  late final FixedExtentScrollController _hourController;
  late final FixedExtentScrollController _minuteController;

  int _normalizeMinutes(int raw) {
    final int clamped = raw.clamp(1, 1440);
    final int steps = (clamped / 5).round().clamp(1, 288);
    return steps * 5;
  }

  @override
  void initState() {
    super.initState();
    final int total = _normalizeMinutes(widget.initialMinutes);
    _hour = total ~/ 60;
    _minuteIndex = (total % 60) ~/ 5;
    _hourController = FixedExtentScrollController(initialItem: _hour);
    _minuteController = FixedExtentScrollController(initialItem: _minuteIndex);
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minuteController.dispose();
    super.dispose();
  }

  void _jumpWheel(FixedExtentScrollController controller, int targetIndex, int count) {
    if (!controller.hasClients) return;
    final int current = controller.selectedItem;
    final int currentMod = current % count;
    controller.jumpToItem(current + targetIndex - currentMod);
  }

  void _onHourChanged(int value) {
    if (value == _hour) return;
    final bool resetMinute = value == 24 && _minuteIndex != 0;
    setState(() {
      _hour = value;
      if (resetMinute) _minuteIndex = 0;
    });
    if (resetMinute) _jumpWheel(_minuteController, 0, _minuteCount);
  }

  void _onMinuteChanged(int value) {
    if (value == _minuteIndex) return;
    if (_hour == 24) {
      if (value != 0) _jumpWheel(_minuteController, 0, _minuteCount);
      return;
    }
    setState(() => _minuteIndex = value);
  }

  Widget _buildWheel({
    required BuildContext context,
    required FixedExtentScrollController controller,
    required List<String> labels,
    required int selectedIndex,
    required ValueChanged<int> onChanged,
  }) {
    final colors = context.colors;
    return ListWheelScrollView.useDelegate(
      controller: controller,
      itemExtent: _itemExtent,
      physics: const FixedExtentScrollPhysics(),
      diameterRatio: 1.6,
      perspective: 0.003,
      onSelectedItemChanged: onChanged,
      childDelegate: ListWheelChildLoopingListDelegate(
        children: <Widget>[
          for (int i = 0; i < labels.length; i++)
            Center(
              child: Text(
                labels[i],
                style: i == selectedIndex
                    ? context.type.headline2.copyWith(color: colors.text, fontWeight: FontWeight.w500)
                    : context.type.body2.copyWith(color: colors.textTertiary),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final List<String> hourLabels = <String>[for (int h = 0; h < _hourCount; h++) '$h 小时'];
    final List<String> minuteLabels = <String>[for (int i = 0; i < _minuteCount; i++) '${i * 5} 分钟'];
    final bool hourAtMax = _hour == 24;
    final int totalMinutes = _hour * 60 + _minuteIndex * 5;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
          child: Text(widget.title, style: context.type.title4.copyWith(color: colors.text)),
        ),
        SizedBox(
          height: _itemExtent * 3,
          child: Stack(
            children: <Widget>[
              Center(
                child: Container(
                  height: _itemExtent,
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _buildWheel(
                      context: context,
                      controller: _hourController,
                      labels: hourLabels,
                      selectedIndex: _hour,
                      onChanged: _onHourChanged,
                    ),
                  ),
                  Expanded(
                    child: IgnorePointer(
                      ignoring: hourAtMax,
                      child: Opacity(
                        opacity: hourAtMax ? 0.35 : 1,
                        child: _buildWheel(
                          context: context,
                          controller: _minuteController,
                          labels: minuteLabels,
                          selectedIndex: _minuteIndex,
                          onChanged: _onMinuteChanged,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: MiuixButton(
                label: '取消',
                variant: MiuixButtonVariant.secondary,
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MiuixButton(
                label: '确认',
                onTap: totalMinutes == 0 ? null : () => Navigator.of(context).pop(totalMinutes),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MiuixWheelPickerSheet extends StatefulWidget {
  const _MiuixWheelPickerSheet({
    required this.title,
    required this.min,
    required this.max,
    required this.initial,
    required this.unit,
    required this.reversed,
    required this.step,
  });

  final String title;
  final int min;
  final int max;
  final int initial;
  final String unit;
  final bool reversed;
  final int step;

  @override
  State<_MiuixWheelPickerSheet> createState() => _MiuixWheelPickerSheetState();
}

class _MiuixWheelPickerSheetState extends State<_MiuixWheelPickerSheet> {
  static const double _itemExtent = 52;

  int get _maxValue => widget.min + ((widget.max - widget.min) ~/ widget.step) * widget.step;

  int _align(int value) {
    final int clamped = value.clamp(widget.min, _maxValue);
    final int steps = ((clamped - widget.min) / widget.step).round();
    return widget.min + steps * widget.step;
  }

  late int _value = _align(widget.initial);
  late final FixedExtentScrollController _controller =
      FixedExtentScrollController(initialItem: _indexOf(_value));

  int _indexOf(int value) =>
      widget.reversed ? (_maxValue - value) ~/ widget.step : (value - widget.min) ~/ widget.step;

  int _valueAt(int index) =>
      widget.reversed ? _maxValue - index * widget.step : widget.min + index * widget.step;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final String unitSuffix = widget.unit.isEmpty ? '' : ' ${widget.unit}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
          child: Text(widget.title, style: context.type.title4.copyWith(color: colors.text)),
        ),
        SizedBox(
          height: _itemExtent * 3,
          child: Stack(
            children: <Widget>[
              Center(
                child: Container(
                  height: _itemExtent,
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              ListWheelScrollView.useDelegate(
                controller: _controller,
                itemExtent: _itemExtent,
                physics: const FixedExtentScrollPhysics(),
                diameterRatio: 1.6,
                perspective: 0.003,
                onSelectedItemChanged: (int index) => setState(() => _value = _valueAt(index)),
                childDelegate: ListWheelChildBuilderDelegate(
                  childCount: ((_maxValue - widget.min) ~/ widget.step) + 1,
                  builder: (BuildContext context, int index) {
                    final int item = _valueAt(index);
                    final bool selected = item == _value;
                    return Center(
                      child: Text(
                        '$item$unitSuffix',
                        style: selected
                            ? context.type.headline2.copyWith(color: colors.text, fontWeight: FontWeight.w500)
                            : context.type.body2.copyWith(color: colors.textTertiary),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: MiuixButton(
                label: '取消',
                variant: MiuixButtonVariant.secondary,
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MiuixButton(
                label: '确认',
                onTap: () => Navigator.of(context).pop(_value),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
