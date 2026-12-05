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
import com.betterrail.data.prefs.ResetMarkers
import com.betterrail.data.prefs.UserDataRepository
import dagger.Lazy
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull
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

    // Lazy: built on the startup's IO thread (or where first needed), not in Hilt's injection on the main thread
    @Inject lateinit var stations: Lazy<StationsRepository>
    @Inject lateinit var rides: Lazy<RideRepository>
    @Inject lateinit var alarms: Lazy<ArrivalAlarms>
    @Inject lateinit var recurring: Lazy<RecurringRidesRepository>
    @Inject lateinit var deviceSync: Lazy<DeviceSync>
    @Inject lateinit var pushTokens: Lazy<PushTokens>
    @Inject lateinit var resetMarkers: Lazy<ResetMarkers>
    @Inject lateinit var dataReset: Lazy<DataReset>
    @Inject lateinit var vouchers: Lazy<VoucherRepository>
    @Inject lateinit var widgets: Lazy<WidgetRepository>
    @Inject lateinit var userData: Lazy<UserDataRepository>

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /**
     * The legacy import, the station list, the ride, an interrupted reset and the first frame's settings and route
     * plan, loaded off the main thread; the splash screen waits for it.
     */
    lateinit var ready: Deferred<Unit>
        private set

    suspend fun awaitReady() = ready.await()

    // The main activity drew its first frame; background work that doesn't show on it waits for this
    private val firstFrameDrawn = CompletableDeferred<Unit>()

    fun onFirstFrameDrawn() {
        firstFrameDrawn.complete(Unit)
    }

    /** After [ready] and the first frame, or a moment after [ready] when no screen is coming (a push, widget or alarm start). */
    private suspend fun awaitFirstFrame() {
        ready.await()
        withTimeoutOrNull(FIRST_FRAME_WAIT_MS) { firstFrameDrawn.await() }
    }

    override fun onCreate() {
        // Hilt injects the fields here
        PerfTrace.section("BR:App.inject") { super.onCreate() }
        PerfTrace.section("BR:App.crashReporting") { Telemetry.startCrashReporting(this) }
        PerfTrace.section("BR:App.channels") { Channels.ensureAppChannels(this) }
        ready = scope.async {
            PerfTrace.async("BR:ready") {
                // The bundled station list doesn't depend on anything below
                val stationList = async { PerfTrace.section("BR:ready.stations") { stations.get().stations } }
                // The planner's text weights, decoded here into the platform's typeface cache instead of in its first frame
                val fonts = async {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) PerfTrace.section("BR:ready.fonts") {
                        for (font in listOf(R.font.heebo_regular, R.font.heebo_medium, R.font.heebo_bold)) runCatching { resources.getFont(font) }
                    }
                }
                PerfTrace.async("BR:ready.legacyMigration") { LegacyMigration.ensureMigrated(this@BetterRailApplication) }
                PerfTrace.async("BR:ready.rides") { rides.get().initialize() }
                // A "delete all data" the process died in finishes before anything shows
                PerfTrace.async("BR:ready.dataReset") { if (resetMarkers.get().inProgress) dataReset.get().resumeIfInterrupted() }
                // What the first frame shows: the theme and the planner's stations, read after the import and the reset
                PerfTrace.async("BR:ready.userData") { userData.get().warmUp(scope) }
                Telemetry.publishCachedFlags(this@BetterRailApplication)
                // A force stop drops the app's alarms without telling it; rescheduling is idempotent otherwise
                PerfTrace.async("BR:ready.alarmRestore") { ArrivalAlarmScheduler.restore(this@BetterRailApplication) }
                PerfTrace.async("BR:ready.alarms") { alarms.get().refresh() }
                stationList.await()
                fonts.await()
            }
            Unit
        }
        scope.launch {
            awaitFirstFrame()
            // Expired vouchers are already hidden when read; this only drops them from the store
            vouchers.get().prune()
            widgets.get().removeLegacyLeftovers()
        }
        scope.launch {
            awaitFirstFrame()
            val stores = AppStores.get(this@BetterRailApplication)
            PerfTrace.async("BR:telemetryStart") { Telemetry.start(this@BetterRailApplication, stores, AppLanguages.current(this@BetterRailApplication).code) }
            // RN applyColorScheme / applyTheme: the appearance properties follow every change (only changes are sent)
            stores.settings.data.catch { }.distinctUntilChanged { a, b -> a.colorScheme == b.colorScheme && a.accentTheme == b.accentTheme }
                .collect { AnalyticsProperties.syncAppearance(this@BetterRailApplication, it) }
        }
        if (Feedback.quiet) Log.i("BetterRail", "Quiet mode: haptics, alarm sound and vibration off; notifications on silent channels")
        scope.launch {
            if (!pushTokens.get().isAvailable) Log.i("BetterRail", "Push disabled: built without app/google-services.json")
        }
        scope.launch {
            awaitFirstFrame()
            // Every change to the rides (and the first read) syncs; an unchanged state sends nothing
            recurring.get().rides.distinctUntilChanged().collect { deviceSync.get().sync() }
        }
        scope.launch {
            ready.await()
            pushTokens.get().refreshed.collect { deviceSync.get().sync() }
        }
        scope.launch {
            awaitFirstFrame()
            // Widgets placed before an upgrade (or a force stop) get their schedule and refresh cadence back
            if (widgets.get().placedWidgets().isNotEmpty()) {
                WidgetUpdates.ensureScheduled(this@BetterRailApplication)
                WidgetUpdates.refreshNow(this@BetterRailApplication)
            }
            publishWidgetPreviews()
        }
        scope.launch {
            awaitFirstFrame()
            // The favorites' launcher shortcuts follow every change; the first run replaces the RN app's
            AppStores.get(this@BetterRailApplication).favorites.data.catch { }.distinctUntilChanged()
                .collect { HomeShortcuts.publish(this@BetterRailApplication, it.routes, stations.get()) }
        }
        // A stop's alarm stopped ringing (it may have been the last): the ride's alarm follows without waiting to resume
        ArrivalAlarmService.stopListeners.add { if (ready.isCompleted) scope.launch { alarms.get().refresh() } }
    }

    @Volatile private var shownDisplay: Pair<com.betterrail.data.stations.AppLanguage, Boolean>? = null

    /** Android 15 launchers show widget previews drawn from the widget itself; set once per app version (rate-limited). */
    private companion object {
        const val FIRST_FRAME_WAIT_MS = 2_000L
    }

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
            // On a cold start this repeats what the startup just did, so it waits until the first frame is up
            awaitFirstFrame()
            // The widgets and shortcuts speak the app language and its clock format
            val display = AppLanguages.current(this@BetterRailApplication) to AppLanguages.use12HourClock(this@BetterRailApplication)
            if (shownDisplay != null && shownDisplay != display) {
                WidgetUpdates.redraw(this@BetterRailApplication)
                publishWidgetPreviews()
            }
            shownDisplay = display
            // Also retries a publication the background rate limit refused; an unchanged set isn't sent again
            runCatching { HomeShortcuts.publish(this@BetterRailApplication, AppStores.get(this@BetterRailApplication).favorites.data.first().routes, stations.get()) }
            rides.get().reloadFromPrefs()
            rides.get().refreshPermissions()
            alarms.get().refresh()
            vouchers.get().prune()
            deviceSync.get().sync(resetRetries = true)
        }
    }
}
