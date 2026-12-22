import '../protocol/byd_models.dart';
import 'models.dart';

/// AutoConfig（APP 领域模型）与 BydAutoConfig（BLE TLV 模型）的唯一映射入口。
extension AutoConfigMapper on AutoConfig {
  BydAutoConfig toBydAuto() => BydAutoConfig(
        autoUnlock: autoUnlock,
        autoLock: autoLock,
        autoEnabled: autoEnabled,
        unlockAc: unlockAc,
        lockPowerOff: lockPowerOff,
        lockCloseWindows: lockCloseWindows,
        powerCmd: powerCmd,
        windowCmd: windowCmd,
        near: near,
        far: far,
        cooldown: cooldown,
        timeout: timeout,
        nearSamples: nearSamples,
        farSamples: farSamples,
        lockStepMs: lockStepMs,
      );
}

extension BydAutoConfigMapper on BydAutoConfig {
  AutoConfig toAutoConfig() => AutoConfig(
        autoUnlock: autoUnlock,
        autoLock: autoLock,
        autoEnabled: autoEnabled,
        unlockAc: unlockAc,
        lockPowerOff: lockPowerOff,
        lockCloseWindows: lockCloseWindows,
        powerCmd: powerCmd,
        windowCmd: windowCmd,
        near: near,
        far: far,
        cooldown: cooldown,
        timeout: timeout,
        nearSamples: nearSamples,
        farSamples: farSamples,
        lockStepMs: lockStepMs,
      );
}
