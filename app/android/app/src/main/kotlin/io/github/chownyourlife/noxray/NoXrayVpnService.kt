package io.github.chownyourlife.noxray

import android.content.Intent
import android.net.VpnService
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.EventChannel
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

/**
 * The VPN: every app's traffic (or the picked apps') enters Xray through its tun inbound. NoXray itself
 * stays outside, so Xray's own connections don't loop.
 */
class NoXrayVpnService : VpnService() {
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        current = this
        val start = intent?.getStringExtra(EXTRA_START)
        if (start == null && lastStart() == null) {
            // Android started the service by itself (always-on VPN) before NoXray ever connected.
            stop(block = false)
            return START_NOT_STICKY
        }
        emit("connecting")
        worker.execute {
            if (start != null) File(noBackupFilesDir, LAST_START).writeText(start)
            // A start without settings is the always-on VPN: it runs the last ones.
            connect(JSONObject(start ?: lastStart()!!))
        }
        return START_NOT_STICKY
    }

    private fun lastStart(): String? = File(noBackupFilesDir, LAST_START).takeIf { it.exists() }?.readText()

    /** Runs on [worker]. Restarting with the same VPN settings keeps the interface, so nothing slips out meanwhile. */
    private fun connect(start: JSONObject) {
        try {
            Xray.missing?.let { throw IllegalStateException(it) }
            val key = listOf("name", "mtu", "appMode", "apps").joinToString("|") { start.opt(it).toString() }
            // A new interface takes over from the old one at once, so the old one can go right after.
            val fd = tun.takeIf { key == tunKey } ?: builder(start).establish()
                ?: throw IllegalStateException("Android didn't allow NoXray's VPN. Open NoXray and connect again.")
            Xray.stop()
            if (fd !== tun) {
                tun?.close()
                tun = fd
                tunKey = key
            }
            Xray.start(start.getString("config"), start.optString("assets"), fd.fd)?.let {
                throw IllegalStateException("Xray didn't start: $it")
            }
            emit("connected")
        } catch (e: Exception) {
            if (Xray.missing == null) Xray.stop()
            if (start.optBoolean("killSwitch") && tun != null) {
                emit("blocking", e.message)
            } else {
                release()
                emit("failed", e.message)
                stopSelf()
            }
        }
    }

    private fun builder(start: JSONObject): Builder {
        val builder = Builder()
            .setSession(start.optString("name", "NoXray"))
            .setMtu(start.optInt("mtu", 1500))
            // The DNS address is XrayConfigBuilder.tunDNSAddress: Xray answers queries sent there.
            .addAddress("198.18.0.1", 30)
            .addDnsServer("198.18.0.2")
            .addRoute("0.0.0.0", 0)
            // IPv6 is captured too, so it can't go around the proxy.
            .addAddress("fd00:198:18::1", 126)
            .addRoute("::", 0)
        val list = start.optJSONArray("apps")
        val apps = (0 until (list?.length() ?: 0)).map { list!!.getString(it) }.filter { it != packageName }
        // Apps uninstalled since they were picked are skipped.
        when (start.optString("appMode")) {
            "only" -> if (apps.count { runCatching { builder.addAllowedApplication(it) }.isSuccess } == 0) {
                // With no app allowed, Android would send every app through, NoXray included.
                builder.addDisallowedApplication(packageName)
            }
            "bypass" -> (apps + packageName).forEach { runCatching { builder.addDisallowedApplication(it) } }
            else -> builder.addDisallowedApplication(packageName)
        }
        return builder
    }

    /** Stops Xray. With [block] the VPN stays up with nothing behind it, so no app reaches the internet (the kill switch). */
    fun stop(block: Boolean) = worker.execute {
        if (Xray.missing == null) Xray.stop()
        if (block && tun != null) {
            emit("blocking")
        } else {
            release()
            emit("disconnected")
            stopSelf()
        }
    }

    /** Another VPN took over, or the user turned NoXray off in the system settings. */
    override fun onRevoke() = stop(block = false)

    override fun onDestroy() {
        if (current === this) {
            current = null
            // NoXray stops the VPN before the service ends: when something else ends it, Xray mustn't run on unseen.
            worker.execute {
                if (current == null && tun != null) {
                    Xray.stop()
                    release()
                    emit("disconnected")
                }
            }
        }
        super.onDestroy()
    }

    companion object {
        const val EXTRA_START = "start"
        private const val LAST_START = "last-start.json"

        var current: NoXrayVpnService? = null
            private set

        /** Starts and stops in the order they were asked for, off the main thread. */
        private val worker = Executors.newSingleThreadExecutor()
        private var tun: ParcelFileDescriptor? = null
        private var tunKey: String? = null

        private fun release() {
            tun?.close()
            tun = null
            tunKey = null
        }

        /** 'disconnected', 'connecting', 'connected' or 'blocking', for the `status` call. */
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
