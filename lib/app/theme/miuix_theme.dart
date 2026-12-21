import 'package:material_ui/material_ui.dart';

import 'miuix_colors.dart';
import 'miuix_tokens.dart';
import 'miuix_typography.dart';

/// 构建浅色 / 深色 Miuix ThemeData；所有组件只消费本主题 token。
class MiuixTheme {
  const MiuixTheme._();

  static ThemeData light() => _build(MiuixColors.light, Brightness.light);

  static ThemeData dark() => _build(MiuixColors.dark, Brightness.dark);

  static ThemeData _build(MiuixColors c, Brightness brightness) {
    final ColorScheme scheme = ColorScheme(
      brightness: brightness,
      primary: c.primary,
      onPrimary: c.onPrimary,
      primaryContainer: c.primaryContainer,
      onPrimaryContainer: c.text,
      secondary: c.secondary,
      onSecondary: c.text,
      secondaryContainer: c.secondary,
      onSecondaryContainer: c.text,
      tertiary: c.teal,
      onTertiary: c.onPrimary,
      error: c.error,
      onError: c.onPrimary,
      errorContainer: c.errorContainer,
      onErrorContainer: c.text,
      surface: c.surface,
      onSurface: c.text,
      surfaceContainer: c.card,
      surfaceContainerHigh: c.cardHigh,
      surfaceContainerHighest: c.cardHigh,
      onSurfaceVariant: c.textSecondary,
      outline: c.outline,
      outlineVariant: c.divider,
      scrim: c.scrim,
      shadow: const Color(0xFF000000),
      inverseSurface: c.text,
      onInverseSurface: c.surface,
      inversePrimary: c.primaryContainer,
      surfaceTint: c.primary,
    );

    return ThemeData(
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.surface,
      canvasColor: c.surface,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      dividerColor: c.divider,
      fontFamilyFallback: MiuixTypography.fontFallback,
      textTheme: _textTheme(c),
      extensions: <ThemeExtension<dynamic>>[
        MiuixTokens(colors: c),
      ],
    );
  }

  static TextTheme _textTheme(MiuixColors c) {
    TextStyle style(TextStyle base) => base.copyWith(color: c.text);
    final MiuixTypography t = MiuixTypography.standard;
    return TextTheme(
      displayLarge: style(t.title1),
      displayMedium: style(t.title2),
      displaySmall: style(t.title3),
      headlineLarge: style(t.title3),
      headlineMedium: style(t.title4),
      headlineSmall: style(t.headline1),
      titleLarge: style(t.headline1),
      titleMedium: style(t.headline2),
      titleSmall: style(t.subtitle),
      bodyLarge: style(t.body1),
      bodyMedium: style(t.body2),
      bodySmall: style(t.footnote1),
      labelLarge: style(t.button),
      labelMedium: style(t.footnote1),
      labelSmall: style(t.footnote2),
    );
  }
}
