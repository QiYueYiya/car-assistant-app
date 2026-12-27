package top.qiyueyi.carassistant

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import top.qiyueyi.carassistant.usb.UsbFlashBridge

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 仅注册 USB 刷写通道；保持默认 FlutterActivity 行为，不设置任何防截屏标志。
        UsbFlashBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
    }
}
