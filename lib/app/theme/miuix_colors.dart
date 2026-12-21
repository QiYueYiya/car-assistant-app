import 'dart:ui';

/// MIUIX / HyperOS 默认色板（浅色与深色），全应用唯一色值来源。
class MiuixColors {
  const MiuixColors({
    required this.surface,
    required this.card,
    required this.cardHigh,
    required this.secondary,
    required this.text,
    required this.textSecondary,
    required this.textTertiary,
    required this.disabledText,
    required this.primary,
    required this.primaryContainer,
    required this.onPrimary,
    required this.disabledPrimary,
    required this.outline,
    required this.divider,
    required this.error,
    required this.errorContainer,
    required this.scrim,
    required this.orange,
    required this.orangeContainer,
    required this.green,
    required this.greenContainer,
    required this.teal,
    required this.tealContainer,
    required this.purple,
    required this.purpleContainer,
    required this.isDark,
  });

  final Color surface;
  final Color card;
  final Color cardHigh;
  final Color secondary;
  final Color text;
  final Color textSecondary;
  final Color textTertiary;
  final Color disabledText;
  final Color primary;
  final Color primaryContainer;
  final Color onPrimary;
  final Color disabledPrimary;
  final Color outline;
  final Color divider;
  final Color error;
  final Color errorContainer;
  final Color scrim;
  final Color orange;
  final Color orangeContainer;
  final Color green;
  final Color greenContainer;
  final Color teal;
  final Color tealContainer;
  final Color purple;
  final Color purpleContainer;
  final bool isDark;

  static const MiuixColors light = MiuixColors(
    surface: Color(0xFFF7F7F7),
    card: Color(0xFFFFFFFF),
    cardHigh: Color(0xFFF0F0F0),
    secondary: Color(0xFFF0F0F0),
    text: Color(0xFF000000),
    textSecondary: Color(0x99000000),
    textTertiary: Color(0xFF959595),
    disabledText: Color(0xFFB2B2B2),
    primary: Color(0xFF3482FF),
    primaryContainer: Color(0xFFEAF2FF),
    onPrimary: Color(0xFFFFFFFF),
    disabledPrimary: Color(0xFFC2D9FF),
    outline: Color(0xFFD9D9D9),
    divider: Color(0xFFE0E0E0),
    error: Color(0xFFE94634),
    errorContainer: Color(0xFFFDF6F4),
    scrim: Color(0x4D000000),
    orange: Color(0xFFFF6900),
    orangeContainer: Color(0xFFFFF1E5),
    green: Color(0xFF34C759),
    greenContainer: Color(0xFFE9F9EE),
    teal: Color(0xFF12A594),
    tealContainer: Color(0xFFE6F7F4),
    purple: Color(0xFF8B5CF6),
    purpleContainer: Color(0xFFF2ECFF),
    isDark: false,
  );

  static const MiuixColors dark = MiuixColors(
    surface: Color(0xFF000000),
    card: Color(0xFF242424),
    cardHigh: Color(0xFF292929),
    secondary: Color(0xFF434343),
    text: Color(0xFFF2F2F2),
    textSecondary: Color(0x80FFFFFF),
    textTertiary: Color(0xFF737373),
    disabledText: Color(0xFF666666),
    primary: Color(0xFF277AF7),
    primaryContainer: Color(0xFF2B3B54),
    onPrimary: Color(0xFFFFFFFF),
    disabledPrimary: Color(0xFF253E64),
    outline: Color(0xFF404040),
    divider: Color(0xFF393939),
    error: Color(0xFFF12522),
    errorContainer: Color(0xFF2E0603),
    scrim: Color(0x99000000),
    orange: Color(0xFFFF7A1A),
    orangeContainer: Color(0xFF3A2413),
    green: Color(0xFF30D158),
    greenContainer: Color(0xFF12301C),
    teal: Color(0xFF2BC4B2),
    tealContainer: Color(0xFF0F2E2B),
    purple: Color(0xFFA78BFA),
    purpleContainer: Color(0xFF2A2140),
    isDark: true,
  );
}
