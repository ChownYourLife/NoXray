package io.github.chownyourlife.noxray

import android.content.Intent
import android.net.VpnService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** The `noxray/vpn` channels (contract in lib/platform/mobile_vpn.dart). */
class MainActivity : FlutterActivity() {
    private var pendingPrepare: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "noxray/vpn").setMethodCallHandler { call, result ->
            when (call.method) {
                "prepare" -> {
                    call.argument<String>("assets")?.let(::copyGeoFiles)
                    val consent = VpnService.prepare(this)
                    if (consent == null) {
                        result.success(true)
                    } else {
                        pendingPrepare?.success(false)
                        pendingPrepare = result
                        startActivityForResult(consent, VPN_CONSENT)
                    }
                }
                "start" -> {
                    val intent = Intent(this, NoXrayVpnService::class.java)
                        .putExtra(NoXrayVpnService.EXTRA_CONFIG, call.argument<String>("config"))
                        .putExtra(NoXrayVpnService.EXTRA_ASSETS, call.argument<String>("assets"))
                        .putExtra(NoXrayVpnService.EXTRA_NAME, call.argument<String>("name"))
                        .putExtra(NoXrayVpnService.EXTRA_MTU, call.argument<Int>("mtu") ?: 1500)
                    startService(intent)
                    result.success(null)
                }
                "stop" -> {
                    NoXrayVpnService.current?.shutdown() ?: NoXrayVpnService.emit("disconnected")
                    result.success(null)
                }
                "status" -> result.success(NoXrayVpnService.state)
                // Delay tests: Xray loads the config off the main thread.
                "startTest" -> Thread {
                    val error = Xray.missing ?: Xray.startTest(
                        call.argument<String>("id")!!, call.argument<String>("config")!!, call.argument<String>("assets")!!,
                    )
                    runOnUiThread { result.success(error) }
                }.start()
                "stopTest" -> Thread {
                    if (Xray.missing == null) Xray.stopTest(call.argument<String>("id")!!)
                    runOnUiThread { result.success(null) }
                }.start()
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, "noxray/vpn/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                NoXrayVpnService.events = events
            }

            override fun onCancel(arguments: Any?) {
                NoXrayVpnService.events = null
            }
        })
    }

    @Deprecated("FlutterActivity is a plain Activity: this is how it gets results.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != VPN_CONSENT) return
        pendingPrepare?.success(resultCode == RESULT_OK)
        pendingPrepare = null
    }

    /** Puts the geo files shipped in the APK (assets/core) into the app's geo folder, once. */
    private fun copyGeoFiles(folder: String) {
        for (name in listOf("geoip.dat", "geosite.dat")) {
            val target = File(folder, name)
            if (target.exists()) continue
            try {
                val staging = File(folder, "$name.new")
                assets.open("core/$name").use { input -> staging.outputStream().use { input.copyTo(it) } }
                staging.renameTo(target)
            } catch (e: java.io.IOException) {
                // Not in this build: routing works without the geo rules.
            }
        }
    }

    companion object {
        private const val VPN_CONSENT = 0x4e58
    }
}
