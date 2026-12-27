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

/// USB 刷写页：OTG 直连 ESP32-C3/S3，检测芯片后用签名固件 ZIP 写入 app 分区。
/// 不依赖蓝牙连接，入口在设备页。
class UsbFlashPage extends StatefulWidget {
  const UsbFlashPage({super.key});

  @override
  State<UsbFlashPage> createState() => _UsbFlashPageState();
}

class _UsbFlashPageState extends State<UsbFlashPage> {
  bool _showLogs = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppScope.read(context).usbFlashController.refreshDevices();
    });
  }

  Future<void> _pickFirmware(BuildContext context, UsbFlashController controller) async {
    if (!controller.hasChip) {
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
        if (context.mounted) showMiuixSnackBar(context, usbFlashErrorLabel('invalid_package_name'));
        return;
      }
      final List<int> bytes = await file.readAsBytes();
      if (!context.mounted) return;
      controller.selectFirmwareZip(bytes, name: file.name);
      final String error = controller.errorText;
      if (error.isNotEmpty) showMiuixSnackBar(context, error);
    } catch (_) {
      if (context.mounted) showMiuixSnackBar(context, usbFlashErrorLabel('invalid_package'));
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
    final AppState state = AppScope.read(context);
    final UsbFlashController controller = state.usbFlashController;
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) => _buildPage(context, controller),
    );
  }

  Widget _buildPage(BuildContext context, UsbFlashController controller) {
    final colors = context.colors;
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
      UsbFlashStage.idle => controller.hasFirmware ? '准备刷写' : '等待连接与选择固件',
      UsbFlashStage.detecting => '检测芯片中',
      UsbFlashStage.flashing => '正在刷写',
      UsbFlashStage.success => '刷写完成',
      UsbFlashStage.error => '操作失败',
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
                if (busy) {
                  showMiuixSnackBar(context, '正在处理中，请等待完成或取消。');
                  return;
                }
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
                      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  '1. 连接 USB 设备',
                                  style: context.type.subtitle.copyWith(color: colors.textSecondary),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '用 OTG 数据线连接 ESP32-C3 / ESP32-S3 的原生 USB 或串口芯片（CH340、CP2102、FTDI）。',
                                  style: context.type.footnote1.copyWith(color: colors.textTertiary),
                                ),
                              ],
                            ),
                          ),
                          MiuixIconButton(
                            icon: Icons.refresh_rounded,
                            tooltip: '刷新 USB 设备',
                            onTap: busy || controller.loadingDevices ? null : controller.refreshDevices,
                          ),
                        ],
                      ),
                    ),
                  ),
                  MiuixCard(
                    child: Column(
                      children: <Widget>[
                        if (!controller.usbHostAvailable)
                          _noticeRow(
                            context,
                            icon: Icons.usb_off_rounded,
                            text: '当前设备不支持 USB OTG 主机模式。',
                          )
                        else if (controller.loadingDevices && controller.devices.isEmpty)
                          _noticeRow(
                            context,
                            icon: Icons.usb_rounded,
                            text: '正在扫描 USB 设备…',
                          )
                        else if (controller.devices.isEmpty)
                          _noticeRow(
                            context,
                            icon: Icons.usb_rounded,
                            text: '未检测到 USB 串口设备，请插入 OTG 数据线后点击刷新。',
                          )
                        else
                          for (int i = 0; i < controller.devices.length; i++) ...<Widget>[
                            if (i > 0) const MiuixDivider(),
                            _deviceRow(context, controller, controller.devices[i], busy),
                          ],
                        const MiuixDivider(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              MiuixButton(
                                label: detecting ? '正在检测芯片…' : '检测芯片',
                                variant: MiuixButtonVariant.secondary,
                                onTap: busy || controller.selectedDeviceId.isEmpty
                                    ? null
                                    : controller.detectChip,
                              ),
                              if (chip != null) ...<Widget>[
                                const SizedBox(height: 10),
                                _chipSummary(context, chip),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  MiuixCard(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Text(
                            '2. 选择固件包',
                            style: context.type.subtitle.copyWith(color: colors.textSecondary),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '选择与芯片匹配的固件 ZIP（car-assistant-firmware-v版本-板型.zip，含 manifest.json、manifest.sig 与 firmware.bin）。'
                            '校验签名与 SHA-256 后写入 app 分区（0x10000），保留引导程序与设备配置。',
                            style: context.type.footnote1.copyWith(color: colors.textTertiary),
                          ),
                          const SizedBox(height: 12),
                          MiuixButton(
                            label: controller.hasFirmware ? '重新选择固件包' : '选择固件包 ZIP',
                            variant: MiuixButtonVariant.secondary,
                            onTap: busy || !controller.hasChip
                                ? null
                                : () => _pickFirmware(context, controller),
                          ),
                          if (!controller.hasChip) ...<Widget>[
                            const SizedBox(height: 8),
                            Text(
                              '请先完成芯片检测，再选择对应板型的固件包。',
                              style: context.type.footnote1.copyWith(color: colors.textTertiary),
                            ),
                          ],
                          if (manifest != null) ...<Widget>[
                            const SizedBox(height: 10),
                            _firmwareSummary(context, manifest, controller.firmwareName),
                          ],
                        ],
                      ),
                    ),
                  ),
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

  Widget _noticeRow(BuildContext context, {required IconData icon, required String text}) {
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
      subtitle: device.isNativeUsb ? '原生 USB 接口' : device.driverKind,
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

  Widget _chipSummary(BuildContext context, UsbChipInfo chip) {
    final colors = context.colors;
    final String mac = (chip.mac ?? '').trim();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.cardHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.memory_rounded, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '已识别芯片：${chip.displayName.isEmpty ? chip.chip.toUpperCase() : chip.displayName}'
                  '${mac.isEmpty ? '' : ' · MAC $mac'}',
                  style: context.type.footnote1.copyWith(color: colors.text),
                ),
              ),
            ],
          ),
          if (chip.secureDownloadMode) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '设备处于安全下载模式，无法读取 MAC，仍可刷写已签名固件。',
              style: context.type.footnote2.copyWith(color: colors.textTertiary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _firmwareSummary(BuildContext context, FirmwareManifest manifest, String name) {
    final colors = context.colors;
    final String boardLabel = switch (manifest.board) {
      'esp32c3' => 'ESP32-C3',
      'esp32s3' => 'ESP32-S3',
      _ => manifest.board.toUpperCase(),
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: colors.cardHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _kv(context, '固件版本', manifest.version),
          _kv(context, '设备类型', boardLabel),
          _kv(context, '镜像大小', _formatBytes(manifest.size)),
          _kv(context, '校验状态', '签名与 SHA-256 已通过'),
          if (manifest.changelog.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              '更新日志',
              style: context.type.footnote2.copyWith(color: colors.textTertiary),
            ),
            const SizedBox(height: 4),
            for (final String line in manifest.changelog.take(5))
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '· $line',
                  style: context.type.footnote2.copyWith(color: colors.textSecondary),
                ),
              ),
          ],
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
            width: 76,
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
