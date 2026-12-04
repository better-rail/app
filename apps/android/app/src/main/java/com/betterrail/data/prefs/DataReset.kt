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
    private val prefs = context.getSharedPreferences("data_reset", Context.MODE_PRIVATE)

    var inProgress: Boolean
        get() = prefs.getBoolean(KEY_IN_PROGRESS, false)
        set(value) = check(prefs.edit().putBoolean(KEY_IN_PROGRESS, value).commit())

    override fun isPending() = prefs.getBoolean(KEY_DEVICE, false)

    fun markDevicePending() = check(prefs.edit().putBoolean(KEY_DEVICE, true).commit())

    override fun done() {
        prefs.edit().putBoolean(KEY_DEVICE, false).apply()
    }

    private companion object {
        const val KEY_IN_PROGRESS = "inProgress"
        const val KEY_DEVICE = "deviceDeletionPending"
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
        // The server still holds this device; its deletion is owed until it goes through, under the current identity
        if (runCatching { stores.deviceIdentity.data.first() }.getOrNull() != null) markers.markDevicePending()

        // No ride, alarm, auto-start or reminder outlives the data
        rides.value.id?.let { rides.stopRide(it) } ?: rides.cancelStart()
        // An alarm the device still holds without a ride (a start abandoned midway) goes too
        ArrivalAlarmScheduler.cancel(context)
        WorkManager.getInstance(context).cancelAllWorkByTag(AutoStartWorker.WORK_TAG)
        cancelReminders()

        stores.routePlan.updateData { RoutePlan() }
        stores.recentSearches.updateData { RecentSearches() }
        stores.favorites.updateData { Favorites() }
        stores.settings.updateData { AppSettings() }
        // The ride's in-memory state is what persists, so it's reset there
        rides.update {
            it.copy(rideCount = 0, arrivalAlarmFullScreenPrompted = false, arrivalAlarm = null, arrivalAlarmStops = null, arrivalAlarmRangStops = emptyList())
        }
        rides.persist()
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
        Telemetry.resetIdentity()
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
     * SecureStore and the RN-only preference keys. The import is marked done, so nothing comes back.
     */
    private suspend fun eraseLegacyData() {
        val database = context.getDatabasePath("RKStorage")
        for (suffix in listOf("", "-journal", "-wal", "-shm")) File(database.path + suffix).delete()
        context.getSharedPreferences("SecureStore", Context.MODE_PRIVATE).edit().remove("key_v1-device_identity").commit()
        context.getSharedPreferences("${context.packageName}_preferences", Context.MODE_PRIVATE).edit()
            .remove("apiBaseUrl").remove("nativelyStoppedRideId").remove("userLocale").commit()
        stores.migration.updateData {
            it.copy(version = LegacyMigration.VERSION, completedStores = LegacyMigration.STORES, migratedAt = it.migratedAt.takeIf { at -> at > 0 } ?: System.currentTimeMillis())
        }
    }

    private companion object {
        const val TAG = "DataReset"
    }
}
