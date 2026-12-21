import 'package:flutter/painting.dart';

/// Miuix textStyles 等效实现；字体族不内置，回退系统字体。
class MiuixTypography {
  const MiuixTypography({
    required this.title1,
    required this.title2,
    required this.title3,
    required this.title4,
    required this.headline1,
    required this.headline2,
    required this.body1,
    required this.body2,
    required this.button,
    required this.footnote1,
    required this.footnote2,
    required this.subtitle,
    required this.navLabel,
    required this.passkey,
  });

  final TextStyle title1;
  final TextStyle title2;
  final TextStyle title3;
  final TextStyle title4;
  final TextStyle headline1;
  final TextStyle headline2;
  final TextStyle body1;
  final TextStyle body2;
  final TextStyle button;
  final TextStyle footnote1;
  final TextStyle footnote2;
  final TextStyle subtitle;
  final TextStyle navLabel;
  final TextStyle passkey;

  static const List<String> fontFallback = <String>[
    'MiSans',
    'PingFang SC',
    'HarmonyOS Sans SC',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
  ];

  static const MiuixTypography standard = MiuixTypography(
    title1: TextStyle(fontSize: 32, height: 1.19, fontWeight: FontWeight.w500, letterSpacing: 0.2),
    title2: TextStyle(fontSize: 24, height: 1.25, fontWeight: FontWeight.w500),
    title3: TextStyle(fontSize: 20, height: 1.3, fontWeight: FontWeight.w500),
    title4: TextStyle(fontSize: 18, height: 1.35, fontWeight: FontWeight.w500),
    headline1: TextStyle(fontSize: 17, height: 1.4, fontWeight: FontWeight.w500),
    headline2: TextStyle(fontSize: 16, height: 1.4, fontWeight: FontWeight.w400),
    body1: TextStyle(fontSize: 16, height: 1.4, fontWeight: FontWeight.w400),
    body2: TextStyle(fontSize: 14, height: 1.4, fontWeight: FontWeight.w400),
    button: TextStyle(fontSize: 17, height: 1.3, fontWeight: FontWeight.w500),
    footnote1: TextStyle(fontSize: 13, height: 1.4, fontWeight: FontWeight.w400),
    footnote2: TextStyle(fontSize: 11, height: 1.35, fontWeight: FontWeight.w400),
    subtitle: TextStyle(fontSize: 14, height: 1.4, fontWeight: FontWeight.w500),
    navLabel: TextStyle(fontSize: 12, height: 1.2, fontWeight: FontWeight.w400),
    passkey: TextStyle(fontSize: 24, height: 1.3, fontWeight: FontWeight.w500, letterSpacing: 3),
  );
}
