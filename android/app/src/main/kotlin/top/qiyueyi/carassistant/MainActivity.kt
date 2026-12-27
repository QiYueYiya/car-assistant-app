package top.qiyueyi.carassistant

import android.content.Intent
import android.hardware.usb.UsbManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import top.qiyueyi.carassistant.usb.UsbFlashBridge

class MainActivity : FlutterActivity() {
    private var usbFlashBridge: UsbFlashBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 仅注册 USB 刷写通道；保持默认 FlutterActivity 行为，不设置任何防截屏标志。
        val bridge = UsbFlashBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        usbFlashBridge = bridge
        handleUsbAttachIntent(intent, bridge)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        usbFlashBridge?.let { handleUsbAttachIntent(intent, it) }
    }

    private fun handleUsbAttachIntent(intent: Intent?, bridge: UsbFlashBridge) {
        if (intent?.action != UsbManager.ACTION_USB_DEVICE_ATTACHED) return
        bridge.onUsbAttached(UsbFlashBridge.deviceIdFromIntent(intent))
    }
}
