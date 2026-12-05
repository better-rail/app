package com.betterrail

import android.content.Context
import android.content.Intent
import com.betterrail.data.links.WebLinks
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.telemetry.FeatureFlags
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.settings.ForceUpdateScreen
import android.os.Bundle
import android.view.Choreographer
import androidx.compose.runtime.mutableStateOf
import com.betterrail.data.push.RecurringRideReminder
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
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.stations.StationsRepository
import com.betterrail.ui.BetterRailApp
import com.betterrail.ui.components.LocalShowThemeBackground
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.ColorSchemePreference
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject

private const val KEY_LINK = "linkInFlight"

// AppCompatActivity so AppCompatDelegate's per-app language also applies on Android 12 and below
@AndroidEntryPoint
class MainActivity : AppCompatActivity() {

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
        installSplashScreen().setKeepOnScreenCondition { !startup.isCompleted || !settingsLoaded }
        enableEdgeToEdge(navigationBarStyle = SystemBarStyle.auto(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT))
        super.onCreate(savedInstanceState)
        lifecycleScope.launch {
            ReminderActivity.pending.collect { reminder ->
                if (reminder != null) {
                    ReminderActivity.pending.value = null
                    openReminder(reminder)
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
            val started by produceState(startup.isCompleted) { startup.await(); value = true }
            if (!started) return@setContent
            val current = settings ?: AppSettings()
            SideEffect {
                if (!settingsLoaded) {
                    PerfTrace.endAsync("BR:Main.firstCompose", setContentTrace)
                    // Once this frame is drawn, the startup's background work may run
                    window.decorView.post { Choreographer.getInstance().postFrameCallback { app.onFirstFrameDrawn() } }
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
        if (BuildConfig.DEBUG) window.decorView.post { DebugAccessibility.forceSemanticsEvents(window.decorView) }
        if (savedInstanceState == null) {
            handleLink(intent)
        } else {
            androidx.core.os.BundleCompat.getParcelable(savedInstanceState, KEY_LINK, Intent::class.java)?.let { handleLink(it, restored = true) }
        }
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
    private fun handleLink(intent: Intent?, restored: Boolean = false) {
        // Recents relaunches with the original intent; the link was handled back then
        if (intent == null || (!restored && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0)) return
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
        if (link == null && website == null) return
        // Consumed once: a recreated activity sees a plain launch, and gets the link from its saved state until it's opened
        linkInFlight = Intent(intent)
        setIntent(Intent(intent).setAction(Intent.ACTION_MAIN).setData(null).replaceExtras(Bundle()))
        // Set before the activity resumes: the planner on screen doesn't prefetch the plan this link replaces
        userData.linkInProgress.value = true
        lifecycleScope.launch {
            (application as BetterRailApplication).awaitReady()
            val before = pendingNavigation.value
            when {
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

    /** The route list at the reminder's departure, with its stations planned (RN openRecurringRideReminder). */
    private suspend fun openReminder(reminder: RecurringRideReminder) {
        (application as BetterRailApplication).awaitReady()
        val origin = reminder.originId.toString()
        val destination = reminder.destinationId.toString()
        if (stations[origin] == null || stations[destination] == null) return
        Analytics.track("recurring_ride_reminder_opened")
        userData.setRoute(origin, destination)
        pendingNavigation.value = PendingNavigation.RouteList(RouteListKey(origin, destination, reminder.departureTime().toString(), DateType.Departure.value))
    }
}
