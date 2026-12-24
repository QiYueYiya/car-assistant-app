import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../devices/devices_page.dart';
import '../dashboard/dashboard_page.dart';
import '../keys/keys_page.dart';

/// 三 Tab 外壳：车控 / 钥匙 / 设备。
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  static const List<Widget> _pages = <Widget>[
    DashboardPage(),
    KeysPage(),
    DevicesPage(),
  ];

  @override
  Widget build(BuildContext context) {
    return MiuixScaffold(
      body: IndexedStack(index: _index, children: _pages),
      bottomBar: MiuixNavigationBar(
        currentIndex: _index,
        onChanged: (int index) => setState(() => _index = index),
        items: const <MiuixNavItemData>[
          MiuixNavItemData(icon: Icons.lock_outline_rounded, label: '车控'),
          MiuixNavItemData(icon: Icons.key_rounded, label: '钥匙'),
          MiuixNavItemData(icon: Icons.tune_rounded, label: '设备'),
        ],
      ),
    );
  }
}
