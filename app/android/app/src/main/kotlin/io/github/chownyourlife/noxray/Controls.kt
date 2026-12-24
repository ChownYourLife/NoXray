package io.github.chownyourlife.noxray

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.RemoteViews
import android.widget.Toast

/**
 * Connecting and disconnecting without the Flutter UI: the Quick Settings tile, the home-screen widget, the
 * launcher shortcuts, automation apps and start on boot. A connect reruns the last start request
 * (last-start.json), the same way the always-on VPN does.
 */
object Controls {
    // Automation apps (Tasker: Send Intent, target Activity) send these to io.github.chownyourlife.noxray.
    const val CONNECT = "io.github.chownyourlife.noxray.action.CONNECT"
    const val DISCONNECT = "io.github.chownyourlife.noxray.action.DISCONNECT"
    const val TOGGLE = "io.github.chownyourlife.noxray.action.TOGGLE"

    /** Copies of Flutter settings that are read here without Flutter (the `options` call in MainActivity writes them). */
    const val START_ON_BOOT = "startOnBoot"
    const val AUTOMATION = "allowAutomation"
    const val AUTO_RECONNECT = "autoReconnect"
    const val KILL_SWITCH = "killSwitch"
    const val LOCKDOWN = "keepOnDisconnect"

    fun prefs(context: Context) = context.getSharedPreferences("controls", Context.MODE_PRIVATE)

    val on get() = NoXrayVpnService.state != "disconnected"

    /** Lockdown: a disconnect keeps the VPN closed, as it does in the app. */
    private fun lockdown(context: Context) = prefs(context).let { it.getBoolean(KILL_SWITCH, false) && it.getBoolean(LOCKDOWN, false) }

    /** In lockdown, toggling a blocked VPN reconnects: disconnecting would only keep it blocked. */
    fun toggleConnects(context: Context) = !on || (NoXrayVpnService.state == "blocking" && lockdown(context))

    /** Does [action]. False when NoXray has to open instead: no VPN permission yet, or it never connected. */
    fun run(context: Context, action: String?): Boolean {
        val connect = when (action) {
            CONNECT -> true
            DISCONNECT -> false
            else -> toggleConnects(context)
        }
        if (!connect) {
            // In-app lockdown holds the TUN open while NoXrayVpnService stays running; explicit teardown
            // (block = false) releases the tunnel. System-wide lockdown after teardown requires Android Always-on VPN.
            NoXrayVpnService.current?.stop(block = lockdown(context))
        } else if (NoXrayVpnService.state != "connected" && NoXrayVpnService.state != "connecting") {
            if (VpnService.prepare(context) != null || !NoXrayVpnService.hasLastStart(context)) return false
            NoXrayVpnService.startServiceCompat(context, Intent(context, NoXrayVpnService::class.java))
        }
        return true
    }

    fun status(context: Context): String = context.getString(
        when (NoXrayVpnService.state) {
            "connected" -> R.string.state_connected
            "connecting" -> R.string.state_connecting
            "blocking" -> R.string.state_blocking
            else -> R.string.state_disconnected
        },
    )

    /** Redraws the tile and the widgets. */
    fun refresh(context: Context) {
        // A tile that's already listening (panel open) isn't told again: redraw it here.
        VpnTile.listening?.onStartListening() ?: TileService.requestListeningState(context, ComponentName(context, VpnTile::class.java))
        AppWidgetManager.getInstance(context).updateAppWidget(ComponentName(context, VpnWidget::class.java), VpnWidget.views(context))
    }
}

class VpnTile : TileService() {
    override fun onStopListening() {
        listening = null
    }

    override fun onStartListening() {
        listening = this
        val tile = qsTile ?: return
        tile.state = if (Controls.on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= 29) tile.subtitle = Controls.status(this)
        tile.updateTile()
    }

    override fun onClick() {
        if (Controls.run(this, Controls.TOGGLE)) return
        val open = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
        } else {
            @Suppress("DEPRECATION") startActivityAndCollapse(open)
        }
    }

    companion object {
        /** The tile while Quick Settings shows it (main thread only). */
        var listening: VpnTile? = null
    }
}

class VpnWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = manager.updateAppWidget(ids, views(context))

    companion object {
        fun views(context: Context) = RemoteViews(context.packageName, R.layout.widget).apply {
            setTextViewText(R.id.status, Controls.status(context))
            setTextViewText(R.id.toggle, context.getString(if (Controls.toggleConnects(context)) R.string.connect else R.string.disconnect))
            // Through ActionActivity: an activity start may start the VPN service, a background broadcast may not.
            val toggle = Intent(context, ActionActivity::class.java).setAction(Controls.TOGGLE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            setOnClickPendingIntent(R.id.toggle, PendingIntent.getActivity(context, 0, toggle, PendingIntent.FLAG_IMMUTABLE))
        }
    }
}

/**
 * Runs a [Controls] action with no UI and closes. The widget and the shortcuts start it directly (it isn't exported);
 * other apps go through its exported alias `.Automation`, which only works while the user has turned on
 * "Allow automation apps" in NoXray's settings. A custom permission wouldn't do: one with protectionLevel normal is
 * granted to any app that asks for it, and Tasker can't ask for a dangerous one. An activity rather than a receiver:
 * Android 8+ won't let an app in the background start a service, and starting an activity brings NoXray to the foreground.
 */
class ActionActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val external = intent.component?.className?.endsWith(".Automation") == true
        if (external && !Controls.prefs(this).getBoolean(Controls.AUTOMATION, false)) {
            Toast.makeText(this, R.string.automation_off, Toast.LENGTH_LONG).show()
        } else if (!Controls.run(this, intent.action)) {
            startActivity(Intent(this, MainActivity::class.java))
        }
        finish()
    }
}

/** Start on boot, when the setting is on. The always-on VPN is the system's own way and needs none of this. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        if (Controls.prefs(context).getBoolean(Controls.START_ON_BOOT, false)) Controls.run(context, Controls.CONNECT)
    }
}
