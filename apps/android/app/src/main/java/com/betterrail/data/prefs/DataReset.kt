package com.betterrail.data.prefs

import android.app.NotificationManager
import android.content.Context
import android.util.Log
import androidx.work.WorkManager
import com.betterrail.alarm.ArrivalAlarmScheduler
import com.betterrail.data.device.PendingDeletion
import com.betterrail.data.migration.LegacyMigration
import com.betterrail.data.push.AutoStartWorker
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.routes.RouteRepository
import com.betterrail.data.telemetry.Telemetry
import com.betterrail.data.vouchers.VoucherBackend
import com.betterrail.data.vouchers.VoucherRepository
import com.betterrail.liveride.LiveRideNotifier
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import com.betterrail.data.device.DeviceSync
import com.betterrail.data.links.HomeShortcuts
import com.betterrail.widget.WidgetRepository
import com.betterrail.widget.WidgetUpdates
import java.io.File
import javax.inject.Inject
import javax.inject.Singleton

/**
 * What "delete all data" still owes, kept in plain SharedPreferences (no secrets): the reset itself until every step
 * ran, and the server's device deletion until it went through. The identity to delete stays in its encrypted store.
 */
class ResetMarkers(context: Context) : PendingDeletion {
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    var inProgress: Boolean
        get() = prefs.getBoolean(KEY_IN_PROGRESS, false)
        set(value) {
            if (value) generation.incrementAndGet()
            check(prefs.edit().putBoolean(KEY_IN_PROGRESS, value).commit())
        }

    override fun isPending() = prefs.getBoolean(KEY_DEVICE, false)

    fun markDevicePending() = check(prefs.edit().putBoolean(KEY_DEVICE, true).commit())

    override fun done() {
        prefs.edit().putBoolean(KEY_DEVICE, false).apply()
    }

    companion object {
        private const val PREFS = "data_reset"
        private const val KEY_IN_PROGRESS = "inProgress"
        private const val KEY_DEVICE = "deviceDeletionPending"

        /** Bumped when a reset starts: work begun before it (a link, a pin callback, an order) checks it before writing */
        private val generation = java.util.concurrent.atomic.AtomicInteger()

        fun generation(): Int = generation.get()

        /**
         * For entry points without the app's startup (receivers, a link, a callback): a reset is running, or was
         * interrupted and not finished yet, so nothing may write the rider's data or ring for it.
         */
        fun isInProgress(context: Context): Boolean = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_IN_PROGRESS, false)

        /** Whether work that started at [taken] may still write: no reset began since, and none is running. */
        fun mayWrite(context: Context, taken: Int): Boolean = generation.get() == taken && !isInProgress(context)
    }
}

/**
 * "Delete all data" (RN clearAllData), made complete and durable: a marker is written first, every step is idempotent,
 * and an interrupted reset finishes on the next launch. It runs in its own scope, so leaving Privacy can't cut it short.
 * The telemetry choice and the app language are kept.
 */
@Singleton
class DataReset @Inject constructor(
    @ApplicationContext private val context: Context,
    private val stores: AppStores,
    private val rides: RideRepository,
    private val routes: RouteRepository,
    private val vouchers: VoucherBackend,
    private val voucherRepository: VoucherRepository,
    private val deviceSync: DeviceSync,
    private val widgets: WidgetRepository,
    val markers: ResetMarkers,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var running: Job? = null

    /** Starts the reset, or joins the one running; the job completes once everything local is gone. */
    @Synchronized
    fun start(): Job = running?.takeIf { it.isActive } ?: scope.launch { run() }.also { running = it }

    /** Finishes a reset the process died in the middle of. Call after the rides are loaded. */
    suspend fun resumeIfInterrupted() {
        if (!markers.inProgress) return
        Log.i(TAG, "Finishing an interrupted data reset")
        start().join()
    }

    private suspend fun run() {
        markers.inProgress = true
        // The server's copy goes, whatever identity turns out to hold it: one being created by a sync in flight, the
        // RN one still waiting for its import, or one the keystore can't read right now (DeviceSync resolves which)
        markers.markDevicePending()
        // Orders in flight write nothing from here on
        voucherRepository.reset()

        // No ride, alarm, auto-start or reminder outlives the data: a start in flight is abandoned or stopped once done
        WorkManager.getInstance(context).cancelAllWorkByTag(AutoStartWorker.WORK_TAG)
        rides.resetAll()
        // An alarm the device still holds without a ride (a start abandoned midway) goes too, with its notices
        ArrivalAlarmScheduler.cancel(context)
        context.getSharedPreferences("arrival_alarm_moves", Context.MODE_PRIVATE).edit().clear().commit()
        LiveRideNotifier.cancel(context)
        cancelReminders()

        // The analytics identity first: a properties write in flight must not bring the old ones back after the clear
        Telemetry.resetIdentity(context)
        stores.routePlan.updateData { RoutePlan() }
        stores.recentSearches.updateData { RecentSearches() }
        stores.favorites.updateData { Favorites() }
        stores.settings.updateData { AppSettings() }
        stores.user.updateData { UserData(disableTelemetry = it.disableTelemetry) }
        stores.vouchers.updateData { VouchersData() }
        stores.recurringRides.updateData { RecurringRidesData() }
        // Only the telemetry choice and the language stay; the RN app's PostHog id and person properties go
        stores.appFlags.updateData { AppFlags(appLanguage = it.appLanguage, telemetryDisabled = it.telemetryDisabled) }

        // Placed widgets stay on the home screen (the app can't remove them) and ask for a route again;
        // the favorites' shortcuts go with the favorites
        widgets.clearAll()
        // Nothing to refresh until a widget gets a route again (saving one schedules the work)
        WidgetUpdates.cancelAll(context)
        WidgetUpdates.redraw(context)
        HomeShortcuts.clear(context)

        routes.forget()
        vouchers.signOut()
        eraseLegacyData()

        markers.inProgress = false
        // Retried by the sync's own schedule and on every foreground until the server let the device go
        deviceSync.sync(resetRetries = true)
    }

    private fun cancelReminders() {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        runCatching {
            manager.activeNotifications.filter { it.tag?.startsWith("recurring-ride-") == true }.forEach { manager.cancel(it.tag, it.id) }
        }
    }

    /**
     * The RN app's copies, which the import only ever read: its AsyncStorage database, the device identity in
     * SecureStore (once imported) and the RN-only preference keys. The import is marked done, so nothing comes back.
     */
    private suspend fun eraseLegacyData() {
        val database = context.getDatabasePath("RKStorage")
        for (suffix in listOf("", "-journal", "-wal", "-shm")) File(database.path + suffix).delete()
        // The RN identity is the only credential that can delete the RN app's server registration: while its import is
        // pending (keystore unavailable), it stays for the import to pick up and the owed deletion to use
        val identityImported = runCatching { stores.migration.data.first() }.getOrNull()
            ?.let { it.version >= LegacyMigration.VERSION || LegacyMigration.IDENTITY in it.completedStores } ?: false
        if (identityImported) context.getSharedPreferences("SecureStore", Context.MODE_PRIVATE).edit().remove("key_v1-device_identity").commit()
        context.getSharedPreferences("${context.packageName}_preferences", Context.MODE_PRIVATE).edit()
            .remove("apiBaseUrl").remove("nativelyStoppedRideId").remove("userLocale").commit()
        stores.migration.updateData {
            val done = if (identityImported) LegacyMigration.STORES else LegacyMigration.STORES - LegacyMigration.IDENTITY
            it.copy(
                version = if (identityImported) LegacyMigration.VERSION else it.version,
                completedStores = done,
                migratedAt = it.migratedAt.takeIf { at -> at > 0 } ?: System.currentTimeMillis(),
            )
        }
    }

    private companion object {
        const val TAG = "DataReset"
    }
}
