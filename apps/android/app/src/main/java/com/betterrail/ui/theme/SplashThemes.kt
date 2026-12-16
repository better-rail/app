package com.betterrail.ui.theme

import androidx.annotation.StyleRes
import com.betterrail.R

/**
 * The system splash style that Android 13+ remembers for the next launch (`setSplashScreenTheme`). The remembered
 * style is every screen's splash, the dark alarm screen's too, so only a forced dark scheme gets one (that theme's
 * dark page colour); everything else uses the manifest's, the classic page colour following the system.
 */
object SplashThemes {
    /** The manifest's splash */
    const val MANIFEST = 0

    @StyleRes
    fun styleFor(themeId: String?, scheme: ColorSchemePreference): Int {
        if (scheme != ColorSchemePreference.Dark) return MANIFEST
        return when (AccentThemes.resolve(themeId)) {
            "telAviv" -> R.style.Theme_BetterRail_Starting_TelAviv_Dark
            "jerusalem" -> R.style.Theme_BetterRail_Starting_Jerusalem_Dark
            "haifa" -> R.style.Theme_BetterRail_Starting_Haifa_Dark
            else -> R.style.Theme_BetterRail_Starting_Dark
        }
    }
}
