package com.betterrail.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.util.SizeF
import android.widget.RemoteViews
import androidx.glance.appwidget.compose
import com.betterrail.BetterRailApplication
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Settings' "Add widget" (RN WidgetNavigationModule.requestPinWidget). */
object WidgetPinning {
    /**
     * Opens the launcher's pin dialog, previewing the route. Launchers skip the config screen for pinned widgets, so
     * the success callback saves the route ([WidgetPinReceiver]), or opens the config screen when there's no route.
     * False when the launcher can't pin.
     */
    suspend fun requestPin(context: Context, family: WidgetFamily, originId: String?, destinationId: String?): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val manager = AppWidgetManager.getInstance(context) ?: return false
        if (!manager.isRequestPinAppWidgetSupported) return false
        val complete = !originId.isNullOrEmpty() && !destinationId.isNullOrEmpty() && originId != destinationId
        // The launcher fills in the new widget's id, so the callback must stay mutable
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        // A fresh request code each time: a callback left from an earlier request must not take this request's route
        val requestCode = (System.currentTimeMillis() and 0x7FFFFFFF).toInt()
        val callback = if (complete) {
            PendingIntent.getBroadcast(
                context,
                requestCode,
                Intent(context, WidgetPinReceiver::class.java)
                    .putExtra(WidgetConfigActivity.EXTRA_PREFILL_ORIGIN_ID, originId)
                    .putExtra(WidgetConfigActivity.EXTRA_PREFILL_DESTINATION_ID, destinationId),
                flags,
            )
        } else {
            // The extras (whatever part of the route there is) mark it as opened from the app, which returns home after
            val configure = Intent(context, family.configActivity).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(WidgetConfigActivity.EXTRA_PREFILL_ORIGIN_ID, originId.orEmpty())
                .putExtra(WidgetConfigActivity.EXTRA_PREFILL_DESTINATION_ID, destinationId.orEmpty())
            PendingIntent.getActivity(context, requestCode, configure, flags)
        }
        val target = ComponentName(context, family.receiver)
        return runCatching {
            val extras = Bundle()
            if (complete) extras.putParcelable(AppWidgetManager.EXTRA_APPWIDGET_PREVIEW, previewViews(context, family, originId!!, destinationId!!))
            manager.requestPinAppWidget(target, extras, callback)
        }.recoverCatching {
            // A preview the launcher can't take still pins
            manager.requestPinAppWidget(target, null, callback)
        }.getOrDefault(false)
    }

    /** The route's preview in each of the family's preview sizes, for the launcher to pick the one that fits its cells. */
    private suspend fun previewViews(context: Context, family: WidgetFamily, originId: String, destinationId: String): RemoteViews {
        val preview = WidgetPreview(family, originId, destinationId)
        // A RemoteViews keyed by size needs Android 12
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return preview.compose(context, size = family.previewSize)
        val sizes = family.previewSizes.mapTo(ArrayList()) { SizeF(it.width.value, it.height.value) }
        return preview.compose(context, options = Bundle().apply { putParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES, sizes) })
    }

    /** The widget families on the home screen (RN getInstalledWidgets). */
    fun installedFamilies(context: Context): Set<WidgetFamily> {
        val manager = AppWidgetManager.getInstance(context) ?: return emptySet()
        return WidgetFamily.entries.filter { family ->
            runCatching { manager.getAppWidgetIds(android.content.ComponentName(context, family.receiver)).isNotEmpty() }.getOrDefault(false)
        }.toSet()
    }

    fun showHomeScreen(context: Context) {
        runCatching {
            context.startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }.onFailure { Log.w("Widgets", "Could not open the home screen", it) }
    }
}

/** The pin dialog's success callback: saves the route for the new widget so it shows trains at once. */
class WidgetPinReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val appWidgetId = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        val origin = intent.getStringExtra(WidgetConfigActivity.EXTRA_PREFILL_ORIGIN_ID).orEmpty()
        val destination = intent.getStringExtra(WidgetConfigActivity.EXTRA_PREFILL_DESTINATION_ID).orEmpty()
        if (appWidgetId == AppWidgetManager.INVALID_APPWIDGET_ID || origin.isEmpty() || destination.isEmpty() || origin == destination) return
        // Asked for before a "delete all data" that's still running: the new widget asks for its route instead
        if (com.betterrail.data.prefs.ResetMarkers.isInProgress(context)) return
        val pending = goAsync()
        scope.launch {
            try {
                (context.applicationContext as BetterRailApplication).awaitReady()
                val widgets = widgetRepository(context)
                // A launcher that ran the config screen first already saved the rider's choice
                if (widgets.configs.saveIfMissing(appWidgetId, WidgetConfig(origin, destination))) {
                    WidgetUpdates.ensureScheduled(context)
                    WidgetUpdates.refreshNow(context, forceWidgetId = appWidgetId, restart = true)
                    WidgetUpdates.redraw(context)
                    WidgetPinning.showHomeScreen(context)
                }
            } finally {
                pending.finish()
            }
        }
    }

    private companion object {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    }
}
