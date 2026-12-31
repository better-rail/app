package com.betterrail

import android.app.Application
import android.util.Log
import com.betterrail.alarm.ArrivalAlarmScheduler
import com.betterrail.alarm.ArrivalAlarmService
import com.betterrail.data.catalogue.CataloguePart
import com.betterrail.data.catalogue.CatalogueRepository
import com.betterrail.data.device.DeviceSync
import com.betterrail.data.migration.LegacyMigration
import com.betterrail.data.push.PushTokens
import com.betterrail.data.recurring.RecurringRidesRepository
import com.betterrail.data.ride.ArrivalAlarms
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.RailLinesRepository
import com.betterrail.data.status.inForce
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.DataReset
import com.betterrail.data.prefs.ResetMarkers
import com.betterrail.data.prefs.UserDataRepository
import dagger.Lazy
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.flow.update
import com.betterrail.data.vouchers.VoucherRepository
import com.betterrail.data.ride.AppLanguages
import com.betterrail.data.telemetry.AnalyticsProperties
import com.betterrail.data.telemetry.Telemetry
import com.betterrail.data.pictures.StationPictures
import com.betterrail.data.trainpictures.TrainPictures
import com.betterrail.ui.status.StationModel
import com.betterrail.notifications.Channels
import com.betterrail.data.links.HomeShortcuts
import com.betterrail.widget.WidgetFamily
import com.betterrail.widget.WidgetRepository
import com.betterrail.widget.WidgetUpdates
import android.appwidget.AppWidgetProviderInfo
import android.os.Build
import android.app.ActivityManager
import androidx.collection.intSetOf
import androidx.glance.appwidget.GlanceAppWidgetManager
import kotlinx.coroutines.flow.first
import com.betterrail.ui.AppLocale
import com.betterrail.ui.Feedback
import com.betterrail.ui.traininfo.CarArt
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
    @Inject lateinit var railLines: Lazy<RailLinesRepository>
    @Inject lateinit var catalogue: Lazy<CatalogueRepository>
    @Inject lateinit var trainPictures: Lazy<TrainPictures>
    @Inject lateinit var stationPictures: Lazy<StationPictures>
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
    @Inject lateinit var pushHandler: Lazy<com.betterrail.data.push.PushHandler>
    @Inject lateinit var pushSubscriptions: Lazy<com.betterrail.data.push.PushSubscriptions>
    @Inject lateinit var railwayTracks: Lazy<com.betterrail.data.tracks.RailwayTracks>

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /**
     * What every entry point (screens, pushes, receivers, workers) needs: the legacy import, the station list, the ride,
     * an interrupted reset and the alarms, loaded off the main thread.
     */
    lateinit var ready: Deferred<Unit>
        private set

    suspend fun awaitReady() = ready.await()

    /**
     * [ready], then what the main screen's first frame shows (settings, route plan, vouchers, the planner's fonts), read
     * within [UI_WARMUP_MS]: the splash screen waits for this. Past the deadline the screen draws with what it has and
     * the reads keep publishing. Nothing in the background waits for it.
     */
    lateinit var uiReady: Deferred<Unit>
        private set

    // The main activity drew its first frame; background work that doesn't show on it waits for this
    private val firstFrameDrawn = CompletableDeferred<Unit>()
    // Main activities alive: a launch that brings a screen waits for its frame, a start without one doesn't
    private val mainScreens = MutableStateFlow(0)
    // Whether this process started to show a screen: true once the main screen is created, else from the process's
    // importance at startup (see startedForScreen)
    private val screenLaunch = CompletableDeferred<Boolean>()

    fun onFirstFrameDrawn() {
        firstFrameDrawn.complete(Unit)
    }

    fun onMainScreenCreated() {
        screenLaunch.complete(true)
        mainScreens.update { it + 1 }
    }

    fun onMainScreenDestroyed() = mainScreens.update { it - 1 }

    /**
     * After [ready], and on a launch that shows the main screen, after its first frame (or the screen closing before
     * it drew). A start without a screen (a push, widget or alarm) doesn't wait, so its work doesn't depend on a timer
     * outliving it. Only a foreground start that brings no main screen (another activity) waits [SCREEN_WAIT_MS].
     */
    private suspend fun awaitFirstFrame() {
        ready.await()
        if (firstFrameDrawn.isCompleted || !screenLaunch.await()) return
        withTimeoutOrNull(SCREEN_WAIT_MS) { mainScreens.first { it > 0 } } ?: return
        merge(flow { firstFrameDrawn.await(); emit(Unit) }, mainScreens.filter { it == 0 }.map { }).first()
    }

    override fun onCreate() {
        // Hilt injects the fields here
        PerfTrace.section("BR:App.inject") { super.onCreate() }
        PerfTrace.section("BR:App.crashReporting") { Telemetry.startCrashReporting(this) }
        PerfTrace.section("BR:App.channels") { Channels.ensureAppChannels(this) }
        // Before any activity: AppCompat's own version of this would wipe an upgraded rider's language
        PerfTrace.section("BR:App.locale") { runCatching { AppLocale.claimFrameworkSync(this) } }
        // Below Android 13: the app's language record goes back to AppCompat, so a language imported in the background
        // (an upgrade woke the app without a screen) is the first activity's
        runCatching { AppLocale.restoreOnMainThread(this) }
        scope.launch { screenLaunch.complete(startedForScreen()) }
        ready = scope.async {
            // Every step is guarded: one that fails is logged and retried later, it never keeps the app from starting
            suspend fun guard(name: String, block: suspend () -> Unit) {
                try {
                    block()
                } catch (e: kotlinx.coroutines.CancellationException) {
                    throw e
                } catch (e: Exception) {
                    Log.e("BetterRail", "Startup step $name failed", e)
                }
            }
            PerfTrace.async("BR:ready") {
                // The bundled station list doesn't depend on anything below
                val stationList = async { PerfTrace.section("BR:ready.stations") { stations.get().stations } }
                guard("migration") { PerfTrace.async("BR:ready.legacyMigration") { LegacyMigration.ensureMigrated(this@BetterRailApplication) } }
                guard("rides") { PerfTrace.async("BR:ready.rides") { rides.get().initialize() } }
                // A "delete all data" the process died in finishes before anything shows
                guard("reset") { PerfTrace.async("BR:ready.dataReset") { if (resetMarkers.get().inProgress) dataReset.get().resumeIfInterrupted() } }
                // The RN widget's once-a-minute alarm goes before an upgrade's receivers finish (they await this)
                guard("widgets") { PerfTrace.async("BR:ready.widgets") { widgets.get().removeLegacyLeftovers() } }
                Telemetry.publishCachedFlags(this@BetterRailApplication)
                // A force stop drops the app's alarms without telling it; rescheduling is idempotent otherwise
                guard("alarmRestore") { PerfTrace.async("BR:ready.alarmRestore") { ArrivalAlarmScheduler.restore(this@BetterRailApplication) } }
                guard("alarms") { PerfTrace.async("BR:ready.alarms") { alarms.get().refresh() } }
                guard("stations") { stationList.await() }
            }
            Unit
        }
        uiReady = scope.async {
            // The planner's text weights, decoded here into the platform's typeface cache instead of in its first frame
            val fonts = async {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) PerfTrace.section("BR:ready.fonts") {
                    for (font in listOf(R.font.heebo_regular, R.font.heebo_medium, R.font.heebo_bold)) runCatching { resources.getFont(font) }
                }
            }
            // The planner's status icon reads the lines as it is composed
            val lines = async { PerfTrace.section("BR:ready.railLines") { runCatching { railLines.get().catalog } } }
            // The splash never waits forever: past this the first frame draws with what's there
            withTimeoutOrNull(READY_TIMEOUT_MS) { runCatching { ready.await() } }
            // Read after the import and the reset, so the first frame never shows a value they were about to replace
            userData.get().startPublishing(scope)
            vouchers.get().startPublishing()
            PerfTrace.async("BR:ready.userData") {
                withTimeoutOrNull(UI_WARMUP_MS) {
                    userData.get().awaitSnapshots()
                    vouchers.get().awaitSnapshot()
                    fonts.await()
                    lines.await()
                }
            }
            Unit
        }
        scope.launch {
            awaitFirstFrame()
            // Expired vouchers are already hidden when read; this only drops them from the store
            vouchers.get().prune()
        }
        scope.launch(Dispatchers.Default) {
            awaitFirstFrame()
            // Parse the bundled track network off the main thread so opening the status map doesn't wait for it
            railwayTracks.get().network
        }
        scope.launch {
            awaitFirstFrame()
            refreshCatalogue()
        }
        scope.launch {
            awaitFirstFrame()
            // Nobody looks at the trains after a push or for a widget
            if (screenLaunch.await()) refreshPictures()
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
            if (!pushTokens.get().isAvailable) Log.i("BetterRail", "Push disabled: built without a Firebase config for this package")
        }
        scope.launch {
            awaitFirstFrame()
            // Every change to the rides (and the first read) syncs; an unchanged state sends nothing
            recurring.get().rides.distinctUntilChanged().collect { deviceSync.get().sync() }
        }
        scope.launch {
            awaitFirstFrame()
            // The station alerts follow their list in the settings
            pushSubscriptions.get().start()
        }
        // Back online: the arrival alarm's server copy catches up (a token that rotated offline, a sync that failed)
        runCatching {
            getSystemService(android.net.ConnectivityManager::class.java).registerDefaultNetworkCallback(object : android.net.ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: android.net.Network) {
                    if (ready.isCompleted) scope.launch {
                        if (rides.get().value.arrivalAlarm != null) alarms.get().syncWithServer()
                        pushSubscriptions.get().onNetworkAvailable()
                    }
                }
            })
        }
        scope.launch {
            ready.await()
            // The arrival alarm's server copy carries the token too
            pushTokens.get().refreshed.collect {
                deviceSync.get().sync()
                alarms.get().syncWithServer()
                pushSubscriptions.get().onDeviceChanged()
            }
        }
        scope.launch {
            ready.await()
            // The language the startup saw: a change from here on redraws what speaks it
            if (shownDisplay == null) shownDisplay = display()
            // Pushes a slow startup kept the service from handling in its window
            com.betterrail.data.push.PushInbox(this@BetterRailApplication).replay { data, sentAt -> pushHandler.get().handle(data, sentAt) }
        }
        scope.launch {
            awaitFirstFrame()
            // Widgets placed before an upgrade (or a force stop) get their schedule and refresh cadence back; ones that
            // ask for a route (after "delete all data") have nothing to fetch
            if (widgets.get().configuredWidgets().isNotEmpty()) {
                WidgetUpdates.ensureScheduled(this@BetterRailApplication)
                WidgetUpdates.refreshNow(this@BetterRailApplication)
            }
            publishWidgetPreviews()
        }
        scope.launch {
            awaitFirstFrame()
            // The favorites' launcher shortcuts follow every change; the first run replaces the RN app's
            val stores = AppStores.get(this@BetterRailApplication)
            stores.favorites.data.catch { }.distinctUntilChanged().collect { favorites ->
                // While the RN favorites aren't imported, an empty list would disable the rider's pinned shortcuts
                val imported = runCatching { LegacyMigration.resolved(stores.migration.data.first(), stores.ledger, "favorites") }.getOrDefault(false)
                if (imported) HomeShortcuts.publish(this@BetterRailApplication, favorites.routes, stations.get())
            }
        }
        // A stop's alarm stopped ringing (it may have been the last): the ride's alarm follows without waiting to resume
        ArrivalAlarmService.stopListeners.add { if (ready.isCompleted) scope.launch { alarms.get().refresh() } }
    }

    /**
     * The stations and lines the railway changed since this build. The widgets and shortcuts that name a station it
     * opened or renamed follow; the status screens read the lines themselves.
     */
    private suspend fun refreshCatalogue() {
        val changed = catalogue.get().refresh()
        // Every time, not only after a download: an app update may be what retired a line. A followed station limited to
        // it follows the lines that took over; the change reaches the server as any other change to the list does
        runCatching { userData.get().updateSettings { it.copy(stationAlerts = it.stationAlerts.inForce(railLines.get().catalog)) } }
        if (CataloguePart.Stations !in changed) return
        WidgetUpdates.redraw(this)
        runCatching { HomeShortcuts.publish(this, AppStores.get(this).favorites.data.first().routes, stations.get()) }
    }

    /** The pictures of the trains, for the way they run in the app's language, and then of the stations */
    private suspend fun refreshPictures() {
        trainPictures.get().refresh(CarArt.entries.mapTo(mutableSetOf()) { it.picture }, runsLeft = AppLanguages.current(this).isRtl)
        stationPictures.get().refresh(StationModel.pictures)
    }

    @Volatile private var shownDisplay: Pair<com.betterrail.data.stations.AppLanguage, Boolean>? = null

    private fun display() = AppLanguages.current(this) to AppLanguages.use12HourClock(this)

    /**
     * After a language or clock-format change (in the app, or in Android 13+'s per-app language settings): widgets,
     * their previews, the notification channels and the live ride redraw in it. The shortcuts follow on resume.
     */
    suspend fun onDisplayMaybeChanged(force: Boolean = false) {
        if (!ready.isCompleted) return
        val display = display()
        val changed = force || (shownDisplay != null && shownDisplay != display)
        shownDisplay = display
        if (!changed) return
        // The server's reminders speak the device's locale too, and so do the station alerts
        deviceSync.get().sync()
        pushSubscriptions.get().onDeviceChanged()
        WidgetUpdates.redraw(this)
        publishWidgetPreviews()
        Channels.ensureAppChannels(this)
        ArrivalAlarmService.createChannel(this)
        rides.get().controller.rerender()
        runCatching { HomeShortcuts.publish(this, AppStores.get(this).favorites.data.first().routes, stations.get()) }
    }

    /**
     * Whether this process is starting to show an activity: it is foreground from the start then, while a push, widget
     * update or alarm starts it in the background (cached). Read off the main thread at startup.
     */
    private fun startedForScreen(): Boolean {
        val info = ActivityManager.RunningAppProcessInfo()
        runCatching { ActivityManager.getMyMemoryState(info) }.onFailure { return false }
        return info.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
    }

    private companion object {
        /** A foreground start without the main screen (the alarm or a widget's setup screen) goes ahead after this */
        const val SCREEN_WAIT_MS = 2_000L
        /** The longest the splash waits for the startup gate (import, reset recovery) */
        const val READY_TIMEOUT_MS = 8_000L
        /** The longest the splash waits for the first frame's reads once the startup gate is done */
        const val UI_WARMUP_MS = 1_000L
    }

    /** Android 15 launchers show widget previews drawn from the widget itself; set once per app version (rate-limited). */
    private suspend fun publishWidgetPreviews() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) return
        val prefs = getSharedPreferences("widget_previews", MODE_PRIVATE)
        // Per version and language: the previews speak the app language. The trailing number marks the preview layout.
        val published = "${BuildConfig.VERSION_CODE}:${AppLanguages.current(this).code}:2"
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
            // The language may have turned the trains around
            launch { refreshPictures() }
            // The widgets, shortcuts and notifications speak the app language and its clock format
            onDisplayMaybeChanged()
            // Also retries a publication the background rate limit refused; an unchanged set isn't sent again
            runCatching { HomeShortcuts.publish(this@BetterRailApplication, AppStores.get(this@BetterRailApplication).favorites.data.first().routes, stations.get()) }
            // Awaited: the alarm's refresh below must see the ride the notification's receivers left
            rides.get().reloadFromPrefs()
            rides.get().refreshPermissions()
            alarms.get().refresh()
            // A rotated token the ride's server record didn't get yet
            runCatching { rides.get().reconcileToken() }
            vouchers.get().prune()
            deviceSync.get().sync(resetRetries = true)
            refreshCatalogue()
            // The notification permission may have changed in the device settings meanwhile
            pushSubscriptions.get().onForeground()
        }
    }
}
