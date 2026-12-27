import '../protocol/byd_models.dart';
import '../protocol/byd_protocol.dart';

/// BLE 传输层抽象：会话状态、请求、OTA 数据与扫描。
/// 业务层依赖该接口，测试可注入内存实现；`services/ble/byd_ble_client.dart` 中的 BydBleClient 为基于 flutter_blue_plus 的默认实现。
abstract class BleTransport {
  BydLinkState get state;
  String get lastError;
  BydSystemInfo? get info;
  String get deviceName;
  String get deviceMac;
  /// 每次 BLE 会话进入 ready 自增，用于确认设备确实经历了重启后的新连接。
  int get readyEpoch;

  set onStateChanged(void Function(BydLinkState state, String reason)? callback);
  set onEvent(void Function(int opcode, TlvReader tlv)? callback);

  Future<void> connectToSystemDevice();
  Future<void> connectToMac(String mac);

  /// 发起配对：连接设备并通过系统配对流程绑定。
  /// [onBootConfirmRequired] 在设备进入等待 BOOT 按键确认阶段时回调。
  Future<void> pairToMac(
    String mac, {
    void Function()? onPairingRequested,
    void Function()? onBootConfirmRequired,
  });
  Future<void> reconnectNow();
  Future<void> disconnect();
  void markDisconnected(String reason);
  Future<bool> removeSystemBond(String mac);

  Future<BydReply> request(
    int opcode, {
    void Function(TlvWriter w)? build,
    bool ota = false,
    Duration timeout = const Duration(seconds: 5),
  });
  Future<void> writeOtaData(List<int> frame);

  Future<BydBleStatus> readBleStatus({Duration timeout = const Duration(seconds: 5)});
  Future<BydAutoConfig> readAutoConfig();
  Future<BydOtaInfo> readOtaInfo();
  Future<BydControlResult> readControlResult();
  /// 直接请求 system.info 获取当前固件版本，不复用连接握手时缓存的信息。
  Future<BydSystemInfo> readSystemInfo({Duration timeout = const Duration(seconds: 5)});

  Future<void> startScan({
    required void Function(List<DiscoveredDevice> devices) onResults,
    int seconds = 15,
  });
  Future<void> stopScan();

  void dispose();
}
