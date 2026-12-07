package io.github.chownyourlife.noxray

import android.content.Intent
import android.net.VpnService
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.EventChannel

/** The VPN: every app's traffic enters Xray through its tun inbound. NoXray itself stays outside, so Xray's own connections don't loop. */
class NoXrayVpnService : VpnService() {
    private var tun: ParcelFileDescriptor? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val config = intent?.getStringExtra(EXTRA_CONFIG)
        if (intent?.action == ACTION_STOP || config == null) {
            // A stop, or Android starting the service by itself (always-on VPN), when there's no config to run.
            shutdown()
            return START_NOT_STICKY
        }
        current = this
        emit("connecting")
        val assets = intent.getStringExtra(EXTRA_ASSETS) ?: ""
        val name = intent.getStringExtra(EXTRA_NAME) ?: "NoXray"
        val mtu = intent.getIntExtra(EXTRA_MTU, 1500)
        // Xray takes a moment to load the config and geo files: not on the main thread.
        Thread { connect(config, assets, name, mtu) }.start()
        return START_NOT_STICKY
    }

    @Synchronized
    private fun connect(config: String, assets: String, name: String, mtu: Int) {
        try {
            Xray.missing?.let { throw IllegalStateException(it) }
            Xray.stop()
            tun?.close()
            tun = null
            val fd = Builder()
                .setSession(name)
                .setMtu(mtu)
                // The DNS address is XrayConfigBuilder.tunDNSAddress: Xray answers queries sent there.
                .addAddress("198.18.0.1", 30)
                .addDnsServer("198.18.0.2")
                .addRoute("0.0.0.0", 0)
                // IPv6 is captured too, so it can't go around the proxy.
                .addAddress("fd00:198:18::1", 126)
                .addRoute("::", 0)
                .addDisallowedApplication(packageName)
                .establish() ?: throw IllegalStateException("Android didn't allow NoXray's VPN. Open NoXray and connect again.")
            Xray.start(config, assets, fd.fd)?.let {
                fd.close()
                throw IllegalStateException("Xray didn't start: $it")
            }
            tun = fd
            emit("connected")
        } catch (e: Exception) {
            stopVpn()
            emit("failed", e.message)
            stopSelf()
        }
    }

    @Synchronized
    private fun stopVpn() {
        if (Xray.missing == null) Xray.stop()
        tun?.close()
        tun = null
    }

    fun shutdown() {
        stopVpn()
        emit("disconnected")
        stopSelf()
    }

    /** Another VPN took over, or the user turned NoXray off in the system settings. */
    override fun onRevoke() = shutdown()

    override fun onDestroy() {
        stopVpn()
        if (current === this) current = null
        super.onDestroy()
    }

    companion object {
        const val ACTION_STOP = "io.github.chownyourlife.noxray.STOP"
        const val EXTRA_CONFIG = "config"
        const val EXTRA_ASSETS = "assets"
        const val EXTRA_NAME = "name"
        const val EXTRA_MTU = "mtu"

        var current: NoXrayVpnService? = null
            private set

        /** 'disconnected', 'connecting' or 'connected', for the `status` call. */
        @Volatile var state = "disconnected"
            private set

        /** The Flutter side's event stream, while the app is open. */
        var events: EventChannel.EventSink? = null

        private val main = Handler(Looper.getMainLooper())

        fun emit(value: String, message: String? = null) {
            state = if (value == "failed") "disconnected" else value
            main.post { events?.success(mapOf("state" to value, "message" to message)) }
        }
    }
}
