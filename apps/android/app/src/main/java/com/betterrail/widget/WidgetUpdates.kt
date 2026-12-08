package com.betterrail.widget

import android.content.Context
import android.util.Log
import androidx.glance.appwidget.updateAll
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.NetworkType
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import com.betterrail.BetterRailApplication
import com.betterrail.data.time.IsraelTime
import kotlinx.coroutines.launch
import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.android.EntryPointAccessors
import dagger.hilt.components.SingletonComponent
import java.time.Duration
import java.util.concurrent.TimeUnit

@EntryPoint
@InstallIn(SingletonComponent::class)
interface WidgetEntryPoint {
    fun widgets(): WidgetRepository
}

internal fun widgetRepository(context: Context) =
    EntryPointAccessors.fromApplication(context.applicationContext, WidgetEntryPoint::class.java).widgets()

/**
 * Keeps placed widgets current with WorkManager, not the RN widget's once-a-minute alarm: a periodic refresh fetches
 * schedules older than an hour, and a one-off run at the next departure moves the widget on to the following train.
 */
object WidgetUpdates {
    private const val PERIODIC = "widget-refresh"
    private const val NOW = "widget-refresh-now"
    private const val NEXT_CHANGE = "widget-next-change"
    private const val PERIOD_MINUTES = 30L

    fun ensureScheduled(context: Context) {
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(
            PERIODIC,
            ExistingPeriodicWorkPolicy.KEEP,
            PeriodicWorkRequestBuilder<WidgetRefreshWorker>(PERIOD_MINUTES, TimeUnit.MINUTES).build(),
        )
    }

    /**
     * Fetches what's stale and redraws; `forceAll` refetches every route (the clock changed), `forceWidgetId` that
     * widget's (its Retry, a new route). A change the rider made `restart`s a refresh already running, which may have
     * read the old settings; otherwise a running one is enough.
     */
    fun refreshNow(context: Context, forceAll: Boolean = false, forceWidgetId: Int? = null, restart: Boolean = false) {
        WorkManager.getInstance(context).enqueueUniqueWork(
            NOW,
            if (restart) ExistingWorkPolicy.REPLACE else ExistingWorkPolicy.KEEP,
            OneTimeWorkRequestBuilder<WidgetRefreshWorker>()
                .setInputData(workDataOf(KEY_FORCE_ALL to forceAll, KEY_FORCE_WIDGET to (forceWidgetId ?: -1)))
                .build(),
        )
    }

    /** After a failed fetch: again once the backoff is over and there's a network. */
    fun retryWhenOnline(context: Context) {
        WorkManager.getInstance(context).enqueueUniqueWork(
            RETRY,
            // Chained after a retry that's running now (this one may be it)
            ExistingWorkPolicy.APPEND_OR_REPLACE,
            OneTimeWorkRequestBuilder<WidgetRefreshWorker>()
                .setInitialDelay(RETRY_DELAY_MINUTES, TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .build(),
        )
    }

    /** Redraws every widget from what's stored: the language, the clock format or the data changed in the app. */
    suspend fun redraw(context: Context) {
        widgetRepository(context).touch()
        for (family in WidgetFamily.entries) BetterRailWidget.of(family).updateAll(context)
    }

    fun scheduleNextChange(context: Context, at: java.time.LocalDateTime?) {
        val manager = WorkManager.getInstance(context)
        if (at == null) {
            manager.cancelUniqueWork(NEXT_CHANGE)
            return
        }
        // Between instants, so a clock change doesn't shift it; a second late, so the departed train is gone
        val delay = Duration.between(java.time.Instant.now(), at.atZone(IsraelTime.zone).toInstant()).plusSeconds(1).coerceAtLeast(Duration.ZERO)
        manager.enqueueUniqueWork(
            NEXT_CHANGE,
            ExistingWorkPolicy.REPLACE,
            OneTimeWorkRequestBuilder<WidgetRefreshWorker>().setInitialDelay(delay.toMillis(), TimeUnit.MILLISECONDS).build(),
        )
    }

    fun cancelAll(context: Context) {
        val manager = WorkManager.getInstance(context)
        listOf(PERIODIC, NOW, NEXT_CHANGE, RETRY).forEach(manager::cancelUniqueWork)
    }

    internal const val KEY_FORCE_ALL = "forceAll"
    internal const val KEY_FORCE_WIDGET = "forceWidget"
    private const val RETRY = "widget-retry"
    private const val RETRY_DELAY_MINUTES = 5L
}

/**
 * After an update or a reboot the system doesn't redraw widgets with no update period (and the RN widget's alarm
 * receiver is gone): this restores the refresh work and redraws placed widgets.
 */
class WidgetRestoreReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: Context, intent: android.content.Intent) {
        if (intent.action != android.content.Intent.ACTION_MY_PACKAGE_REPLACED && intent.action != android.content.Intent.ACTION_BOOT_COMPLETED) return
        val pending = goAsync()
        restoreScope.launch {
            try {
                (context.applicationContext as BetterRailApplication).awaitReady()
                if (widgetRepository(context).configuredWidgets().isNotEmpty()) {
                    WidgetUpdates.ensureScheduled(context)
                    WidgetUpdates.refreshNow(context)
                }
            } finally {
                pending.finish()
            }
        }
    }

    private companion object {
        val restoreScope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.IO)
    }
}

class WidgetRefreshWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        (applicationContext as BetterRailApplication).awaitReady()
        val widgets = widgetRepository(applicationContext)
        if (widgets.configuredWidgets().isEmpty()) {
            // Widgets asking for a route (after "delete all data") have nothing to fetch; saving a route schedules again
            WidgetUpdates.redraw(applicationContext)
            WidgetUpdates.cancelAll(applicationContext)
            return Result.success()
        }
        // What's stored first: a departed train goes even if a fetch below is slow or fails
        WidgetUpdates.redraw(applicationContext)
        // A failed fetch is kept as a failure on the schedule, which the widget shows; it's retried once online
        val failed = runCatching {
            widgets.refresh(
                forceAll = inputData.getBoolean(WidgetUpdates.KEY_FORCE_ALL, false),
                forceWidgetId = inputData.getInt(WidgetUpdates.KEY_FORCE_WIDGET, -1).takeIf { it != -1 },
            )
        }.onFailure { if (it is kotlinx.coroutines.CancellationException) throw it else Log.w("Widgets", "Refresh failed", it) }.getOrDefault(true)
        WidgetUpdates.redraw(applicationContext)
        WidgetUpdates.scheduleNextChange(applicationContext, widgets.nextChange())
        if (failed) WidgetUpdates.retryWhenOnline(applicationContext)
        return Result.success()
    }
}
