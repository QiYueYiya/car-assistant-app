import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/app_routes.dart';
import '../../app/state/app_state.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_controls.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';
import '../../shared/widgets/miuix/miuix_pressable.dart';

/// Tab 2 · 钥匙：比亚迪 APP 扫码引导 + 二维码（保存/刷新）与已保存钥匙卡片。
class KeysPage extends StatefulWidget {
  const KeysPage({super.key});

  @override
  State<KeysPage> createState() => _KeysPageState();
}

class _KeysPageState extends State<KeysPage> {
  final GlobalKey _qrKey = GlobalKey();

  /// 二维码保存相册目录：Pictures/CarAssistatnt。
  static const String _qrAlbumName = 'CarAssistatnt';

  Future<void> _saveQr(AppState state) async {
    try {
      final RenderRepaintBoundary? boundary =
          _qrKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;
      final ui.Image image = await boundary.toImage(pixelRatio: 3);
      final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;
      // 保存到系统相册前先申请相册权限。
      final bool granted = await Gal.requestPermission(toAlbum: true);
      if (!granted) {
        if (mounted) showMiuixSnackBar(context, '未获得相册权限');
        return;
      }
      await Gal.putImageBytes(
        data.buffer.asUint8List(),
        album: _qrAlbumName,
        name: state.qrFileName,
      );
      if (mounted) showMiuixSnackBar(context, '已保存到相册 Pictures/$_qrAlbumName');
    } on GalException catch (e) {
      if (mounted) {
        showMiuixSnackBar(
          context,
          e.type == GalExceptionType.permissionDenied ? '未获得相册权限' : '保存失败',
        );
      }
    } catch (_) {
      if (mounted) showMiuixSnackBar(context, '保存失败');
    }
  }

  Future<void> _editKey(BuildContext context, AppState state, KeyRecord record) async {
    final KeyRecord? edited = await showMiuixBottomSheet<KeyRecord>(
      context: context,
      builder: (BuildContext sheetContext) => _KeyEditSheet(initial: record),
    );
    if (edited == null) return;
    if (!state.deviceConnected) {
      if (!context.mounted) return;
      final bool? go = await showMiuixDialog(
        context: context,
        title: '请连接设备',
        message: '写入钥匙前请先连接设备。',
        confirmLabel: '去连接',
      );
      if (go == true && context.mounted) {
        await pushAppPage(context, AppPage.bindingList);
      }
      return;
    }
    await state.uploadKeyToDevice(edited);
    if (context.mounted) {
      showMiuixSnackBar(context, actionResultText(state.lastResult, fallback: '写入失败，请重试'));
    }
  }

  Future<void> _deleteKey(BuildContext context, AppState state, KeyRecord record) async {
    final bool? ok = await showMiuixDialog(
      context: context,
      title: '删除',
      message: '仅删除本机保存的钥匙记录，不影响设备内已写入的钥匙。',
      danger: true,
    );
    if (ok == true) {
      await state.deleteSavedKey(record);
      if (context.mounted) {
        showMiuixSnackBar(context, actionResultText(state.lastResult, fallback: '删除失败，请重试'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 仅监听钥匙、二维码、连接与配对控制器，不订阅整体 AppState。
    final AppState state = AppScope.read(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        state.keysController,
        state.qrController,
        state.connectionController,
        state.bondsController,
      ]),
      builder: (BuildContext context, Widget? _) => _buildPage(context, state),
    );
  }

  Widget _buildPage(BuildContext context, AppState state) {
    final colors = context.colors;

    return Column(
      children: <Widget>[
        MiuixLargeTopAppBar(title: '钥匙', trailing: MiuixStatusDot(active: state.anyConnected)),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              MiuixTokens.pagePadding,
              2,
              MiuixTokens.pagePadding,
              MiuixTokens.pagePadding,
            ),
            children: <Widget>[
              MiuixCard(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                  child: Column(
                    children: <Widget>[
                      Text(
                        '使用比亚迪 APP 扫码',
                        style: context.type.title4.copyWith(color: colors.text),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '扫描下方二维码添加数字钥匙',
                        textAlign: TextAlign.center,
                        style: context.type.footnote1.copyWith(color: colors.textSecondary),
                      ),
                      const SizedBox(height: 16),
                      _buildQrArea(context, state),
                      const SizedBox(height: 16),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: MiuixButton(
                              label: '刷新',
                              variant: MiuixButtonVariant.secondary,
                              onTap: state.qrLoading ? null : state.refreshQr,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: MiuixButton(
                              label: '保存',
                              onTap: state.qrLoaded && !state.qrLoading ? () => _saveQr(state) : null,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '扫码与授权由比亚迪官方 App 完成，仅用于本人车辆',
                        textAlign: TextAlign.center,
                        style: context.type.footnote2.copyWith(color: colors.textTertiary),
                      ),
                    ],
                  ),
                ),
              ),
              const MiuixSmallTitle('保存的钥匙'),
              if (state.savedKeys.isEmpty)
                MiuixCard(
                  child: SizedBox(
                    height: 72,
                    child: Center(
                      child: Text(
                        '暂无钥匙',
                        style: context.type.footnote1.copyWith(color: colors.textTertiary),
                      ),
                    ),
                  ),
                ),
              for (final KeyRecord record in state.savedKeys)
                Builder(
                  builder: (BuildContext context) {
                    return MiuixCard(
                      child: Container(
                        height: 68,
                        color: state.family == record.family ? colors.primaryContainer : Colors.transparent,
                        padding: const EdgeInsets.only(left: 16, right: 8),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: MiuixPressable(
                                semanticLabel: record.name,
                                onTap: () => _editKey(context, state, record),
                                child: Row(
                                  children: <Widget>[
                                    MiuixIconBox(
                                      icon: Icons.key_rounded,
                                      foreground: colors.primary,
                                      background:
                                          state.family == record.family ? colors.card : colors.cardHigh,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Text(
                                            record.displayTitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: context.type.headline2.copyWith(
                                              color: colors.text,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            record.maskedMacHalf,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: context.type.footnote1.copyWith(
                                              color: colors.textTertiary,
                                              fontFeatures: const <FontFeature>[
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            MiuixIconButton(
                              icon: Icons.delete_outline_rounded,
                              tooltip: '删除',
                              color: colors.error,
                              onTap: () => _deleteKey(context, state, record),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              if (state.savedKeys.isNotEmpty)
                MiuixCard(
                  child: MiuixPressable(
                    semanticLabel: '清空',
                    onTap: () async {
                      final bool connected = state.bleConnected;
                      final bool? ok = await showMiuixDialog(
                        context: context,
                        title: '清空',
                        message: connected
                            ? '将清空设备内全部钥匙，并同时删除本机保存的钥匙记录。'
                            : '设备未连接，将仅清除本机保存的钥匙记录，设备内钥匙不受影响。',
                        confirmLabel: connected ? '确认' : '仅清本地',
                        danger: true,
                      );
                      if (ok == true) {
                        final bool done = await state.clearKeys(localOnly: !connected);
                        if (context.mounted) {
                          showMiuixSnackBar(
                            context,
                            done ? '操作成功' : actionResultText(state.lastResult, fallback: '操作失败，请重试'),
                          );
                        }
                      }
                    },
                    child: SizedBox(
                      height: 56,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(Icons.delete_outline_rounded, size: 20, color: colors.error),
                          const SizedBox(width: 8),
                          Text(
                            '清空',
                            style: context.type.body1.copyWith(
                              color: colors.error,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildQrArea(BuildContext context, AppState state) {
    final colors = context.colors;
    final bool expired = state.qrExpired && state.qrData.isNotEmpty;
    if (state.qrLoaded || expired) {
      final Widget qr = Container(
        width: 200,
        height: 200,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFFFF),
          borderRadius: BorderRadius.circular(16),
        ),
        child: QrImageView(
          data: state.qrData,
          version: QrVersions.auto,
          size: 184,
          padding: EdgeInsets.zero,
          backgroundColor: const Color(0xFFFFFFFF),
          eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Color(0xFF000000)),
          dataModuleStyle: const QrDataModuleStyle(
            dataModuleShape: QrDataModuleShape.square,
            color: Color(0xFF000000),
          ),
        ),
      );
      if (!expired) {
        return RepaintBoundary(key: _qrKey, child: qr);
      }
      return SizedBox(
        width: 200,
        height: 200,
        child: Stack(
          children: <Widget>[
            Opacity(opacity: 0.16, child: qr),
            Positioned.fill(
              child: MiuixPressable(
                semanticLabel: '刷新二维码',
                onTap: state.qrLoading ? null : state.refreshQr,
                child: Container(
                  decoration: BoxDecoration(
                    color: colors.cardHigh.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(Icons.refresh_rounded, size: 36, color: colors.primary),
                      const SizedBox(height: 10),
                      Text(
                        '二维码已过期',
                        textAlign: TextAlign.center,
                        style: context.type.title4.copyWith(color: colors.text),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '点击刷新二维码',
                        textAlign: TextAlign.center,
                        style: context.type.footnote1.copyWith(color: colors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final String hint = state.qrLoading
        ? '获取中'
        : (state.qrError && state.qrStatus.isNotEmpty ? state.qrStatus : '点击获取二维码');
    return MiuixPressable(
      semanticLabel: '点击获取二维码',
      onTap: state.qrLoading ? null : state.fetchQr,
      child: Container(
        width: 200,
        height: 200,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: colors.cardHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (state.qrLoading)
              SizedBox(
                width: 32,
                height: 32,
                child: CircularProgressIndicator(strokeWidth: 3, color: colors.primary),
              )
            else
              Icon(
                state.qrError && state.qrStatus.isNotEmpty
                    ? Icons.error_outline_rounded
                    : Icons.qr_code_2_rounded,
                size: 56,
                color: state.qrError && state.qrStatus.isNotEmpty ? colors.error : colors.textTertiary,
              ),
            const SizedBox(height: 12),
            Text(
              hint,
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: context.type.footnote1.copyWith(
                color: state.qrError && state.qrStatus.isNotEmpty
                    ? colors.error
                    : colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 钥匙编辑抽屉：内容不掩码、可直接修改；Legacy 不显示地址类型，DK 显示公开/随机选项。
class _KeyEditSheet extends StatefulWidget {
  const _KeyEditSheet({required this.initial});

  final KeyRecord initial;

  @override
  State<_KeyEditSheet> createState() => _KeyEditSheetState();
}

class _KeyEditSheetState extends State<_KeyEditSheet> {
  late final bool _isLegacy = widget.initial.isLegacy;
  late String _addrType = widget.initial.addrType.trim() == '1' ? '1' : '0';
  bool _obscurePwd = true;
  bool _obscureDk = true;
  late final TextEditingController _mac = TextEditingController(text: widget.initial.mac);
  late final TextEditingController _uid = TextEditingController(text: widget.initial.uid);
  late final TextEditingController _pwd = TextEditingController(text: widget.initial.pwd);
  late final TextEditingController _slot = TextEditingController(text: widget.initial.slot);
  late final TextEditingController _dk = TextEditingController(text: widget.initial.dk);

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_mac, _uid, _pwd, _slot, _dk]) {
      // 销毁前清空明文缓存，减少密钥在内存中的驻留时间。
      c
        ..clear()
        ..dispose();
    }
    super.dispose();
  }

  Future<void> _pickAddrType() async {
    final String? picked = await showMiuixOptionSheet<String>(
      context: context,
      title: '地址类型',
      selected: _addrType,
      options: const <MiuixOption<String>>[
        MiuixOption(label: '公开(推荐)', value: '0', icon: Icons.public_rounded),
        MiuixOption(label: '随机(备用)', value: '1', icon: Icons.shuffle_rounded),
      ],
    );
    if (picked != null) setState(() => _addrType = picked);
  }

  Widget _field(
    BuildContext context,
    TextEditingController controller,
    String label, {
    bool obscure = false,
    VoidCallback? onToggleObscure,
  }) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        enableSuggestions: false,
        autocorrect: false,
        autofillHints: const <String>[],
        style: context.type.body1.copyWith(color: colors.text),
        cursorColor: colors.primary,
        decoration: InputDecoration(
          labelText: label,
          labelStyle: context.type.body2.copyWith(color: colors.textTertiary),
          filled: true,
          fillColor: colors.surface,
          isDense: true,
          contentPadding: EdgeInsets.fromLTRB(14, 14, onToggleObscure == null ? 14 : 4, 14),
          suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          suffixIcon: onToggleObscure == null
              ? null
              : Tooltip(
                  message: obscure ? '显示$label' : '隐藏$label',
                  child: MiuixPressable(
                    semanticLabel: obscure ? '显示$label' : '隐藏$label',
                    onTap: onToggleObscure,
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Icon(
                        obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                        size: 20,
                        color: colors.textTertiary,
                      ),
                    ),
                  ),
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
    );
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
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
            child: Text(
              _isLegacy ? 'Legacy 钥匙' : 'DK 钥匙',
              style: context.type.title4.copyWith(color: colors.text),
            ),
          ),
          _field(context, _mac, 'MAC'),
          if (_isLegacy) ...<Widget>[
            _field(context, _uid, 'UID'),
            _field(
              context,
              _pwd,
              '密码',
              obscure: _obscurePwd,
              onToggleObscure: () => setState(() => _obscurePwd = !_obscurePwd),
            ),
          ] else ...<Widget>[
            MiuixPreferenceRow(
              title: '地址类型',
              value: keyAddrTypeText(_addrType),
              trailing: Icon(Icons.chevron_right_rounded, size: 20, color: colors.textTertiary),
              onTap: _pickAddrType,
            ),
            const SizedBox(height: 10),
            _field(context, _slot, '槽位'),
            _field(
              context,
              _dk,
              '密钥',
              obscure: _obscureDk,
              onToggleObscure: () => setState(() => _obscureDk = !_obscureDk),
            ),
          ],
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Expanded(
                child: MiuixButton(
                  label: '取消',
                  variant: MiuixButtonVariant.secondary,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MiuixButton(
                  label: '写入钥匙',
                  onTap: () {
                    final KeyRecord record = _isLegacy
                        ? KeyRecord(
                            family: 'legacy',
                            mac: normalizeMac(_mac.text),
                            addrType: _addrType,
                            uid: _uid.text.trim(),
                            pwd: _pwd.text.trim().toUpperCase(),
                          )
                        : KeyRecord(
                            family: 'dk',
                            mac: normalizeMac(_mac.text),
                            addrType: _addrType,
                            slot: _slot.text.trim(),
                            dk: _dk.text.trim().toUpperCase(),
                          );
                    Navigator.of(context).pop(record);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
