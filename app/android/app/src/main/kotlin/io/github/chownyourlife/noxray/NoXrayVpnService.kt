package io.github.chownyourlife.noxray

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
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
 *
 * Lifecycle and blocking model:
 * - Promoted to a foreground service immediately in [onStartCommand] so background starts (boot, Quick Settings
 *   tile, widget, always-on) comply with Android 8-14+ foreground-service rules and show a persistent notification
 *   with a Disconnect action.
 * - Uses [START_NOT_STICKY] so Android does not blindly recreate a stale service instance with a null Intent after
 *   process death; persistent reconnection across process termination is delegated to Android's Always-on VPN or
 *   explicit user/boot triggers.
 * - In-app kill switch ("blocking" state) holds the TUN interface open without Xray behind it while this service
 *   is alive. Explicit teardown (`stop(block = false)`), revocation ([onRevoke]), or service destruction releases
 *   the TUN interface; unlike Android's OS-level Always-on VPN "Block connections without VPN" lockdown, an in-app
 *   blocking state cannot outlive service teardown or app termination.
 */
class NoXrayVpnService : VpnService() {
    private var inForeground = false
    @Volatile private var destroyed = false
    private var sessionName: String = "NoXray"

    private class OnlySelectedAppsMissingException(message: String) : IllegalStateException(message)

    override fun onCreate() {
        super.onCreate()
        appContext = applicationContext
        ensureNotificationChannels()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        current = this
        pendingRetry?.cancel(false)

        // Handle notification Disconnect action before promoting/starting a new tunnel.
        if (intent?.action == ACTION_DISCONNECT) {
            if (!inForeground) {
                promoteForeground(statusText = getString(R.string.state_disconnected), blocking = false)
            }
            // Notification Disconnect intentionally tears down the tunnel and exits the service
            // (releasing any in-app blocking state; OS-level Always-on lockdown remains controlled by Android).
            stop(block = false)
            return START_NOT_STICKY
        }

        val start = intent?.getStringExtra(EXTRA_START)
        val saved = start ?: lastStart()
        sessionName = saved?.let { runCatching { JSONObject(it).optString("name").ifBlank { null } }.getOrNull() }
            ?: getString(R.string.app_name)

        // Promote to foreground immediately on every start command (required within 5s after startForegroundService
        // on Android 8+ and with FOREGROUND_SERVICE_TYPE_SPECIAL_USE on Android 14+).
        promoteForeground(statusText = getString(R.string.notif_connecting, sessionName), blocking = false)

        if (saved == null) {
            // Android started the service by itself (always-on VPN) before NoXray ever connected.
            stop(block = false)
            return START_NOT_STICKY
        }

        cancelAlertNotification()
        emit("connecting")
        worker.execute {
            if (start != null) File(noBackupFilesDir, LAST_START).writeText(start)
            // A start without settings (always-on VPN, tile, widget, shortcut, automation, boot) runs the last ones.
            // Nobody watches those in the app, so a failed one is retried.
            connect(JSONObject(saved), retry = if (start == null) 0 else null)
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
        val name = start.optString("name").ifBlank { getString(R.string.app_name) }
        sessionName = name
        try {
            Xray.missing?.let { throw IllegalStateException(it) }
            val resolvedApps = if (start.optString("appMode") == "only") {
                selectedApps(start).filter { pkg -> runCatching { packageManager.getApplicationInfo(pkg, 0) }.isSuccess }
            } else {
                selectedApps(start)
            }
            if (start.optString("appMode") == "only" && resolvedApps.isEmpty()) {
                // Android VpnService.Builder routes every app when no allowed application is added.
                // Never silently broaden an "only-selected" configuration to all apps; abort so the user reselects.
                throw OnlySelectedAppsMissingException(getString(R.string.notif_only_apps_empty))
            }
            val key = listOf(
                start.opt("name")?.toString().orEmpty(),
                start.opt("mtu")?.toString().orEmpty(),
                start.opt("appMode")?.toString().orEmpty(),
                resolvedApps.joinToString(","),
            ).joinToString("|")
            val reuseTun = key == tunKey && tun != null
            // A new interface takes over from the old one at once, so the old one can go right after.
            val fd = (if (reuseTun) tun else builder(start, resolvedApps).establish())
                ?: throw IllegalStateException("Android didn't allow NoXray's VPN. Open NoXray and connect again.")
            Xray.stop()
            if (fd !== tun) {
                tun?.close()
                tun = fd
                tunKey = key
            }
            // A crashed run leaves its Unix sockets behind (Paths.runDir in Dart is filesDir/run), and Xray won't bind over them.
            for (socketName in listOf("http.sock", "metrics.sock")) File(filesDir, "run/$socketName").delete()
            Xray.start(start.getString("config"), start.optString("assets"), fd.fd)?.let {
                throw IllegalStateException("Xray didn't start: $it")
            }
            running = start
            watchNetwork()
            updateNotification(getString(R.string.notif_connected, name), blocking = false)
            emit("connected")
        } catch (e: OnlySelectedAppsMissingException) {
            if (Xray.missing == null) Xray.stop()
            Log.w(TAG, "Aborting tunnel setup: ${e.message}")
            // Do not keep an all-apps tunnel or retry unattended; pause and ask the user to reselect apps.
            release()
            postAlertNotification(
                title = getString(R.string.notif_only_apps_empty_title),
                message = e.message ?: getString(R.string.notif_only_apps_empty),
            )
            emit("failed", e.message)
            finishService()
        } catch (e: Exception) {
            if (Xray.missing == null) Xray.stop()
            // Xray can't tell when it stops, so a failed restart is how an unexpected stop shows: up to 3 more tries,
            // 2, 4 and 6 s apart, with "Reconnect automatically" on. The interface stays up meanwhile, so nothing leaks.
            val reconnect = Controls.prefs(this).getBoolean(Controls.AUTO_RECONNECT, true)
            if (retry != null && retry < 3 && reconnect && tun != null && Xray.missing == null) {
                val delay = 2L * (retry + 1)
                Log.i(TAG, "Xray didn't start (${e.message}); retry ${retry + 1} of 3 in $delay s")
                updateNotification(getString(R.string.notif_connecting, name), blocking = false)
                emit("connecting")
                pendingRetry = worker.schedule({ connect(start, retry + 1) }, delay, TimeUnit.SECONDS)
                return
            }
            // The current setting: it may have changed since this start request was saved (tile, always-on, restarts).
            val killSwitch = Controls.prefs(this).getBoolean(Controls.KILL_SWITCH, start.optBoolean("killSwitch"))
            if (killSwitch && tun != null) {
                // In-app blocking keeps the TUN up with no Xray behind it; unlike Android's Always-on lockdown,
                // disconnecting or destroying the service releases this tunnel.
                updateNotification(getString(R.string.notif_blocking), blocking = true)
                emit("blocking", e.message)
            } else {
                release()
                emit("failed", e.message)
                finishService()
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

    private fun selectedApps(start: JSONObject): List<String> {
        val list = start.optJSONArray("apps")
        return (0 until (list?.length() ?: 0)).map { list!!.getString(it) }.filter { it != packageName }
    }

    private fun builder(start: JSONObject, apps: List<String>): Builder {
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
        // Apps uninstalled since they were picked are skipped.
        when (start.optString("appMode")) {
            "only" -> {
                val added = apps.count { runCatching { builder.addAllowedApplication(it) }.isSuccess }
                if (added == 0) {
                    // Android VpnService.Builder routes every app when no allowed application is added.
                    // Never silently broaden an "only-selected" configuration to all apps; abort so the user reselects.
                    throw OnlySelectedAppsMissingException(getString(R.string.notif_only_apps_empty))
                }
            }
            "bypass" -> (apps + packageName).forEach { runCatching { builder.addDisallowedApplication(it) } }
            else -> builder.addDisallowedApplication(packageName)
        }
        return builder
    }

    /**
     * Stops Xray.
     *
     * With [block] = true, the TUN stays open with nothing behind it (in-app kill switch) while the foreground
     * service remains active. With [block] = false (explicit Disconnect, revocation, or teardown), the TUN is closed
     * and the service stops cleanly. This differs from Android's system Always-on VPN ("Block connections without VPN"),
     * which blocks traffic at the OS level even after NoXray stops.
     */
    fun stop(block: Boolean) {
        pendingRetry?.cancel(false)
        worker.execute {
            running = null
            if (Xray.missing == null) Xray.stop()
            if (block && tun != null) {
                updateNotification(getString(R.string.notif_blocking), blocking = true)
                emit("blocking")
            } else {
                release()
                emit("disconnected")
                finishService()
            }
        }
    }

    /** Another VPN took over, or the user turned NoXray off in the system settings. */
    override fun onRevoke() = stop(block = false)

    override fun onDestroy() {
        destroyed = true
        clearForegroundNotification()
        if (current === this) {
            current = null
            // Teardown always releases the TUN interface when the service ends, so Xray cannot run unseen and
            // the in-app blocking state ends with the service (OS Always-on lockdown is managed by Android itself).
            worker.execute {
                if (current == null && tun != null) {
                    if (Xray.missing == null) Xray.stop()
                    release()
                    emit("disconnected")
                }
            }
        }
        super.onDestroy()
    }

    private fun ensureNotificationChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val vpnChannel = NotificationChannel(
            CHANNEL_VPN,
            getString(R.string.notif_channel_vpn),
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = getString(R.string.notif_channel_vpn_description)
            setShowBadge(false)
        }
        val alertChannel = NotificationChannel(
            CHANNEL_ALERTS,
            getString(R.string.notif_channel_alerts),
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = getString(R.string.notif_channel_alerts_description)
        }
        manager.createNotificationChannel(vpnChannel)
        manager.createNotificationChannel(alertChannel)
    }

    private fun buildForegroundNotification(statusText: String, blocking: Boolean): Notification {
        val openIntent = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val disconnectIntent = Intent(this, NoXrayVpnService::class.java).setAction(ACTION_DISCONNECT)
        val disconnectFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val disconnectPending = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            PendingIntent.getForegroundService(this, 1, disconnectIntent, disconnectFlags)
        } else {
            PendingIntent.getService(this, 1, disconnectIntent, disconnectFlags)
        }
        val title = if (blocking) getString(R.string.state_blocking) else getString(R.string.app_name)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_VPN)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setSmallIcon(R.drawable.ic_tile)
            .setContentTitle(title)
            .setContentText(statusText)
            .setStyle(Notification.BigTextStyle().bigText(statusText))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setContentIntent(openPending)
            .addAction(
                Notification.Action.Builder(
                    null,
                    getString(R.string.disconnect),
                    disconnectPending,
                ).build(),
            )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    private fun promoteForeground(statusText: String, blocking: Boolean) {
        val notification = buildForegroundNotification(statusText, blocking)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        inForeground = true
    }

    private fun updateNotification(statusText: String, blocking: Boolean) {
        main.post {
            if (current !== this || destroyed) return@post
            if (!inForeground) {
                promoteForeground(statusText, blocking)
            } else {
                val manager = getSystemService(NotificationManager::class.java) ?: return@post
                manager.notify(NOTIFICATION_ID, buildForegroundNotification(statusText, blocking))
            }
        }
    }

    private fun postAlertNotification(title: String, message: String) {
        main.post {
            val manager = getSystemService(NotificationManager::class.java) ?: return@post
            val openIntent = Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            val openPending = PendingIntent.getActivity(
                this,
                2,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, CHANNEL_ALERTS)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            val notification = builder
                .setSmallIcon(R.drawable.ic_tile)
                .setContentTitle(title)
                .setContentText(message)
                .setStyle(Notification.BigTextStyle().bigText(message))
                .setAutoCancel(true)
                .setContentIntent(openPending)
                .build()
            manager.notify(ALERT_NOTIFICATION_ID, notification)
        }
    }

    private fun cancelAlertNotification() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.cancel(ALERT_NOTIFICATION_ID)
    }

    private fun clearForegroundNotification() {
        if (inForeground) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
            inForeground = false
        }
        getSystemService(NotificationManager::class.java)?.cancel(NOTIFICATION_ID)
    }

    private fun finishService() {
        main.post {
            clearForegroundNotification()
            stopSelf()
        }
    }

    companion object {
        const val EXTRA_START = "start"
        const val ACTION_DISCONNECT = "io.github.chownyourlife.noxray.action.VPN_DISCONNECT"
        private const val CHANNEL_VPN = "noxray_vpn_status"
        private const val CHANNEL_ALERTS = "noxray_vpn_alerts"
        private const val NOTIFICATION_ID = 0x4e58
        private const val ALERT_NOTIFICATION_ID = 0x4e59
        private const val LAST_START = "last-start.json"
        private const val TAG = "NoXray"

        fun hasLastStart(context: Context) = File(context.noBackupFilesDir, LAST_START).exists()

        /** Starts the VPN service using startForegroundService on Android 8+ so background starts comply with FGS rules. */
        fun startServiceCompat(context: Context, intent: Intent) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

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
