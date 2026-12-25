import 'package:material_ui/material_ui.dart';

import 'app_info.dart';
import 'state/app_state.dart';
import 'theme/miuix_theme.dart';
import '../features/shell/home_shell.dart';

/// 应用根：注入 AppState 与浅/深主题，默认跟随系统。
class CarAssistantApp extends StatefulWidget {
  const CarAssistantApp({super.key, this.state});

  final AppState? state;

  @override
  State<CarAssistantApp> createState() => _CarAssistantAppState();
}

class _CarAssistantAppState extends State<CarAssistantApp> {
  late final AppState _state = widget.state ?? AppState();
  late final bool _ownsState = widget.state == null;

  @override
  void dispose() {
    if (_ownsState) _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 根节点只监听主题；页面按需通过 AppScope（InheritedNotifier）订阅 AppState。
    return AppScope(
      state: _state,
      child: AnimatedBuilder(
        animation: _state.theme,
        builder: (BuildContext context, Widget? _) {
          return MaterialApp(
            title: kAppName,
            debugShowCheckedModeBanner: false,
            theme: MiuixTheme.light(),
            darkTheme: MiuixTheme.dark(),
            themeMode: _state.theme.themeMode,
            home: const HomeShell(),
          );
        },
      ),
    );
  }
}
