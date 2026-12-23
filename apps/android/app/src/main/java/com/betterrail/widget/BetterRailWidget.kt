package com.betterrail.widget

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProviderInfo
import android.content.Context
import android.content.Intent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.unit.DpSize
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.LocalSize
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.fillMaxHeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.width
import androidx.glance.action.Action
import androidx.glance.action.ActionParameters
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.action.actionStartActivity
import android.net.Uri
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.provideContent
import androidx.compose.runtime.collectAsState
import com.betterrail.BetterRailApplication
import com.betterrail.data.time.IsraelTime
import com.betterrail.data.stations.StationsRepository
import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.android.EntryPointAccessors
import dagger.hilt.components.SingletonComponent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.time.ZonedDateTime

/**
 * One of the three home-screen widgets (RN ModernBaseWidgetProvider), drawn with Glance. Each kind is its own class:
 * Glance finds a widget's placed instances by class.
 */
sealed class BetterRailWidget(private val family: WidgetFamily) : GlanceAppWidget() {
    // Each size gets its own layout, as the RN widget picked one per size
    override val sizeMode = SizeMode.Exact
    override val previewSizeMode = SizeMode.Responsive(family.previewSizes.toSet())

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        (context.applicationContext as BetterRailApplication).awaitReady()
        val widgets = widgetRepository(context)
        val appWidgetId = GlanceAppWidgetManager(context).getAppWidgetId(id)
        val initial = widgets.snapshot(appWidgetId, family)
        if (widgets.isStale(appWidgetId)) WidgetUpdates.refreshNow(context)
        // Without size options from the launcher, Glance would measure the widget at its minimum resize size
        val sized = AppWidgetManager.getInstance(context).getAppWidgetOptions(appWidgetId).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0) > 0
        provideContent {
            val flow = remember(appWidgetId) { widgets.observe(appWidgetId, family) }
            val ui by flow.collectAsState(initial)
            WidgetContent(ui, tapAction(context, ui.tap, appWidgetId), actionRunCallback<ReverseRouteAction>(), layout = family.defaultLayout.takeUnless { sized })
        }
    }

    override suspend fun providePreview(context: Context, widgetCategory: Int) {
        val ui = previewUi(context, family, PREVIEW_ORIGIN, PREVIEW_DESTINATION)
        provideContent { PreviewFrame { WidgetContent(ui, tap = null, reverse = null) } }
    }

    override suspend fun onDelete(context: Context, glanceId: GlanceId) {
        val widgets = widgetRepository(context)
        widgets.configs.delete(listOf(GlanceAppWidgetManager(context).getAppWidgetId(glanceId)))
    }

    private fun tapAction(context: Context, tap: WidgetTap, appWidgetId: Int): Action = when (tap) {
        WidgetTap.Configure -> actionStartActivity(
            Intent(context, family.configActivity).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
                // Each widget opens its own config screen
                .setData(Uri.parse("betterrail-widget://configure/$appWidgetId")),
        )
        WidgetTap.Retry -> actionRunCallback<RetryAction>()
        is WidgetTap.Open -> actionStartActivity(Intent(Intent.ACTION_VIEW, Uri.parse(tap.uri)).setPackage(context.packageName))
    }

    class Compact : BetterRailWidget(WidgetFamily.Compact)
    class Wide : BetterRailWidget(WidgetFamily.Wide)
    class Large : BetterRailWidget(WidgetFamily.Large)

    companion object {
        /** RN's picker previews: Tel Aviv Savidor Center to Jerusalem Yitzhak Navon */
        const val PREVIEW_ORIGIN = "3700"
        const val PREVIEW_DESTINATION = "680"

        fun of(family: WidgetFamily): BetterRailWidget = when (family) {
            WidgetFamily.Compact -> Compact()
            WidgetFamily.Wide -> Wide()
            WidgetFamily.Large -> Large()
        }
    }
}

/** A widget drawn from sample trains: the picker's preview, the pin dialog's and the app's carousel. */
class WidgetPreview(
    private val family: WidgetFamily,
    private val originId: String,
    private val destinationId: String,
    sizes: Set<DpSize> = setOf(family.previewSize),
) : GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact
    override val previewSizeMode = SizeMode.Responsive(sizes)

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        providePreview(context, AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN)
    }

    override suspend fun providePreview(context: Context, widgetCategory: Int) {
        val ui = previewUi(context, family, originId, destinationId)
        provideContent { PreviewFrame { WidgetContent(ui, tap = null, reverse = null) } }
    }
}

/**
 * Keeps a preview at the width it was composed for: the layouts place columns by padding from both edges, so a
 * launcher showing it wider would make them overlap. It's centred instead.
 */
@Composable
private fun PreviewFrame(content: @Composable () -> Unit) {
    Box(GlanceModifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Box(GlanceModifier.width(LocalSize.current.width).fillMaxHeight()) { content() }
    }
}

@EntryPoint
@InstallIn(SingletonComponent::class)
internal interface WidgetPreviewEntryPoint {
    fun stations(): StationsRepository
}

internal suspend fun previewUi(context: Context, family: WidgetFamily, originId: String, destinationId: String): WidgetUi {
    val stations = EntryPointAccessors.fromApplication(context.applicationContext, WidgetPreviewEntryPoint::class.java).stations()
    val photo = widgetRepository(context).photo(originId)
    return WidgetUiFactory(context, stations).sample(family, originId, destinationId, photo)
}

/** Base receiver; the subclasses keep the RN provider names so placed widgets stay bound after the upgrade. */
abstract class BetterRailWidgetReceiver(private val family: WidgetFamily) : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = BetterRailWidget.of(family)

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        super.onUpdate(context, appWidgetManager, appWidgetIds)
        WidgetUpdates.ensureScheduled(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        // Tap targets a widget drawn by the RN build may still hold until its first redraw
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        // Clock and locale broadcasts reach every receiver; nothing to do without a placed widget of this kind
        val placed = { AppWidgetManager.getInstance(context).getAppWidgetIds(android.content.ComponentName(context, javaClass)).isNotEmpty() }
        when (intent.action) {
            family.legacyAction("ACTION_ROUTE_REVERSAL") -> if (id != AppWidgetManager.INVALID_APPWIDGET_ID) {
                // Finished only once the reversal is saved: the process may be cold and in the background
                val pending = goAsync()
                legacyScope.launch {
                    try {
                        (context.applicationContext as BetterRailApplication).awaitReady()
                        reverseRoute(context, id)
                    } finally {
                        pending.finish()
                    }
                }
            }
            family.legacyAction("ACTION_REFRESH"), family.legacyAction("ACTION_WIDGET_UPDATE") -> WidgetUpdates.refreshNow(context)
            // The clock moved: what was fetched may skip the hours in between, so everything is fetched again
            Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> if (placed()) WidgetUpdates.refreshNow(context, forceAll = true, restart = true)
            // Glance redraws on a locale change; a widget still in its session needs a nudge to re-read the texts
            Intent.ACTION_LOCALE_CHANGED -> if (placed()) widgetRepository(context).touch()
        }
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        // The last of all three kinds is gone
        if (widgetRepository(context).placedWidgets().isEmpty()) WidgetUpdates.cancelAll(context)
    }

    private companion object {
        val legacyScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    }
}

class ModernCompactWidget2x2Provider : BetterRailWidgetReceiver(WidgetFamily.Compact)
class ModernCompactWidget4x2Provider : BetterRailWidgetReceiver(WidgetFamily.Wide)
class ModernCompactWidget4x3Provider : BetterRailWidgetReceiver(WidgetFamily.Large)

private suspend fun reverseRoute(context: Context, appWidgetId: Int) {
    widgetRepository(context).configs.reverse(appWidgetId, ZonedDateTime.now(IsraelTime.zone))
    WidgetUpdates.refreshNow(context, restart = true)
}

/** A tap on the stations swaps the direction (RN handleRouteReversalAction). */
class ReverseRouteAction : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        reverseRoute(context, GlanceAppWidgetManager(context).getAppWidgetId(glanceId))
        // The reversed route may already be cached; show it without waiting for the worker
        WidgetUpdates.redraw(context)
    }
}

/** Tap to retry after a failed fetch. */
class RetryAction : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        WidgetUpdates.refreshNow(context, forceWidgetId = GlanceAppWidgetManager(context).getAppWidgetId(glanceId), restart = true)
    }
}
