package com.betterrail

import android.content.Context
import android.content.Intent
import com.betterrail.data.links.WebLinks
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.telemetry.FeatureFlags
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.settings.ForceUpdateScreen
import android.os.Bundle
import androidx.compose.runtime.mutableStateOf
import com.betterrail.data.push.RecurringRideReminder
import com.betterrail.data.push.departureTime
import com.betterrail.data.routes.DateType
import com.betterrail.ui.navigation.RouteListKey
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
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.stations.StationsRepository
import com.betterrail.ui.BetterRailApp
import com.betterrail.ui.components.LocalShowThemeBackground
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.ColorSchemePreference
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject

// AppCompatActivity so AppCompatDelegate's per-app language also applies on Android 12 and below
@AndroidEntryPoint
class MainActivity : AppCompatActivity() {

    @Inject lateinit var userData: UserDataRepository
    @Inject lateinit var stations: StationsRepository

    /** The route list a tapped recurring ride reminder opens */
    private val openRouteList = mutableStateOf<RouteListKey?>(null)

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(AppLocale.withAppLocale(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val startup = (application as BetterRailApplication).ready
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
        setContent {
            val settings by userData.settings.collectAsStateWithLifecycle(initialValue = null)
            val started by produceState(startup.isCompleted) { startup.await(); value = true }
            val current = settings?.takeIf { started } ?: return@setContent
            SideEffect { settingsLoaded = true }
            BetterRailTheme(
                themeId = current.accentTheme,
                colorSchemePreference = ColorSchemePreference.from(current.colorScheme),
            ) {
                val haptics = if (Feedback.quiet) Feedback.silentHaptics else LocalHapticFeedback.current
                CompositionLocalProvider(LocalShowThemeBackground provides current.showThemeBackground, LocalHapticFeedback provides haptics) {
                    val flags by FeatureFlags.state.collectAsStateWithLifecycle()
                    Box(Modifier.fillMaxSize().background(BetterRailTheme.colors.background)) {
                        if (FeatureFlags.isUpdateRequired(flags, BuildConfig.VERSION_NAME)) ForceUpdateScreen() else BetterRailApp(stations, openRouteList)
                    }
                }
            }
        }
        if (BuildConfig.DEBUG) window.decorView.post { DebugAccessibility.forceSemanticsEvents(window.decorView) }
        if (savedInstanceState == null) handleLink(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleLink(intent)
    }

    /** A better-rail.co.il routes link opens its route list, and its trip's details when it names one (RN deepLinkWebsiteURL). */
    private fun handleLink(intent: Intent?) {
        // Recents relaunches with the original intent; the link was handled back then
        if (intent == null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val url = intent.takeIf { it.action == Intent.ACTION_VIEW }?.dataString ?: return
        if (!WebLinks.isWebsiteUrl(url)) return
        // Consumed once: a recreated activity sees a plain launch
        setIntent(Intent(intent).setAction(Intent.ACTION_MAIN).setData(null))
        lifecycleScope.launch {
            (application as BetterRailApplication).awaitReady()
            val route = WebLinks.parseRouteUrl(url, IsraelTime.now())
            Analytics.track("deep_link_website", mapOf("page" to if (route != null) "routes" else "other"))
            if (route == null) return@launch
            if (stations[route.originId] == null || stations[route.destinationId] == null || route.originId == route.destinationId) return@launch
            userData.setRoute(route.originId, route.destinationId)
            // The website searches by departure time only
            openRouteList.value = RouteListKey(
                route.originId,
                route.destinationId,
                route.time.toString(),
                DateType.Departure.value,
                trip = route.trip,
                viaStationId = route.viaStationId?.takeIf { stations[it] != null },
                deepLink = true,
                linkId = System.nanoTime(),
            )
            // RN sets the planner's date and departure mode from the link too
            userData.planTime.value = route.time to DateType.Departure
        }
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
        openRouteList.value = RouteListKey(origin, destination, reminder.departureTime().toString(), DateType.Departure.value)
    }
}
