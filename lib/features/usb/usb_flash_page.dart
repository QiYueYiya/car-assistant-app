import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_state.dart';
import '../../app/theme/miuix_tokens.dart';
import '../../app/theme/theme_controller.dart';
import '../../core/ota/firmware_release_service.dart'
    show FirmwareManifest, isLocalFirmwareName, kLocalFirmwareExtensions;
import '../../core/usb/usb_flash_controller.dart';
import '../../core/usb/usb_flash_errors.dart';
import '../../core/usb/usb_flash_service.dart';
import '../../shared/widgets/miuix/miuix_card.dart';
import '../../shared/widgets/miuix/miuix_controls.dart';
import '../../shared/widgets/miuix/miuix_indicators.dart';
import '../../shared/widgets/miuix/miuix_navigation.dart';
import '../../shared/widgets/miuix/miuix_overlays.dart';
import '../../shared/widgets/miuix/miuix_pressable.dart';

/// USB 刷写页：插入设备自动接管并检测芯片，选择签名固件 ZIP 后写入 app 分区。
class UsbFlashPage extends StatefulWidget {
  const UsbFlashPage({super.key});

  @override
  State<UsbFlashPage> createState() => _UsbFlashPageState();
}

class _UsbFlashPageState extends State<UsbFlashPage> {
  late final UsbFlashController _controller;
  bool _showLogs = false;

  @override
  void initState() {
    super.initState();
    _controller = AppScope.read(context).usbFlashController;
    _controller.setPageVisible(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _controller.refreshDevices();
    });
  }

  @override
  void dispose() {
    _controller.setPageVisible(false);
    super.dispose();
  }

  Future<void> _pickFirmware() async {
    if (!_controller.hasChip) {
      showMiuixSnackBar(context, usbFlashErrorLabel('no_chip'));
      return;
    }
    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: kLocalFirmwareExtensions,
      );
      if (file == null) return;
      if (!isLocalFirmwareName(file.name)) {
        if (mounted) showMiuixSnackBar(context, usbFlashErrorLabel('invalid_package_name'));
        return;
      }
      final List<int> bytes = await file.readAsBytes();
      if (!mounted) return;
      _controller.selectFirmwareZip(bytes, name: file.name);
      final String error = _controller.errorText;
      if (error.isNotEmpty) showMiuixSnackBar(context, error);
    } catch (_) {
      if (mounted) showMiuixSnackBar(context, usbFlashErrorLabel('invalid_package'));
    }
  }

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (BuildContext context, Widget? _) => _buildPage(context),
    );
  }

  Widget _buildPage(BuildContext context) {
    final colors = context.colors;
    final UsbFlashController controller = _controller;
    final UsbFlashStage stage = controller.stage;
    final bool flashing = stage == UsbFlashStage.flashing;
    final bool detecting = stage == UsbFlashStage.detecting;
    final bool busy = controller.busy;
    final UsbChipInfo? chip = controller.chip;
    final FirmwareManifest? manifest = controller.firmwareManifest;

    final Widget ring = switch (stage) {
      UsbFlashStage.idle => MiuixProgressRing(
          icon: controller.hasFirmware ? Icons.usb_rounded : Icons.cable_rounded,
          value: 0,
          size: 140,
          strokeWidth: 8,
          coreInset: 22,
          iconSize: 36,
        ),
      UsbFlashStage.detecting => const MiuixProgressRing(
          icon: Icons.sync_rounded,
          value: 0.35,
          size: 140,
          strokeWidth: 8,
          coreInset: 22,
          iconSize: 36,
        ),
      UsbFlashStage.flashing => MiuixProgressRing(
          icon: Icons.usb_rounded,
          value: controller.progress / 100,
          size: 140,
          strokeWidth: 8,
          coreInset: 22,
          iconSize: 36,
          centerLabel: '${controller.progress}%',
        ),
      UsbFlashStage.success => const MiuixProgressRing(
          icon: Icons.check_rounded,
          value: 1,
          size: 140,
          strokeWidth: 8,
          coreInset: 22,
          iconSize: 36,
        ),
      UsbFlashStage.error => const MiuixProgressRing(
          icon: Icons.error_outline_rounded,
          value: 0,
          size: 140,
          strokeWidth: 8,
          coreInset: 22,
          iconSize: 36,
        ),
    };

    final String statusTitle = switch (stage) {
      UsbFlashStage.idle => controller.hasFirmware
          ? '准备刷写'
          : (controller.hasChip ? '选择固件' : '等待设备'),
      UsbFlashStage.detecting => '检测中',
      UsbFlashStage.flashing => '刷写中',
      UsbFlashStage.success => '刷写完成',
      UsbFlashStage.error => '刷写失败',
    };

    final String primaryLabel = switch (stage) {
      UsbFlashStage.detecting => '正在检测',
      UsbFlashStage.flashing => '正在刷写',
      UsbFlashStage.success => '完成',
      UsbFlashStage.error => controller.canFlash ? '重试刷写' : '开始刷写',
      UsbFlashStage.idle => '开始刷写',
    };
    final VoidCallback? primaryTap = switch (stage) {
      UsbFlashStage.detecting || UsbFlashStage.flashing => null,
      UsbFlashStage.success => () => Navigator.of(context).pop(),
      _ => controller.canFlash ? controller.startFlash : null,
    };

    return PopScope(
      canPop: !busy,
      child: MiuixScaffold(
        body: Column(
          children: <Widget>[
            MiuixSmallTopAppBar(
              title: 'USB 刷写',
              onBack: () {
                if (busy) return;
                Navigator.of(context).pop();
              },
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  MiuixTokens.pagePadding,
                  4,
                  MiuixTokens.pagePadding,
                  16,
                ),
                children: <Widget>[
                  MiuixCard(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                      child: Column(
                        children: <Widget>[
                          ring,
                          const SizedBox(height: 14),
                          Text(
                            statusTitle,
                            textAlign: TextAlign.center,
                            style: context.type.headline1.copyWith(
                              color: colors.text,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (stage == UsbFlashStage.error && controller.errorText.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 8),
                            Text(
                              controller.errorText,
                              textAlign: TextAlign.center,
                              style: context.type.footnote1.copyWith(color: colors.error),
                            ),
                          ] else if (controller.message.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 8),
                            Text(
                              controller.message,
                              textAlign: TextAlign.center,
                              style: context.type.footnote1.copyWith(color: colors.textSecondary),
                            ),
                          ],
                          if (controller.logs.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 12),
                            MiuixPressable(
                              onTap: () => setState(() => _showLogs = !_showLogs),
                              semanticLabel: _showLogs ? '收起刷写日志' : '查看刷写日志',
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: <Widget>[
                                    Text(
                                      _showLogs ? '收起刷写日志' : '查看刷写日志',
                                      style: context.type.footnote1.copyWith(color: colors.textTertiary),
                                    ),
                                    Icon(
                                      _showLogs
                                          ? Icons.keyboard_arrow_up_rounded
                                          : Icons.keyboard_arrow_down_rounded,
                                      size: 18,
                                      color: colors.textTertiary,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (_showLogs)
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: colors.cardHigh,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  controller.logs.join('\n'),
                                  style: context.type.footnote2.copyWith(
                                    color: colors.textSecondary,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  MiuixCard(
                    child: Column(
                      children: <Widget>[
                        if (!controller.usbHostAvailable)
                          _noticeRow(context, Icons.usb_off_rounded, '当前设备不支持 USB OTG 主机模式。')
                        else if (controller.devices.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    '未检测到 USB 设备',
                                    style: context.type.footnote1.copyWith(color: colors.textSecondary),
                                  ),
                                ),
                                MiuixIconButton(
                                  icon: Icons.refresh_rounded,
                                  tooltip: '刷新 USB 设备',
                                  onTap: busy || controller.loadingDevices ? null : controller.refreshDevices,
                                ),
                              ],
                            ),
                          )
                        else ...<Widget>[
                          for (int i = 0; i < controller.devices.length; i++) ...<Widget>[
                            if (i > 0) const MiuixDivider(),
                            _deviceRow(context, controller, controller.devices[i], busy),
                          ],
                          const MiuixDivider(),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    _chipLabel(chip),
                                    style: context.type.footnote1.copyWith(color: colors.text),
                                  ),
                                ),
                                MiuixIconButton(
                                  icon: Icons.refresh_rounded,
                                  tooltip: '刷新 USB 设备',
                                  onTap: busy || controller.loadingDevices ? null : controller.refreshDevices,
                                ),
                                const SizedBox(width: 4),
                                MiuixButton(
                                  label: detecting ? '检测中…' : (chip == null ? '检测芯片' : '重新检测'),
                                  variant: MiuixButtonVariant.secondary,
                                  expanded: false,
                                  height: 36,
                                  onTap: busy || controller.selectedDeviceId.isEmpty
                                      ? null
                                      : controller.detectChip,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  MiuixCard(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          MiuixButton(
                            label: controller.hasFirmware ? '更换固件' : '选择固件',
                            variant: MiuixButtonVariant.secondary,
                            onTap: busy || !controller.hasChip ? null : _pickFirmware,
                          ),
                          if (manifest != null) ...<Widget>[
                            const SizedBox(height: 10),
                            _firmwareSummary(context, manifest),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              minimum: const EdgeInsets.only(bottom: 16),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: <Widget>[
                    if (flashing) ...<Widget>[
                      Expanded(
                        child: MiuixButton(
                          label: '取消',
                          variant: MiuixButtonVariant.secondary,
                          onTap: controller.cancelFlash,
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: MiuixButton(
                        label: primaryLabel,
                        onTap: primaryTap,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _chipLabel(UsbChipInfo? chip) {
    if (chip == null) return '';
    final String name = chip.displayName.isEmpty ? chip.chip.toUpperCase() : chip.displayName;
    final String mac = (chip.mac ?? '').trim();
    return mac.isEmpty ? name : '$name · MAC $mac';
  }

  Widget _noticeRow(BuildContext context, IconData icon, String text) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 20, color: colors.textTertiary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: context.type.footnote1.copyWith(color: colors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _deviceRow(
    BuildContext context,
    UsbFlashController controller,
    UsbDeviceInfo device,
    bool busy,
  ) {
    final colors = context.colors;
    final bool selected = device.id == controller.selectedDeviceId;
    return MiuixPreferenceRow(
      title: device.summary.isEmpty ? device.displayName : device.summary,
      leading: Icon(Icons.usb_rounded, size: 22, color: selected ? colors.primary : colors.textSecondary),
      trailing: Icon(
        selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
        size: 22,
        color: selected ? colors.primary : colors.textTertiary,
      ),
      onTap: busy ? null : () => controller.selectDevice(device.id),
      semanticLabel: '选择 ${device.displayName}',
    );
  }

  Widget _firmwareSummary(BuildContext context, FirmwareManifest manifest) {
    final colors = context.colors;
    final String boardLabel = switch (manifest.board) {
      'esp32c3' => 'ESP32-C3',
      'esp32s3' => 'ESP32-S3',
      _ => manifest.board.toUpperCase(),
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: colors.cardHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _kv(context, '版本', manifest.version),
          _kv(context, '板型', boardLabel),
          _kv(context, '大小', _formatBytes(manifest.size)),
        ],
      ),
    );
  }

  Widget _kv(BuildContext context, String key, String value) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 52,
            child: Text(
              key,
              style: context.type.footnote1.copyWith(color: colors.textTertiary),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: context.type.footnote1.copyWith(color: colors.text),
            ),
          ),
        ],
      ),
    );
  }
}
