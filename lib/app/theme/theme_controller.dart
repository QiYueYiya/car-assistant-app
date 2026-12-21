import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'miuix_colors.dart';
import 'miuix_typography.dart';
import 'miuix_tokens.dart';

/// 主题模式三态：跟随系统 / 浅色 / 深色。
enum AppThemeMode { system, light, dark }

class ThemeController extends ChangeNotifier {
  ThemeController({AppThemeMode initial = AppThemeMode.system}) : _mode = initial {
    _explicitInitial = true;
    unawaited(_load());
  }

  static const String _prefKey = 'theme_mode';

  AppThemeMode _mode;
  bool _explicitInitial = false;
  bool _disposed = false;
  AppThemeMode get mode => _mode;

  ThemeMode get themeMode => switch (_mode) {
        AppThemeMode.system => ThemeMode.system,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark => ThemeMode.dark,
      };

  String get label => switch (_mode) {
        AppThemeMode.system => '跟随系统',
        AppThemeMode.light => '浅色模式',
        AppThemeMode.dark => '深色模式',
      };

  Future<void> _load() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? saved = prefs.getString(_prefKey);
      if (_disposed || saved == null) return;
      final AppThemeMode? restored = AppThemeMode.values.cast<AppThemeMode?>().firstWhere(
            (AppThemeMode? m) => m?.name == saved,
            orElse: () => null,
          );
      // 构造时显式传入的非默认主题优先，避免异步加载覆盖测试/调用方设定。
      if (restored != null && !(_explicitInitial && _mode != AppThemeMode.system)) {
        _mode = restored;
        notifyListeners();
      }
    } catch (_) {
      // 存储不可用（如测试环境）时保持当前主题。
    }
  }

  void setMode(AppThemeMode mode) {
    if (_mode == mode) return;
    _mode = mode;
    _explicitInitial = false;
    notifyListeners();
    unawaited(_save(mode));
  }

  Future<void> _save(AppThemeMode mode) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, mode.name);
    } catch (_) {
      // 忽略持久化失败，主题仍在本次会话生效。
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 主题 token 访问扩展：页面与组件统一使用 `context.tokens` / `context.colors`。
extension MiuixContextX on BuildContext {
  MiuixTokens get tokens =>
      Theme.of(this).extension<MiuixTokens>() ?? const MiuixTokens(colors: MiuixColors.light);

  MiuixColors get colors => tokens.colors;

  MiuixTypography get type => tokens.typography;
}
