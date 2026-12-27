import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/state/app_state.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_controls.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';

/// 系统二级页：重启设备与恢复出厂，均以强确认弹窗确认。
class SystemPage extends StatelessWidget {
  const SystemPage({super.key});

  Future<void> _reboot(BuildContext context, AppState state) async {
    final bool? ok = await showMiuixBottomSheet<bool>(
      context: context,
      builder: (BuildContext sheetContext) {
        final colors = sheetContext.colors;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
              child: Text(
                '重启设备',
                style: sheetContext.type.title4.copyWith(color: colors.text),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 18),
              child: Text(
                '设备将断开连接并重新启动，确认继续？',
                style: sheetContext.type.footnote1.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
            Row(
              children: <Widget>[
                Expanded(
                  child: MiuixButton(
                    label: '取消',
                    variant: MiuixButtonVariant.secondary,
                    onTap: () => Navigator.of(sheetContext).pop(false),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MiuixButton(
                    label: '确认',
                    onTap: () => Navigator.of(sheetContext).pop(true),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
    if (ok == true) {
      await state.reboot();
      if (context.mounted) {
        showMiuixSnackBar(
          context,
          actionResultText(state.lastResult, fallback: '操作失败，请重试'),
        );
      }
    }
  }

  Future<void> _factoryReset(BuildContext context, AppState state) async {
    final bool? ok = await showMiuixBottomSheet<bool>(
      context: context,
      builder: (BuildContext sheetContext) => const _FactoryResetSheet(),
    );
    if (ok == true) {
      await state.factoryReset();
      if (context.mounted) {
        showMiuixSnackBar(
          context,
          actionResultText(state.lastResult, fallback: '操作失败，请重试'),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppState state = AppScope.read(context);
    final colors = context.colors;
    final Icon chevron = Icon(
      Icons.chevron_right_rounded,
      size: 20,
      color: colors.textTertiary,
    );

    return MiuixScaffold(
      body: Column(
        children: <Widget>[
          MiuixSmallTopAppBar(
            title: '系统',
            onBack: () => Navigator.of(context).pop(),
          ),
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
                      MiuixPreferenceRow(
                        title: '重启设备',
                        trailing: chevron,
                        onTap: () => _reboot(context, state),
                      ),
                      const MiuixDivider(),
                      MiuixPreferenceRow(
                        title: '恢复出厂',
                        semanticLabel: '恢复出厂',
                        trailing: chevron,
                        onTap: () => _factoryReset(context, state),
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

/// 高危恢复出厂抽屉：展示 4 位验证码，用户手动输入一致后才可确认。
class _FactoryResetSheet extends StatefulWidget {
  const _FactoryResetSheet();

  @override
  State<_FactoryResetSheet> createState() => _FactoryResetSheetState();
}

class _FactoryResetSheetState extends State<_FactoryResetSheet> {
  final TextEditingController _input = TextEditingController();
  late final String _code = (Random().nextInt(9000) + 1000).toString();

  bool get _matched => _input.text.trim() == _code;

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
            child: Text(
              '恢复出厂',
              style: context.type.title4.copyWith(color: colors.error),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
            child: Text(
              '高危操作：将清除设备配置、绑定信息与钥匙数据，且无法恢复。请输入下方 4 位验证码确认。',
              style: context.type.footnote1.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: colors.errorContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Text(
              _code,
              key: const Key('factory-reset-code'),
              style: context.type.title3.copyWith(
                color: colors.error,
                letterSpacing: 8,
              ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _input,
            keyboardType: TextInputType.number,
            maxLength: 4,
            textAlign: TextAlign.center,
            style: context.type.title3.copyWith(
              color: colors.text,
              letterSpacing: 8,
            ),
            cursorColor: colors.primary,
            decoration: InputDecoration(
              counterText: '',
              hintText: '请输入 4 位验证码',
              hintStyle: context.type.body2.copyWith(
                color: colors.textTertiary,
              ),
              filled: true,
              fillColor: colors.surface,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: colors.outline),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: colors.primary, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              Expanded(
                child: MiuixButton(
                  label: '取消',
                  variant: MiuixButtonVariant.secondary,
                  onTap: () => Navigator.of(context).pop(false),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MiuixButton(
                  label: '确认',
                  variant: MiuixButtonVariant.danger,
                  onTap: _matched
                      ? () => Navigator.of(context).pop(true)
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
