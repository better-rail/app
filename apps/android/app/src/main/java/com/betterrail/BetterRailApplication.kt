package com.betterrail

import android.app.Application
import android.util.Log
import com.betterrail.alarm.ArrivalAlarmScheduler
import com.betterrail.alarm.ArrivalAlarmService
import com.betterrail.data.device.DeviceSync
import com.betterrail.data.migration.LegacyMigration
import com.betterrail.data.push.PushTokens
import com.betterrail.data.recurring.RecurringRidesRepository
import com.betterrail.data.ride.ArrivalAlarms
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.DataReset
import com.betterrail.data.vouchers.VoucherRepository
import com.betterrail.data.ride.AppLanguages
import com.betterrail.data.telemetry.AnalyticsProperties
import com.betterrail.data.telemetry.Telemetry
import com.betterrail.notifications.Channels
import com.betterrail.data.links.HomeShortcuts
import com.betterrail.widget.WidgetFamily
import com.betterrail.widget.WidgetRepository
import com.betterrail.widget.WidgetUpdates
import android.appwidget.AppWidgetProviderInfo
import android.os.Build
import androidx.collection.intSetOf
import androidx.glance.appwidget.GlanceAppWidgetManager
import kotlinx.coroutines.flow.first
import com.betterrail.ui.Feedback
import dagger.hilt.android.HiltAndroidApp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import javax.inject.Inject

@HiltAndroidApp
class BetterRailApplication : Application() {

    @Inject lateinit var stations: StationsRepository
    @Inject lateinit var rides: RideRepository
    @Inject lateinit var alarms: ArrivalAlarms
    @Inject lateinit var recurring: RecurringRidesRepository
    @Inject lateinit var deviceSync: DeviceSync
    @Inject lateinit var pushTokens: PushTokens
    @Inject lateinit var dataReset: DataReset
    @Inject lateinit var vouchers: VoucherRepository
    @Inject lateinit var widgets: WidgetRepository

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** The legacy import, the station list and the ride, loaded off the main thread; the splash screen waits for it. */
    lateinit var ready: Deferred<Unit>
        private set

    suspend fun awaitReady() = ready.await()

    override fun onCreate() {
        // Hilt injects the fields here
        PerfTrace.section("BR:App.inject") { super.onCreate() }
        PerfTrace.section("BR:App.crashReporting") { Telemetry.startCrashReporting(this) }
        PerfTrace.section("BR:App.channels") { Channels.ensureAppChannels(this) }
        ready = scope.async {
            PerfTrace.async("BR:ready") {
                PerfTrace.async("BR:ready.legacyMigration") { LegacyMigration.ensureMigrated(this@BetterRailApplication) }
                PerfTrace.section("BR:ready.stations") { stations.stations }
                PerfTrace.async("BR:ready.rides") { rides.initialize() }
                // A "delete all data" the process died in finishes before anything shows
                PerfTrace.async("BR:ready.dataReset") { dataReset.resumeIfInterrupted() }
                PerfTrace.async("BR:ready.vouchers") { vouchers.prune() }
                PerfTrace.async("BR:ready.widgets") { widgets.removeLegacyLeftovers() }
                // A force stop drops the app's alarms without telling it; rescheduling is idempotent otherwise
                PerfTrace.async("BR:ready.alarmRestore") { ArrivalAlarmScheduler.restore(this@BetterRailApplication) }
                PerfTrace.async("BR:ready.alarms") { alarms.refresh() }
            }
            Unit
        }
        scope.launch {
            ready.await()
            val stores = AppStores.get(this@BetterRailApplication)
            PerfTrace.async("BR:telemetryStart") { Telemetry.start(this@BetterRailApplication, stores, AppLanguages.current(this@BetterRailApplication).code) }
            // RN applyColorScheme / applyTheme: the appearance properties follow every change (only changes are sent)
            stores.settings.data.catch { }.distinctUntilChanged { a, b -> a.colorScheme == b.colorScheme && a.accentTheme == b.accentTheme }
                .collect { AnalyticsProperties.syncAppearance(this@BetterRailApplication, it) }
        }
        if (Feedback.quiet) Log.i("BetterRail", "Quiet mode: haptics, alarm sound and vibration off; notifications on silent channels")
        if (!pushTokens.isAvailable) Log.i("BetterRail", "Push disabled: built without app/google-services.json")
        scope.launch {
            ready.await()
            // Every change to the rides (and the first read) syncs; an unchanged state sends nothing
            recurring.rides.distinctUntilChanged().collect { deviceSync.sync() }
        }
        scope.launch {
            ready.await()
            pushTokens.refreshed.collect { deviceSync.sync() }
        }
        scope.launch {
            ready.await()
            // Widgets placed before an upgrade (or a force stop) get their schedule and refresh cadence back
            if (widgets.placedWidgets().isNotEmpty()) {
                WidgetUpdates.ensureScheduled(this@BetterRailApplication)
                WidgetUpdates.refreshNow(this@BetterRailApplication)
            }
            publishWidgetPreviews()
        }
        scope.launch {
            ready.await()
            // The favorites' launcher shortcuts follow every change; the first run replaces the RN app's
            AppStores.get(this@BetterRailApplication).favorites.data.catch { }.distinctUntilChanged()
                .collect { HomeShortcuts.publish(this@BetterRailApplication, it.routes, stations) }
        }
        // A stop's alarm stopped ringing (it may have been the last): the ride's alarm follows without waiting to resume
        ArrivalAlarmService.stopListeners.add { if (ready.isCompleted) scope.launch { alarms.refresh() } }
    }

    @Volatile private var shownDisplay: Pair<com.betterrail.data.stations.AppLanguage, Boolean>? = null

    /** Android 15 launchers show widget previews drawn from the widget itself; set once per app version (rate-limited). */
    private suspend fun publishWidgetPreviews() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) return
        val prefs = getSharedPreferences("widget_previews", MODE_PRIVATE)
        // Per version and language: the previews speak the app language
        val published = "${BuildConfig.VERSION_CODE}:${AppLanguages.current(this).code}"
        if (prefs.getString("published", null) == published) return
        val manager = GlanceAppWidgetManager(this)
        val done = WidgetFamily.entries.all { family ->
            runCatching {
                manager.setWidgetPreviews(family.receiver.kotlin, intSetOf(AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN))
            }.getOrNull() == GlanceAppWidgetManager.SET_WIDGET_PREVIEWS_RESULT_SUCCESS
        }
        if (done) prefs.edit().putString("published", published).apply()
    }

    /**
     * The app's screen came back (RN's AppState "active"): catch up with what the receivers, pushes and the alarm did
     * meanwhile. The full-screen alarm is another activity, so this follows the main activity, not the process.
     */
    fun onAppResumed() {
        if (!ready.isCompleted) return
        scope.launch {
            // The widgets and shortcuts speak the app language and its clock format
            val display = AppLanguages.current(this@BetterRailApplication) to AppLanguages.use12HourClock(this@BetterRailApplication)
            if (shownDisplay != null && shownDisplay != display) {
                WidgetUpdates.redraw(this@BetterRailApplication)
                publishWidgetPreviews()
            }
            shownDisplay = display
            // Also retries a publication the background rate limit refused; an unchanged set isn't sent again
            runCatching { HomeShortcuts.publish(this@BetterRailApplication, AppStores.get(this@BetterRailApplication).favorites.data.first().routes, stations) }
            rides.reloadFromPrefs()
            rides.refreshPermissions()
            alarms.refresh()
            vouchers.prune()
            deviceSync.sync(resetRetries = true)
        }
    }
}
