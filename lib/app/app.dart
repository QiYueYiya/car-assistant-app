import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_info.dart';
import 'app_routes.dart';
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
  int _lastUsbOpenRequest = 0;
  bool _usbPageRouteActive = false;

  @override
  void initState() {
    super.initState();
    _state.usbFlashController.openPageRequest.addListener(_maybeOpenUsbPage);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _maybeOpenUsbPage();
      unawaited(_state.usbFlashController.consumePendingAttach());
    });
  }

  @override
  void dispose() {
    _state.usbFlashController.openPageRequest.removeListener(_maybeOpenUsbPage);
    if (_ownsState) _state.dispose();
    super.dispose();
  }

  /// 插入 USB 设备后自动打开 USB 刷写页（页面已显示时不重复压栈）。
  void _maybeOpenUsbPage() {
    final controller = _state.usbFlashController;
    final int request = controller.openPageRequest.value;
    if (request <= _lastUsbOpenRequest) return;
    final NavigatorState? navigator = appNavigatorKey.currentState;
    if (navigator == null) return;
    _lastUsbOpenRequest = request;
    if (controller.pageVisible || _usbPageRouteActive) return;
    _usbPageRouteActive = true;
    navigator
        .push(MaterialPageRoute<void>(builder: (_) => buildAppPage(AppPage.usbFlash)))
        .whenComplete(() => _usbPageRouteActive = false);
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
            navigatorKey: appNavigatorKey,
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
