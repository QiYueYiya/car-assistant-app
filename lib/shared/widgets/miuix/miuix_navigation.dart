import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/miuix_tokens.dart';
import '../../../app/theme/theme_controller.dart';
import 'miuix_controls.dart';
import 'miuix_pressable.dart';

/// 页面骨架：surface 背景 + 随主题切换的系统栏图标亮度。
class MiuixScaffold extends StatelessWidget {
  const MiuixScaffold({super.key, required this.body, this.bottomBar});

  final Widget body;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: context.colors.surface,
        body: body,
        bottomNavigationBar: bottomBar,
      ),
    );
  }
}

/// 主 Tab 大标题顶栏：title1 32sp、左距 26dp、底部 10dp。
class MiuixLargeTopAppBar extends StatelessWidget {
  const MiuixLargeTopAppBar({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          MiuixTokens.largeTitlePadding,
          2,
          MiuixTokens.largeTitlePadding,
          10,
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title,
                style: context.type.title1.copyWith(color: context.colors.text),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// 二级页顶栏：高 50dp，返回 + 标题 + 操作。
class MiuixSmallTopAppBar extends StatelessWidget {
  const MiuixSmallTopAppBar({super.key, required this.title, this.onBack, this.actions = const <Widget>[]});

  final String title;
  final VoidCallback? onBack;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      child: SizedBox(
        height: MiuixTokens.smallTopBarHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: <Widget>[
              if (onBack != null)
                MiuixIconButton(
                  icon: Icons.arrow_back_ios_new_rounded,
                  iconSize: 20,
                  tooltip: '返回',
                  onTap: onBack,
                )
              else
                const SizedBox(width: 6),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  title,
                  style: context.type.headline1.copyWith(color: context.colors.text),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ...actions,
            ],
          ),
        ),
      ),
    );
  }
}

class MiuixNavItemData {
  const MiuixNavItemData({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// 底部导航：项高 56dp、图标 26dp、标签 12sp、未选中 40% 透明度。
class MiuixNavigationBar extends StatelessWidget {
  const MiuixNavigationBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onChanged,
  });

  final List<MiuixNavItemData> items;
  final int currentIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final double bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.divider, width: 1)),
      ),
      padding: EdgeInsets.only(bottom: bottom),
      child: SizedBox(
        height: MiuixTokens.navItemHeight,
        child: Row(
          children: List<Widget>.generate(items.length, (int index) {
            final MiuixNavItemData item = items[index];
            final bool selected = index == currentIndex;
            final Color color = selected ? colors.primary : colors.text.withValues(alpha: 0.4);
            return Expanded(
              child: MiuixPressable(
                onTap: () => onChanged(index),
                semanticLabel: item.label,
                selected: selected,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(item.icon, size: MiuixTokens.navIconSize, color: color),
                    const SizedBox(height: 3),
                    Text(
                      item.label,
                      style: context.type.navLabel.copyWith(
                        color: color,
                        fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}
