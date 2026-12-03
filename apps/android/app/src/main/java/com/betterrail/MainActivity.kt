package com.betterrail

import android.content.Context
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
                    Box(Modifier.fillMaxSize().background(BetterRailTheme.colors.background)) {
                        BetterRailApp(stations, openRouteList)
                    }
                }
            }
        }
        if (BuildConfig.DEBUG) window.decorView.post { DebugAccessibility.forceSemanticsEvents(window.decorView) }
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
        userData.setRoute(origin, destination)
        openRouteList.value = RouteListKey(origin, destination, reminder.departureTime().toString(), DateType.Departure.value)
    }
}
