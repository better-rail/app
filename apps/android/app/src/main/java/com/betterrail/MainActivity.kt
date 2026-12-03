package com.betterrail

import android.content.Context
import android.os.Bundle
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

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(AppLocale.withAppLocale(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val startup = (application as BetterRailApplication).ready
        var settingsLoaded = false
        installSplashScreen().setKeepOnScreenCondition { !startup.isCompleted || !settingsLoaded }
        enableEdgeToEdge(navigationBarStyle = SystemBarStyle.auto(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT))
        super.onCreate(savedInstanceState)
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
                        BetterRailApp(stations)
                    }
                }
            }
        }
        if (BuildConfig.DEBUG) window.decorView.post { DebugAccessibility.forceSemanticsEvents(window.decorView) }
    }
}
