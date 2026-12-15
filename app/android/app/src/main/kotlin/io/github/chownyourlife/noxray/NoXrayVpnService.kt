package io.github.chownyourlife.noxray

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.util.Log
import io.flutter.plugin.common.EventChannel
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit

/**
 * The VPN: every app's traffic (or the picked apps') enters Xray through its tun inbound. NoXray itself
 * stays outside, so Xray's own connections don't loop.
 */
class NoXrayVpnService : VpnService() {
    override fun onCreate() {
        super.onCreate()
        appContext = applicationContext
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        current = this
        pendingRetry?.cancel(false)
        val start = intent?.getStringExtra(EXTRA_START)
        if (start == null && lastStart() == null) {
            // Android started the service by itself (always-on VPN) before NoXray ever connected.
            stop(block = false)
            return START_NOT_STICKY
        }
        emit("connecting")
        worker.execute {
            if (start != null) File(noBackupFilesDir, LAST_START).writeText(start)
            // A start without settings (always-on VPN, tile, widget, shortcut, automation, boot) runs the last ones.
            // Nobody watches those in the app, so a failed one is retried.
            connect(JSONObject(start ?: lastStart()!!), retry = if (start == null) 0 else null)
        }
        return START_NOT_STICKY
    }

    private fun lastStart(): String? = File(noBackupFilesDir, LAST_START).takeIf { it.exists() }?.readText()

    /**
     * Runs on [worker]. Restarting with the same VPN settings keeps the interface, so nothing slips out meanwhile.
     * [retry] counts the failed restarts so far; null when the user waits on this start in the app, which then fails at once.
     */
    private fun connect(start: JSONObject, retry: Int? = null) {
        running = null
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
            // A crashed run leaves its Unix sockets behind (Paths.runDir in Dart is filesDir/run), and Xray won't bind over them.
            for (name in listOf("http.sock", "metrics.sock")) File(filesDir, "run/$name").delete()
            Xray.start(start.getString("config"), start.optString("assets"), fd.fd)?.let {
                throw IllegalStateException("Xray didn't start: $it")
            }
            running = start
            watchNetwork()
            emit("connected")
        } catch (e: Exception) {
            if (Xray.missing == null) Xray.stop()
            // Xray can't tell when it stops, so a failed restart is how an unexpected stop shows: up to 3 more tries,
            // 2, 4 and 6 s apart, with "Reconnect automatically" on. The interface stays up meanwhile, so nothing leaks.
            val reconnect = Controls.prefs(this).getBoolean(Controls.AUTO_RECONNECT, true)
            if (retry != null && retry < 3 && reconnect && tun != null && Xray.missing == null) {
                val delay = 2L * (retry + 1)
                Log.i(TAG, "Xray didn't start (${e.message}); retry ${retry + 1} of 3 in $delay s")
                emit("connecting")
                pendingRetry = worker.schedule({ connect(start, retry + 1) }, delay, TimeUnit.SECONDS)
                return
            }
            // The current setting: it may have changed since this start request was saved (tile, always-on, restarts).
            val killSwitch = Controls.prefs(this).getBoolean(Controls.KILL_SWITCH, start.optBoolean("killSwitch"))
            if (killSwitch && tun != null) {
                emit("blocking", e.message)
            } else {
                release()
                emit("failed", e.message)
                stopSelf()
            }
        }
    }

    /**
     * Follows the default network while the VPN runs. Xray's sockets stay bound to the network they were opened on,
     * so after a switch (Wi-Fi to mobile data) they would hang: Xray restarts on the new one.
     */
    private fun watchNetwork() {
        if (unwatch != null) return
        val connectivity = getSystemService(ConnectivityManager::class.java)
        val callback = object : ConnectivityManager.NetworkCallback() {
            private var last: Network? = null

            override fun onAvailable(network: Network) {
                setUnderlyingNetworks(arrayOf(network))
                val changed = last != null && last != network
                last = network
                if (changed) worker.execute {
                    val start = running ?: return@execute
                    Log.i(TAG, "The network changed to $network: restarting Xray")
                    connect(start, retry = 0)
                }
            }

            // [last] stays, so whatever network comes next counts as a change.
            override fun onLost(network: Network) {
                if (network == last) setUnderlyingNetworks(null)
            }
        }
        // The best non-VPN network is the one the system uses. registerDefaultNetworkCallback reported NoXray's own VPN here.
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        connectivity.requestNetwork(request, callback)
        unwatch = { connectivity.unregisterNetworkCallback(callback) }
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
    fun stop(block: Boolean) {
        pendingRetry?.cancel(false)
        worker.execute {
            running = null
            if (Xray.missing == null) Xray.stop()
            if (block && tun != null) {
                emit("blocking")
            } else {
                release()
                emit("disconnected")
                stopSelf()
            }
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
        private const val TAG = "NoXray"

        fun hasLastStart(context: Context) = File(context.noBackupFilesDir, LAST_START).exists()

        var current: NoXrayVpnService? = null
            private set

        /** Starts and stops in the order they were asked for, off the main thread. */
        private val worker = Executors.newSingleThreadScheduledExecutor()
        private var pendingRetry: Future<*>? = null
        private var tun: ParcelFileDescriptor? = null
        private var tunKey: String? = null
        /** The start request Xray runs now; null while it doesn't. */
        private var running: JSONObject? = null
        private var unwatch: (() -> Unit)? = null
        /** For redrawing the tile and widgets on each state change. */
        private var appContext: Context? = null

        private fun release() {
            unwatch?.invoke()
            unwatch = null
            running = null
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
            main.post {
                events?.success(mapOf("state" to value, "message" to message))
                appContext?.let(Controls::refresh)
            }
        }
    }
}
