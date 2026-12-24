import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app_info.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';

/// 关于二级页：应用信息与项目地址。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    return MiuixScaffold(
      body: Column(
        children: <Widget>[
          MiuixSmallTopAppBar(title: '关于', onBack: () => Navigator.of(context).pop()),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                MiuixTokens.pagePadding,
                4,
                MiuixTokens.pagePadding,
                24,
              ),
              children: <Widget>[
                MiuixCard(
                  child: Column(
                    children: <Widget>[
                      const MiuixPreferenceRow(title: '应用', value: kAppName),
                      const MiuixDivider(),
                      const MiuixPreferenceRow(title: '版本', value: kAppVersion),
                      const MiuixDivider(),
                      MiuixPreferenceRow(
                        title: '项目地址',
                        value: '立即查看',
                        trailing: Icon(
                          Icons.open_in_new_rounded,
                          size: 18,
                          color: context.colors.textTertiary,
                        ),
                        onTap: () async {
                          final Uri uri = Uri.parse('https://github.com/QiYueYiya/car-assistant-app');
                          try {
                            await launchUrl(uri, mode: LaunchMode.externalApplication);
                          } catch (_) {
                            if (context.mounted) {
                              showMiuixSnackBar(context, '打开失败');
                            }
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
