package io.github.chownyourlife.noxray

import android.Manifest
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/** The `noxray/vpn` channels (contract in lib/platform/mobile_vpn.dart) and `noxray/link` (lib/platform/app_links.dart). */
class MainActivity : FlutterActivity() {
    private var pendingPrepare: MethodChannel.Result? = null
    private var linkChannel: MethodChannel? = null
    /** Links that arrived before Dart asked for them; null once Dart is listening. */
    private var pendingLinks: MutableList<String>? = mutableListOf()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        preferFastestMode()
        // A recreated activity or one reopened from Recents carries the old link again.
        if (savedInstanceState == null && (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0) takeLink(intent)
    }

    // Folding, moving to another display or changing the resolution doesn't recreate the activity
    // (configChanges): the mode picked for the old display no longer applies and the phone drops to 60 Hz.
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        preferFastestMode()
    }

    /** Many phones keep an app at 60 Hz unless it asks for more: take the fastest mode at this resolution. */
    private fun preferFastestMode() {
        @Suppress("DEPRECATION") val display = windowManager.defaultDisplay
        val now = display.mode
        val best = display.supportedModes
            .filter { it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight }
            .maxByOrNull { it.refreshRate } ?: return
        if (window.attributes.preferredDisplayModeId != best.modeId) {
            window.attributes = window.attributes.also { it.preferredDisplayModeId = best.modeId }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        takeLink(intent)
    }

    private fun takeLink(intent: Intent) {
        val link = intent.data?.takeIf { it.scheme.equals("noxray", ignoreCase = true) }?.toString() ?: return
        val pending = pendingLinks
        if (pending != null) pending.add(link) else linkChannel?.invokeMethod("open", link)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "noxray/vpn").setMethodCallHandler { call, result ->
            when (call.method) {
                // The geo files are 28 MB: copied off the main thread.
                "prepare" -> background({ call.argument<String>("assets")?.let(::copyGeoFiles) }) {
                    requestNotificationPermissionIfNeeded()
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
                    val start = JSONObject(call.arguments as Map<*, *>).toString()
                    val intent = Intent(this, NoXrayVpnService::class.java).putExtra(NoXrayVpnService.EXTRA_START, start)
                    NoXrayVpnService.startServiceCompat(this, intent)
                    result.success(null)
                }
                "stop" -> {
                    val block = call.argument<Boolean>("block") == true
                    NoXrayVpnService.current?.stop(block) ?: NoXrayVpnService.emit("disconnected")
                    result.success(null)
                }
                "status" -> result.success(NoXrayVpnService.state)
                "options" -> {
                    val prefs = Controls.prefs(this).edit()
                    (call.arguments as Map<*, *>).forEach { (key, value) -> prefs.putBoolean(key as String, value == true) }
                    prefs.apply()
                    result.success(null)
                }
                // Delay tests: Xray loads the config off the main thread.
                "startTest" -> background({
                    Xray.missing ?: Xray.startTest(
                        call.argument<String>("id")!!, call.argument<String>("config")!!, call.argument<String>("assets")!!,
                    )
                }) { result.success(it) }
                "stopTest" -> background({
                    if (Xray.missing == null) Xray.stopTest(call.argument<String>("id")!!)
                    null
                }) { result.success(it) }
                "apps" -> background(::installedApps) { result.success(it) }
                "appIcon" -> background({ appIcon(call.argument<String>("package")!!) }) { result.success(it) }
                "openVpnSettings" -> {
                    startActivity(Intent(Settings.ACTION_VPN_SETTINGS))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        linkChannel = MethodChannel(messenger, "noxray/link").apply {
            setMethodCallHandler { call, result ->
                if (call.method != "initial") return@setMethodCallHandler result.notImplemented()
                result.success(pendingLinks.orEmpty().toList())
                pendingLinks = null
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

    /** Runs [work] on a background thread, then [done] with its result on the main thread. */
    private fun <T> background(work: () -> T, done: (T) -> Unit) = pool.execute {
        val value = work()
        runOnUiThread { done(value) }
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

    /** Every installed app but NoXray: package, label, and whether it's a system app without a launcher icon. */
    private fun installedApps(): List<Map<String, Any>> {
        val pm = packageManager
        val launchable = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
            .map { it.activityInfo.packageName }
            .toSet()
        return pm.getInstalledApplications(0).filter { it.packageName != packageName }.map {
            mapOf(
                "package" to it.packageName,
                "label" to pm.getApplicationLabel(it).toString(),
                "system" to (it.flags and ApplicationInfo.FLAG_SYSTEM != 0 && it.packageName !in launchable),
            )
        }
    }

    /** The app's icon as a 96 px PNG, or null. */
    private fun appIcon(pkg: String): ByteArray? = try {
        val icon = packageManager.getApplicationIcon(pkg)
        val bitmap = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
        icon.setBounds(0, 0, 96, 96)
        icon.draw(Canvas(bitmap))
        ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    } catch (e: Exception) {
        null
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        if (notificationPermissionRequested) return
        notificationPermissionRequested = true
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_PERMISSION)
    }

    companion object {
        private const val VPN_CONSENT = 0x4e58
        private const val NOTIFICATION_PERMISSION = 0x4e5a
        private var notificationPermissionRequested = false
        private val pool = Executors.newCachedThreadPool()
    }
}
