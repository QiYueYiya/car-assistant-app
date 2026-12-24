import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app_info.dart';
import '../../app/theme/theme_controller.dart';
import '../../core/update/app_update_service.dart';
import '../../shared/widgets/miuix/miuix_controls.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';

/// 发现新版本抽屉：展示版本变化与更新日志，点击「前往下载」在浏览器打开 Release 页面。
class AppUpdateSheet extends StatelessWidget {
  const AppUpdateSheet({super.key, required this.release});

  final AppReleaseInfo release;

  Future<void> _openRelease(BuildContext context) async {
    bool opened = false;
    try {
      opened = await launchUrl(release.releasePageUri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!context.mounted) return;
    if (opened) {
      Navigator.of(context).pop();
    } else {
      showMiuixSnackBar(context, '打开下载页面失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
          child: Text(
            '发现新版本 v${release.version}',
            style: context.type.title4.copyWith(color: colors.text),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '当前版本 $kAppVersion  →  新版本 ${release.version}',
                style: context.type.footnote1.copyWith(color: colors.textSecondary),
              ),
              const SizedBox(height: 10),
              Text(
                '更新日志',
                style: context.type.body1.copyWith(
                  color: colors.text,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: SingleChildScrollView(
                  child: Text(
                    release.changelog,
                    style: context.type.body2.copyWith(
                      color: colors.textSecondary,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            '将在浏览器打开 GitHub Release 页面下载并手动安装。',
            style: context.type.footnote1.copyWith(color: colors.textTertiary),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: MiuixButton(
                label: '稍后',
                variant: MiuixButtonVariant.secondary,
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MiuixButton(
                label: '前往下载',
                onTap: () => _openRelease(context),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
