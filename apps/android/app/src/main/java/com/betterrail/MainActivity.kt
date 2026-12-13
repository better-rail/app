package com.betterrail

import android.content.Context
import android.content.Intent
import com.betterrail.data.links.WebLinks
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.telemetry.FeatureFlags
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.settings.ForceUpdateScreen
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.window.SplashScreenView
import kotlinx.coroutines.delay
import kotlinx.coroutines.Job
import kotlinx.coroutines.withTimeoutOrNull
import androidx.annotation.RequiresApi
import com.betterrail.ui.theme.SplashThemes
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.map
import android.view.Choreographer
import androidx.compose.runtime.mutableStateOf
import com.betterrail.data.push.AlertTarget
import com.betterrail.data.push.RecurringRideReminder
import com.betterrail.ui.navigation.StationKey
import com.betterrail.data.push.departureTime
import com.betterrail.data.routes.DateType
import com.betterrail.ui.navigation.RouteListKey
import com.betterrail.ui.navigation.ActiveRideKey
import com.betterrail.ui.navigation.PendingNavigation
import com.betterrail.ui.navigation.RouteDetailsKey
import com.betterrail.data.links.AppLink
import com.betterrail.data.links.AppLinks
import com.betterrail.data.ride.RideRepository
import android.os.PersistableBundle
import androidx.core.content.IntentCompat
import androidx.compose.runtime.snapshotFlow
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import com.betterrail.ui.DebugAccessibility
import com.betterrail.ui.AppLocale
import com.betterrail.ui.Feedback
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.compose.ui.Modifier
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.data.prefs.AppSettings
import com.betterrail.data.prefs.ResetMarkers
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.stations.StationsRepository
import com.betterrail.ui.BetterRailApp
import com.betterrail.ui.components.LocalShowThemeBackground
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.ColorSchemePreference
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject

private const val KEY_LINK = "linkInFlight"
private const val SPLASH_PREFS = "splash"
private const val KEY_SPLASH_THEME = "theme"
// The system hands its splash over within a frame or two of the first one
private const val SPLASH_HANDOVER_MS = 2_000L
// The longest a launch waits for its link's screen before showing the planner
private const val LAUNCH_LINK_WAIT_MS = 500L

// AppCompatActivity so AppCompatDelegate's per-app language also applies on Android 12 and below
@AndroidEntryPoint
class MainActivity : AppCompatActivity() {

    @Inject lateinit var recurring: com.betterrail.data.recurring.RecurringRidesRepository
    @Inject lateinit var userData: UserDataRepository
    @Inject lateinit var stations: StationsRepository
    @Inject lateinit var rides: dagger.Lazy<RideRepository>

    /** Where a link, shortcut or reminder sends the app */
    private val pendingNavigation = mutableStateOf<PendingNavigation?>(null)

    /** The link being opened, kept across a recreation until the app has navigated to it */
    private var linkInFlight: Intent? = null

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(AppLocale.withAppLocale(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val app = application as BetterRailApplication
        app.onMainScreenCreated()
        // The startup gate and the first frame's reads (bounded: past their deadline the screen draws with what it has)
        val startup = app.uiReady
        var settingsLoaded = false
        installSplashScreen().apply {
            setKeepOnScreenCondition { !startup.isCompleted || !settingsLoaded }
            // The first frame is the loaded planner: show it at once instead of fading the splash out over it
            setOnExitAnimationListener { it.remove() }
        }
        enableEdgeToEdge(navigationBarStyle = SystemBarStyle.auto(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT))
        super.onCreate(savedInstanceState)
        lifecycleScope.launch {
            if (ReminderActivity.pending.value == null) ReminderActivity.restore(this@MainActivity)?.let { ReminderActivity.pending.value = it }
            ReminderActivity.pending.collect { reminder ->
                if (reminder != null) {
                    // Cleared only once opened: a screen recreated while this waits for the startup opens it instead
                    openReminder(reminder)
                    ReminderActivity.opened(this@MainActivity, reminder)
                }
            }
        }
        lifecycleScope.launch {
            AlertActivity.pending.collect { target ->
                if (target != null) {
                    openAlert(target)
                    AlertActivity.pending.compareAndSet(target, null)
                }
            }
        }
        // View-level haptics (system widgets) follow the debug quiet switch too
        if (Feedback.quiet) window.decorView.isHapticFeedbackEnabled = false
        val setContentTrace = PerfTrace.beginAsync("BR:Main.firstCompose")
        setContent {
            // Published only after the startup gate, so a cold start composes the app in its first frame with the
            // imported settings; if their read outlasted the gate's deadline, the defaults show until it lands
            val settings by userData.currentSettings.collectAsStateWithLifecycle()
            // A link the app was launched with is resolved first, so the first frame is already its screen
            val started by produceState(startup.isCompleted && launchLink.isCompleted) {
                startup.await()
                withTimeoutOrNull(LAUNCH_LINK_WAIT_MS) { launchLink.await() }
                value = true
            }
            if (!started) return@setContent
            val current = settings ?: AppSettings()
            SideEffect {
                if (!settingsLoaded) {
                    PerfTrace.endAsync("BR:Main.firstCompose", setContentTrace)
                    // Once this frame is drawn, the startup's background work may run
                    window.decorView.post {
                        Choreographer.getInstance().postFrameCallback {
                            app.onFirstFrameDrawn()
                            firstFrameDrawn.complete(Unit)
                        }
                    }
                }
                settingsLoaded = true
            }
            BetterRailTheme(
                themeId = current.accentTheme,
                colorSchemePreference = ColorSchemePreference.from(current.colorScheme),
            ) {
                val haptics = if (Feedback.quiet) Feedback.silentHaptics else LocalHapticFeedback.current
                CompositionLocalProvider(LocalShowThemeBackground provides current.showThemeBackground, LocalHapticFeedback provides haptics) {
                    val flags by FeatureFlags.state.collectAsStateWithLifecycle()
                    Box(Modifier.fillMaxSize().background(BetterRailTheme.colors.background)) {
                        if (FeatureFlags.isUpdateRequired(flags, BuildConfig.VERSION_NAME)) ForceUpdateScreen() else BetterRailApp(stations, pendingNavigation)
                    }
                }
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) hideSplashCopy()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) persistSplashTheme()
        if (BuildConfig.DEBUG) window.decorView.post { DebugAccessibility.forceSemanticsEvents(window.decorView) }
        val link = if (savedInstanceState == null) {
            handleLink(intent)
        } else {
            androidx.core.os.BundleCompat.getParcelable(savedInstanceState, KEY_LINK, Intent::class.java)?.let { handleLink(it, restored = true) }
        }
        if (link == null) launchLink.complete(Unit) else link.invokeOnCompletion { launchLink.complete(Unit) }
        lifecycleScope.launch {
            // The back stack took the target: the link is done
            snapshotFlow { pendingNavigation.value }.collect {
                if (it == null && linkNavigated) {
                    linkNavigated = false
                    linkInFlight = null
                    userData.linkInProgress.value = false
                }
            }
        }
    }

    private var linkNavigated = false

    private val firstFrameDrawn = CompletableDeferred<Unit>()

    /** The link this activity was created with has set its screen (or wasn't one) */
    private val launchLink = CompletableDeferred<Unit>()

    /**
     * Android 12+ hands the system splash to the app as a copy drawn over the first frame, but can hide its own window
     * a frame before that copy is on screen: planner, splash, planner. The copy is hidden before it draws, so the
     * planner stays (the exit listener then removes it).
     */
    @RequiresApi(Build.VERSION_CODES.S)
    private fun hideSplashCopy() {
        val decor = window.decorView as ViewGroup
        val hide = object : ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                for (i in 0 until decor.childCount) {
                    val child = decor.getChildAt(i)
                    if (child is SplashScreenView) {
                        child.visibility = View.INVISIBLE
                        decor.viewTreeObserver.removeOnPreDrawListener(this)
                    }
                }
                return true
            }
        }
        decor.viewTreeObserver.addOnPreDrawListener(hide)
        // A start without a splash (e.g. a recreation) never gets the copy
        lifecycleScope.launch {
            firstFrameDrawn.await()
            delay(SPLASH_HANDOVER_MS)
            if (decor.viewTreeObserver.isAlive) decor.viewTreeObserver.removeOnPreDrawListener(hide)
        }
    }

    /** The next launch's system splash takes this theme's page colour; the system keeps it, so it's set only on change. */
    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun persistSplashTheme() {
        lifecycleScope.launch {
            firstFrameDrawn.await()
            val prefs = getSharedPreferences(SPLASH_PREFS, MODE_PRIVATE)
            userData.currentSettings.filterNotNull()
                .map { SplashThemes.styleFor(it.accentTheme, ColorSchemePreference.from(it.colorScheme)) }
                .distinctUntilChanged()
                .collect { style ->
                    val name = if (style == SplashThemes.MANIFEST) "" else resources.getResourceEntryName(style)
                    if (prefs.getString(KEY_SPLASH_THEME, null) != name) {
                        splashScreen.setSplashScreenTheme(style)
                        prefs.edit().putString(KEY_SPLASH_THEME, name).apply()
                    }
                }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        linkInFlight?.let { outState.putParcelable(KEY_LINK, it) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleLink(intent)
    }

    /**
     * Links and shortcuts (RN useDeepLinking): a better-rail.co.il routes link opens its route list (and its trip's
     * details when it names one), a widget tap or a favorite's shortcut opens that route's list at "now", and the live
     * ride's link opens the ride.
     */
    private fun handleLink(intent: Intent?, restored: Boolean = false): Job? {
        // Recents relaunches with the original intent; the link was handled back then
        if (intent == null || (!restored && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0)) return null
        val url = intent.takeIf { it.action == Intent.ACTION_VIEW }?.dataString
        // Extras only for shortcut actions, and read defensively: another app can send this exported activity anything
        val shortcut = if (intent.action == AppLinks.SHORTCUT_ACTION || intent.action == AppLinks.LEGACY_SHORTCUT_ACTION) {
            runCatching {
                val legacy = IntentCompat.getParcelableExtra(intent, AppLinks.LEGACY_SHORTCUT_EXTRA, PersistableBundle::class.java)?.getString("data")
                AppLinks.shortcut(intent.action, intent.getStringExtra(AppLinks.EXTRA_ORIGIN_ID), intent.getStringExtra(AppLinks.EXTRA_DESTINATION_ID), legacy)
            }.getOrNull()
        } else {
            null
        }
        val link = shortcut ?: url?.let(AppLinks::parse)
        val website = url?.takeIf(WebLinks::isWebsiteUrl)
        if (link == null && website == null) return null
        // Consumed once: a recreated activity sees a plain launch, and gets the link from its saved state until it's opened
        linkInFlight = Intent(intent)
        setIntent(Intent(intent).setAction(Intent.ACTION_MAIN).setData(null).replaceExtras(Bundle()))
        // Set before the activity resumes: the planner on screen doesn't prefetch the plan this link replaces
        userData.linkInProgress.value = true
        val taken = ResetMarkers.generation(this)
        return lifecycleScope.launch {
            (application as BetterRailApplication).awaitReady()
            val before = pendingNavigation.value
            when {
                // "Delete all data" ran since the link arrived: it mustn't plan its route again
                !ResetMarkers.mayWrite(this@MainActivity, taken) -> Unit
                website != null -> openWebsiteLink(website)
                link is AppLink.WidgetRoute -> {
                    Analytics.track("deep_link_widget", link.family?.let { mapOf("family" to it) } ?: emptyMap())
                    openRoute(link.originId, link.destinationId)
                }
                link is AppLink.ShortcutRoute -> {
                    // RN set the planner's date to now as well
                    if (openRoute(link.originId, link.destinationId)) userData.planTime.value = IsraelTime.now() to DateType.Departure
                }
                link is AppLink.LiveRide -> {
                    Analytics.track("deep_link_live_activity")
                    // A notification action may have started or stopped the ride since the app last looked
                    rides.get().reloadFromPrefs()
                    val route = rides.get().value.route
                    if (route != null) pendingNavigation.value = PendingNavigation.ActiveRide(
                        ActiveRideKey(
                            RouteDetailsKey(
                                originId = route.trains.first().originStationId.toString(),
                                destinationId = route.trains.last().destinationStationId.toString(),
                                departureTime = route.departureTime.toString(),
                                trainNumbers = route.trainNumbers,
                                viaStationId = route.viaStationId,
                            ),
                        ),
                    )
                }
            }
            if (pendingNavigation.value != null && pendingNavigation.value !== before) {
                linkNavigated = true
            } else {
                linkInFlight = null
                userData.linkInProgress.value = false
            }
        }
    }

    /** That route's list at "now", over what a previous link opened. False when a station is unknown. */
    private suspend fun openRoute(originId: String, destinationId: String): Boolean {
        if (stations[originId] == null || stations[destinationId] == null) return false
        userData.setRoute(originId, destinationId)
        pendingNavigation.value = PendingNavigation.RouteList(
            RouteListKey(originId, destinationId, IsraelTime.now().toString(), DateType.Departure.value, deepLink = true, linkId = System.nanoTime()),
        )
        return true
    }

    private suspend fun openWebsiteLink(url: String) {
        val route = WebLinks.parseRouteUrl(url, IsraelTime.now())
        Analytics.track("deep_link_website", mapOf("page" to if (route != null) "routes" else "other"))
        if (route == null) return
        if (stations[route.originId] == null || stations[route.destinationId] == null || route.originId == route.destinationId) return
        userData.setRoute(route.originId, route.destinationId)
        // The website searches by departure time only
        pendingNavigation.value = PendingNavigation.RouteList(
            RouteListKey(
                route.originId,
                route.destinationId,
                route.time.toString(),
                DateType.Departure.value,
                trip = route.trip,
                viaStationId = route.viaStationId?.takeIf { stations[it] != null },
                deepLink = true,
                linkId = System.nanoTime(),
            ),
        )
        // RN sets the planner's date and departure mode from the link too
        userData.planTime.value = route.time to DateType.Departure
    }

    override fun onDestroy() {
        super.onDestroy()
        // A link this screen didn't get to open is reopened from the saved state; nothing stays on hold meanwhile
        userData.linkInProgress.value = false
        (application as BetterRailApplication).onMainScreenDestroyed()
    }

    override fun onResume() {
        super.onResume()
        (application as BetterRailApplication).onAppResumed()
    }

    /**
     * A tapped station alert opens the station's card over the Service Status screen (RN openStationAlert); a Delay
     * Notification, the trains from the boarding station to the destination, now (RN openDelayGuard).
     */
    private suspend fun openAlert(target: AlertTarget) {
        val taken = ResetMarkers.generation(this)
        (application as BetterRailApplication).awaitReady()
        if (!ResetMarkers.mayWrite(this, taken)) return
        when (target) {
            is AlertTarget.Station -> {
                if (stations[target.stationId] == null) return
                Analytics.track("station_alert_opened", mapOf("stationId" to target.stationId))
                pendingNavigation.value = PendingNavigation.Station(StationKey(target.stationId))
            }
            is AlertTarget.DelayGuard -> {
                val origin = target.originStationId
                val destination = target.destinationStationId
                if (stations[origin] == null || stations[destination] == null) return
                Analytics.track("delay_guard_opened", mapOf("trainNumber" to target.trainNumber))
                userData.setRoute(origin, destination)
                val now = IsraelTime.now()
                userData.planTime.value = now to DateType.Departure
                pendingNavigation.value = PendingNavigation.RouteList(RouteListKey(origin, destination, now.toString(), DateType.Departure.value))
            }
        }
    }

    /** The route list at the reminder's departure, with its stations planned (RN openRecurringRideReminder). */
    private suspend fun openReminder(reminder: RecurringRideReminder) {
        val taken = ResetMarkers.generation(this)
        (application as BetterRailApplication).awaitReady()
        if (!ResetMarkers.mayWrite(this, taken)) return
        // A reminder for a ride paused or removed since it was posted opens nothing
        if (!recurring.runsOn(reminder.recurringRideId, reminder.departureTime())) return
        val origin = reminder.originId.toString()
        val destination = reminder.destinationId.toString()
        if (stations[origin] == null || stations[destination] == null) return
        Analytics.track("recurring_ride_reminder_opened")
        userData.setRoute(origin, destination)
        pendingNavigation.value = PendingNavigation.RouteList(RouteListKey(origin, destination, reminder.departureTime().toString(), DateType.Departure.value))
    }
}
