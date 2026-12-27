package top.qiyueyi.carassistant.usb

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Dart <-> Android USB 刷写桥：列出 USB 串口设备、检测芯片、通过 esptool 协议写入 app 分区，
 * 并通过事件通道回传进度与日志。
 */
internal class UsbFlashBridge(
    context: Context,
    messenger: BinaryMessenger
) : MethodChannel.MethodCallHandler {
    private val appContext = context.applicationContext
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = MethodChannel(messenger, EVENT_CHANNEL)
    private val provider = AndroidUsbSerialProvider(appContext)
    private val flasher = Esp32Flasher(stubProvider = AndroidStubProvider(appContext))
    private val mainHandler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "car-assistant-usb-flash")
    }
    @Volatile private var activeThread: Thread? = null
    @Volatile private var busy = false

    init {
        methodChannel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasUsbHost" -> result.success(provider.hasUsbHost())
            "listDevices" -> result.success(listDevices())
            "detectChip" -> {
                val deviceId = call.argument<String>("deviceId")
                if (deviceId.isNullOrEmpty()) {
                    result.error("invalid_args", "未选择 USB 设备。", null)
                    return
                }
                runOnWorker(result) { detectChip(deviceId) }
            }
            "flash" -> {
                val deviceId = call.argument<String>("deviceId")
                val chip = call.argument<String>("chip")
                val imageName = call.argument<String>("imageName")
                val address = call.argument<Int>("address")
                val bytes = call.argument<ByteArray>("bytes")
                if (deviceId.isNullOrEmpty() || chip.isNullOrEmpty() || imageName.isNullOrEmpty() ||
                    address == null || bytes == null || bytes.isEmpty()) {
                    result.error("invalid_args", "刷写参数不完整。", null)
                    return
                }
                runOnWorker(result) {
                    flash(deviceId, chip, imageName, address, bytes)
                }
            }
            "cancelFlash" -> {
                activeThread?.interrupt()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun listDevices(): List<Map<String, Any?>> {
        if (!provider.hasUsbHost()) return emptyList()
        return provider.listDevices().map { device ->
            mapOf(
                "id" to device.id,
                "displayName" to device.displayName,
                "vendorId" to device.vendorId,
                "productId" to device.productId,
                "serialNumber" to device.serialNumber,
                "driverKind" to device.driverKind.displayHint,
                "summary" to device.summaryLabel(),
                "isNativeUsb" to device.isEspressifNative,
                "likelyEsp" to device.likelyEsp
            )
        }
    }

    private fun detectChip(deviceId: String): Map<String, Any?> {
        val device = provider.listDevices().firstOrNull { it.id == deviceId }
            ?: throw FlasherError("找不到所选 USB 设备，请检查 OTG 连接并刷新列表。")
        provider.open(device, 115200).use { conn ->
            val detected = flasher.detect(conn)
            return mapOf(
                "chip" to detected.chip,
                "displayName" to detected.chipDisplayName,
                "mac" to detected.mac,
                "secureDownloadMode" to detected.secureDownloadMode
            )
        }
    }

    private fun flash(
        deviceId: String,
        chip: String,
        imageName: String,
        address: Int,
        bytes: ByteArray
    ): Map<String, Any?> {
        if (busy) throw FlasherError("已有刷写任务正在进行，请等待完成。")
        busy = true
        activeThread = Thread.currentThread()
        try {
            val devices = provider.listDevices()
            val anchor = PortAnchor(deviceId, devices)
            val resolved = anchor.resolve(devices)
                ?: throw FlasherError("找不到目标开发板，请返回重新选择设备并检测芯片。")
            val images = listOf(FlashImage(address, imageName, bytes))
            val listener = FlashProgressListener { phase, percent, message, recordLog ->
                mainHandler.post {
                    eventChannel.invokeMethod(
                        "progress",
                        mapOf(
                            "phase" to phase,
                            "percent" to percent,
                            "message" to message,
                            "recordLog" to recordLog
                        )
                    )
                }
            }
            provider.open(resolved, 115200).use { conn ->
                val checkBoard = {
                    requireBoard(resolved, conn.descriptor)
                    requireBoard(resolved, anchor.resolve(provider.listDevices()))
                }
                checkBoard()
                flasher.flash(
                    connection = conn,
                    expectedChipId = chip,
                    flashMode = "dio",
                    flashFreq = "80m",
                    flashSize = "4MB",
                    images = images,
                    eraseNvs = false,
                    checkBoard = checkBoard,
                    consentValid = { true },
                    listener = listener
                )
            }
            return mapOf("ok" to true)
        } finally {
            activeThread = null
            busy = false
            // Clear interrupt status left by a cancel request so the worker thread stays usable.
            Thread.interrupted()
        }
    }

    private fun runOnWorker(result: MethodChannel.Result, task: () -> Any?) {
        worker.execute {
            val outcome = try {
                Result.success(task())
            } catch (error: Throwable) {
                Result.failure(error)
            }
            mainHandler.post {
                outcome.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { error ->
                        val (code, message) = describeError(error)
                        result.error(code, message, null)
                    }
                )
            }
        }
    }

    private fun describeError(error: Throwable): Pair<String, String> {
        val message = error.message?.trim().orEmpty()
        return when (error) {
            is UsbPermissionError -> "permission_denied" to message.ifEmpty { "未获得 USB 设备访问权限，请在系统弹窗中点击「允许」后重试。" }
            is UsbReadError -> "usb_read_failed" to message.ifEmpty { "USB 读取失败，请重新插拔 OTG 后重试。" }
            is FlasherError -> "flash_failed" to message.ifEmpty { "USB 刷写失败，请检查连接后重试。" }
            is SecurityException -> "permission_denied" to "没有 USB 访问权限，请在系统弹窗中点击「允许」后重试。"
            else -> "usb_error" to "USB 操作失败，请检查 OTG 连接后重试。"
        }
    }

    companion object {
        const val METHOD_CHANNEL = "top.qiyueyi.carassistant/usb_flash"
        const val EVENT_CHANNEL = "top.qiyueyi.carassistant/usb_flash_events"
    }
}
