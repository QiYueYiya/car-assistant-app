import 'package:material_ui/material_ui.dart';

import '../features/about/about_page.dart';
import '../features/automation/automation_page.dart';
import '../features/devices/binding_list_page.dart';
import '../features/automation/command_page.dart';
import '../features/system/system_page.dart';
import '../features/logs/logs_page.dart';
import '../features/ota/ota_page.dart';
import '../features/usb/usb_flash_page.dart';

/// 应用内可跳转的页面；页面层只依赖路由表，不直接引用其它 feature 的页面文件。
enum AppPage { bindingList, automation, command, system, ota, logs, about, usbFlash }

/// 根导航器 key：供 USB 插入自动打开刷写页使用。
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

Widget buildAppPage(AppPage page) => switch (page) {
      AppPage.bindingList => const BindingListPage(),
      AppPage.automation => const AutomationPage(),
      AppPage.command => const CommandPage(),
      AppPage.system => const SystemPage(),
      AppPage.ota => const OtaPage(),
      AppPage.logs => const LogsPage(),
      AppPage.about => const AboutPage(),
      AppPage.usbFlash => const UsbFlashPage(),
    };

/// 统一的跨页跳转入口。
Future<void> pushAppPage(BuildContext context, AppPage page) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => buildAppPage(page)),
  );
}
