package com.betterrail.data.prefs

import android.app.NotificationManager
import android.content.Context
import android.util.Log
import androidx.work.WorkManager
import com.betterrail.alarm.ArrivalAlarmScheduler
import com.betterrail.data.device.PendingDeletion
import com.betterrail.data.migration.LegacyMigration
import com.betterrail.data.push.AlertNotifications
import com.betterrail.data.push.AutoStartWorker
import com.betterrail.data.ride.RideHistoryData
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.ride.StoppedRides
import com.betterrail.data.routes.RouteRepository
import com.betterrail.data.telemetry.Telemetry
import com.betterrail.data.vouchers.VoucherBackend
import com.betterrail.data.vouchers.VoucherRepository
import com.betterrail.liveride.LiveRideNotifier
import dagger.hilt.android.qualifiers.ApplicationContext
import androidx.datastore.dataStoreFile
import com.betterrail.data.telemetry.ConsentRecord
import io.sentry.Sentry
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineExceptionHandler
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
class ResetMarkers(private val context: Context) : PendingDeletion {
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    var inProgress: Boolean
        get() = prefs.getBoolean(KEY_IN_PROGRESS, false)
        set(value) {
            val edit = prefs.edit().putBoolean(KEY_IN_PROGRESS, value)
            // A new reset generation, on disk: work authorized before it (a start, an order, a pin) can't act after it
            if (value) edit.putInt(KEY_GENERATION, prefs.getInt(KEY_GENERATION, 0) + 1)
            check(edit.commit())
        }

    /** Failed attempts of the reset in progress; bounded, so a step that keeps failing can't hold the app forever */
    fun recordFailure(): Int = (prefs.getInt(KEY_FAILURES, 0) + 1).also { prefs.edit().putInt(KEY_FAILURES, it).commit() }

    fun clearFailures() {
        prefs.edit().remove(KEY_FAILURES).commit()
    }

    override fun isPending() = prefs.getBoolean(KEY_DEVICE, false)

    fun markDevicePending() = check(prefs.edit().putBoolean(KEY_DEVICE, true).commit())

    /** The server let the device go: the RN credential kept for that deletion has nothing left to do */
    override fun done() {
        prefs.edit().putBoolean(KEY_DEVICE, false).commit()
        context.getSharedPreferences("SecureStore", Context.MODE_PRIVATE).edit().remove("key_v1-device_identity").commit()
    }

    companion object {
        private const val PREFS = "data_reset"
        private const val KEY_IN_PROGRESS = "inProgress"
        private const val KEY_DEVICE = "deviceDeletionPending"
        private const val KEY_GENERATION = "generation"
        private const val KEY_FAILURES = "failures"

        /** The current reset generation: taken where work is authorized, checked again right before it acts */
        fun generation(context: Context): Int = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getInt(KEY_GENERATION, 0)

        /**
         * For entry points without the app's startup (receivers, a link, a callback): a reset is running, or was
         * interrupted and not finished yet, so nothing may write the rider's data or ring for it.
         */
        fun isInProgress(context: Context): Boolean = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_IN_PROGRESS, false)

        /** Whether work authorized at [taken] may still act: no reset began since, and none is running. */
        fun mayWrite(context: Context, taken: Int): Boolean = generation(context) == taken && !isInProgress(context)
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
    private val pushSubscriptions: com.betterrail.data.push.PushSubscriptions,
    val markers: ResetMarkers,
) {
    // A failing reset is logged and retried on the next launch, never thrown at the app's startup
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO + CoroutineExceptionHandler { _, e -> Log.e(TAG, "Data reset failed", e) })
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

    /**
     * One critical section: the ride lifecycle lock is held throughout, and a new reset generation is on disk before
     * anything is cleared, which every writer and network submit checks right before it acts. Each step is guarded:
     * one that fails keeps the reset owed for the next launch, at most [MAX_FAILURES] times.
     */
    private suspend fun run() {
        markers.inProgress = true
        val failed = mutableListOf<String>()
        suspend fun step(name: String, block: suspend () -> Unit) {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failed += name
                Log.e(TAG, "Reset step $name failed: ${e.javaClass.simpleName}")
            }
        }

        rides.resetAll {
            // The server's copy goes, whatever identity turns out to hold it (DeviceSync resolves which)
            step("device") { markers.markDevicePending() }
            // A choice that was never known stays off until the rider makes one in the app
            step("consent") { if (ConsentRecord.read(context) == null) ConsentRecord.write(context, disabled = true, explicit = false) }
            step("vouchersMemory") { voucherRepository.reset() }
            step("autoStart") { WorkManager.getInstance(context).cancelAllWorkByTag(AutoStartWorker.WORK_TAG).result.get() }
            step("alarm") {
                ArrivalAlarmScheduler.cancel(context)
                context.getSharedPreferences("arrival_alarm_moves", Context.MODE_PRIVATE).edit().clear().commit()
            }
            step("notifications") {
                LiveRideNotifier.cancel(context)
                cancelPostedNotifications()
            }
            // Best effort: the server stops pushing station alerts before their tokens are forgotten
            step("pushSubscriptions") { pushSubscriptions.unsubscribeAll() }
            // The analytics identity first: a properties write in flight must not bring the old ones back after the clear
            step("analytics") { Telemetry.resetIdentity(context) }
            step("stores") {
                stores.routePlan.updateData { RoutePlan() }
                stores.recentSearches.updateData { RecentSearches() }
                stores.favorites.updateData { Favorites() }
                stores.settings.updateData { AppSettings() }
                stores.user.updateData { UserData(disableTelemetry = it.disableTelemetry) }
                stores.vouchers.updateData { VouchersData() }
                stores.recurringRides.updateData { RecurringRidesData() }
                stores.busFavorites.updateData { BusFavoritesData() }
                stores.rideHistory.updateData { RideHistoryData() }
                // Only the telemetry choice and the language stay; the RN app's PostHog id and person properties go
                stores.appFlags.updateData { AppFlags(appLanguage = it.appLanguage, telemetryDisabled = it.telemetryDisabled) }
            }
            // Unreadable copies set aside, pushes and occurrences kept for replay, and what the stores' ledger knew
            step("sideFiles") { eraseSideFiles() }
            // Placed widgets stay on the home screen (the app can't remove them) and ask for a route again
            step("widgets") {
                widgets.clearAll()
                WidgetUpdates.cancelAll(context)
            }
            step("shortcuts") { HomeShortcuts.clear(context) }
            step("network") {
                routes.forget()
                vouchers.signOut()
            }
            step("legacy") { eraseLegacyData() }
        }
        // Only the redraw is outside the transaction: a launcher hiccup isn't the rider's data
        runCatching { WidgetUpdates.redraw(context) }

        if (failed.isNotEmpty()) {
            val failures = markers.recordFailure()
            if (Sentry.isEnabled()) Sentry.captureMessage("Data reset failed: ${failed.joinToString()} (attempt $failures)")
            // Owed for the next launch, a bounded number of times
            if (failures < MAX_FAILURES) return
            Log.e(TAG, "Data reset gave up after $failures attempts: ${failed.joinToString()}")
        }
        markers.clearFailures()
        markers.inProgress = false
        // Retried by the sync's own schedule and on every foreground until the server let the device go
        deviceSync.sync(resetRetries = true)
    }

    private fun eraseSideFiles() {
        context.dataStoreFile("x").parentFile?.listFiles()?.filter { ".unreadable" in it.name }?.forEach { check(it.delete() || !it.exists()) }
        for (name in listOf("push_inbox", "auto_start_occurrences", "reminder_pending")) {
            context.getSharedPreferences(name, Context.MODE_PRIVATE).edit().clear().commit()
        }
        StoppedRides(context).clear()
        stores.ledger.clear()
    }

    private fun cancelPostedNotifications() {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        runCatching {
            // Recurring ride reminders, and station alerts about stations the reset forgets
            manager.activeNotifications
                .filter { it.tag?.startsWith("recurring-ride-") == true || it.tag?.startsWith(AlertNotifications.STATION_TAG_PREFIX) == true }
                .forEach { manager.cancel(it.tag, it.id) }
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
        const val MAX_FAILURES = 3
    }
}
