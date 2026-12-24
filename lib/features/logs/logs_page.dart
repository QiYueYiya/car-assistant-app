import 'package:material_ui/material_ui.dart';

import '../../app/state/app_state.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_controls.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';
import '../../shared/widgets/miuix/miuix_pressable.dart';

/// 日志二级页：所有软件日志列表（中文级别前缀、分页 50/100/150 条）；右上角设置级别、每页条数与保存期限。
class LogsPage extends StatefulWidget {
  const LogsPage({super.key});

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  int _page = 0;

  Color _levelColor(BuildContext context, String level) {
    final colors = context.colors;
    return switch (level) {
      'error' => colors.error,
      'warn' => colors.orange,
      'debug' => colors.textTertiary,
      _ => colors.primary,
    };
  }

  Widget _optionRow<T>(
    BuildContext context, {
    required List<(String, T)> options,
    required T selected,
    required ValueChanged<T> onSelected,
  }) {
    final colors = context.colors;
    return Row(
      children: <Widget>[
        for (int i = 0; i < options.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: MiuixPressable(
              semanticLabel: options[i].$1,
              selected: options[i].$2 == selected,
              onTap: () => onSelected(options[i].$2),
              child: Container(
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: options[i].$2 == selected ? colors.primary : colors.cardHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  options[i].$1,
                  style: context.type.body2.copyWith(
                    color: options[i].$2 == selected ? colors.onPrimary : colors.text,
                    fontWeight: options[i].$2 == selected ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _showSettings(BuildContext context, AppState state) async {
    const List<(String, String)> levels = <(String, String)>[
      ('错误', 'error'),
      ('警告', 'warn'),
      ('信息', 'info'),
      ('调试', 'debug'),
    ];
    await showMiuixBottomSheet<void>(
      context: context,
      builder: (BuildContext sheetContext) {
        // 抽屉内先记草稿，点「保存」后统一写入，避免误触即时生效。
        String level = state.logLevel;
        int pageSize = state.logPageSize;
        LogRetention retention = state.logRetention;
        return StatefulBuilder(
          builder: (BuildContext draftContext, StateSetter setDraft) {
            final colors = draftContext.colors;
            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(draftContext).height * 0.75,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                      child: Text('日志', style: draftContext.type.title4.copyWith(color: colors.text)),
                    ),
                    Text('级别', style: draftContext.type.footnote1.copyWith(color: colors.textTertiary)),
                    const SizedBox(height: 6),
                    _optionRow<String>(
                      draftContext,
                      options: levels,
                      selected: level,
                      onSelected: (String value) => setDraft(() => level = value),
                    ),
                    const SizedBox(height: 14),
                    Text('每页', style: draftContext.type.footnote1.copyWith(color: colors.textTertiary)),
                    const SizedBox(height: 6),
                    _optionRow<int>(
                      draftContext,
                      options: AppState.logPageSizes.map((int size) => ('$size 条', size)).toList(),
                      selected: pageSize,
                      onSelected: (int value) => setDraft(() => pageSize = value),
                    ),
                    const SizedBox(height: 14),
                    Text('保存期限', style: draftContext.type.footnote1.copyWith(color: colors.textTertiary)),
                    const SizedBox(height: 6),
                    _optionRow<LogRetention>(
                      draftContext,
                      options: LogRetention.values.map((LogRetention r) => (r.label, r)).toList(),
                      selected: retention,
                      onSelected: (LogRetention value) => setDraft(() => retention = value),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: MiuixButton(
                            label: '取消',
                            variant: MiuixButtonVariant.secondary,
                            onTap: () => Navigator.of(sheetContext).pop(),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: MiuixButton(
                            label: '保存',
                            onTap: () {
                              state.setLogPageSize(pageSize);
                              state.setLogRetention(retention);
                              state.setLogLevel(level);
                              Navigator.of(sheetContext).pop();
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // 不订阅整体 AppState；只监听日志控制器（设置）与日志 revision（列表），避免其它状态触发本页重建。
    final AppState state = AppScope.read(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[state.logsController, state.logsRevision]),
      builder: (BuildContext context, Widget? _) => _buildBody(context, state),
    );
  }

  Widget _rowCard(BuildContext context, {required bool first, required bool last, required Widget child}) {
    final BorderRadius radius = BorderRadius.vertical(
      top: Radius.circular(first ? MiuixTokens.radiusCard : 0),
      bottom: Radius.circular(last ? MiuixTokens.radiusCard : 0),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: last ? MiuixTokens.cardGap : 0),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(color: context.colors.card, child: child),
      ),
    );
  }

  Widget _buildBody(BuildContext context, AppState state) {
    final colors = context.colors;
    final int pageSize = state.logPageSize;
    final int total = state.logs.length;
    final int totalPages = total == 0 ? 1 : (total / pageSize).ceil();
    final int page = _page.clamp(0, totalPages - 1);
    final int start = page * pageSize;
    final int end = (start + pageSize).clamp(0, total);
    final int count = total == 0 ? 0 : end - start;

    return MiuixScaffold(
      body: Column(
        children: <Widget>[
          MiuixSmallTopAppBar(
            title: '日志',
            onBack: () => Navigator.of(context).pop(),
            actions: <Widget>[
              MiuixIconButton(
                icon: Icons.tune_rounded,
                tooltip: '级别',
                onTap: () => _showSettings(context, state),
              ),
            ],
          ),
          Expanded(
            child: count == 0
                ? ListView(
                    padding: const EdgeInsets.fromLTRB(
                      MiuixTokens.pagePadding,
                      4,
                      MiuixTokens.pagePadding,
                      12,
                    ),
                    children: <Widget>[
                      MiuixCard(
                        child: SizedBox(
                          height: 72,
                          child: Center(
                            child: Text(
                              '暂无日志',
                              style: context.type.footnote1.copyWith(color: colors.textTertiary),
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(
                      MiuixTokens.pagePadding,
                      4,
                      MiuixTokens.pagePadding,
                      12,
                    ),
                    itemCount: count,
                    itemBuilder: (BuildContext context, int index) {
                      final LogEntry entry = state.logs[start + index];
                      return _rowCard(
                        context,
                        first: index == 0,
                        last: index == count - 1,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (index > 0) const MiuixDivider(),
                            _LogRow(entry: entry, color: _levelColor(context, entry.level)),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          if (total > 0)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: <Widget>[
                    Text(
                      '共 $total 条',
                      style: context.type.footnote1.copyWith(color: colors.textTertiary),
                    ),
                    const Spacer(),
                    MiuixIconButton(
                      icon: Icons.chevron_left_rounded,
                      tooltip: '上一页',
                      onTap: page > 0 ? () => setState(() => _page = page - 1) : null,
                      color: page > 0 ? colors.text : colors.disabledText,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        '${page + 1} / $totalPages',
                        style: context.type.footnote1.copyWith(
                          color: colors.textSecondary,
                          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    MiuixIconButton(
                      icon: Icons.chevron_right_rounded,
                      tooltip: '下一页',
                      onTap: page < totalPages - 1 ? () => setState(() => _page = page + 1) : null,
                      color: page < totalPages - 1 ? colors.text : colors.disabledText,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({required this.entry, required this.color});

  final LogEntry entry;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 58,
              child: Text(
                entry.time,
                style: context.type.footnote2.copyWith(
                  color: colors.textTertiary,
                  fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ),
            Container(
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                logLevelText(entry.level),
                style: context.type.footnote2.copyWith(color: color, fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 48,
              child: Text(entry.tag, style: context.type.footnote1.copyWith(color: colors.textSecondary)),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                entry.message,
                style: context.type.footnote1.copyWith(color: colors.text),
                overflow: TextOverflow.ellipsis,
                maxLines: 2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
