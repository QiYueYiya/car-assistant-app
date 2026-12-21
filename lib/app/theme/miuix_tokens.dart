import 'package:material_ui/material_ui.dart';

import 'miuix_colors.dart';
import 'miuix_typography.dart';

/// MIUIX 设计 token：颜色、字号与尺寸常量，通过 ThemeExtension 注入。
class MiuixTokens extends ThemeExtension<MiuixTokens> {
  const MiuixTokens({
    required this.colors,
    this.typography = MiuixTypography.standard,
  });

  final MiuixColors colors;
  final MiuixTypography typography;

  static const double radiusCard = 16;
  static const double radiusSheet = 28;
  static const double radiusDialog = 28;
  static const double radiusButton = 999;
  static const double radiusIconBox = 13;
  static const double radiusIconBoxSmall = 11;

  static const double pagePadding = 16;
  static const double cardGap = 10;
  static const double rowMinHeight = 56;
  static const double rowPadding = 16;

  static const double largeTitleCollapsedHeight = 52;
  static const double largeTitlePadding = 26;
  static const double smallTopBarHeight = 50;
  static const double iconButtonSize = 40;

  static const double navItemHeight = 56;
  static const double navIconSize = 26;

  static const double buttonHeight = 48;
  static const double switchWidth = 52;
  static const double switchHeight = 32;
  static const double switchThumb = 28;

  static const double iconBoxSize = 36;
  static const double actionIconBoxSize = 42;

  static const Duration pressDuration = Duration(milliseconds: 180);
  static const Duration pageTransition = Duration(milliseconds: 200);
  static const Duration themeTransition = Duration(milliseconds: 200);

  @override
  MiuixTokens copyWith({MiuixColors? colors, MiuixTypography? typography}) {
    return MiuixTokens(
      colors: colors ?? this.colors,
      typography: typography ?? this.typography,
    );
  }

  @override
  MiuixTokens lerp(covariant MiuixTokens? other, double t) {
    if (other == null) return this;
    return t < 0.5 ? this : other;
  }
}
