package com.betterrail.data.telemetry

import android.content.Context
import android.content.res.Configuration
import com.betterrail.data.prefs.AppSettings
import com.betterrail.data.ride.AppLanguages
import com.betterrail.data.stations.AppLanguage

/** The person properties the RN app sets at launch (root layout, i18n, theme, setup-root-store). */
object AnalyticsProperties {
    fun sendLaunchProperties(context: Context, settings: AppSettings) {
        val config = context.resources.configuration
        Analytics.setUserProperty("user_locale", AppLanguages.current(context).code)
        Analytics.setUserProperty("device_locale", AppLanguage.fromLocale(android.content.res.Resources.getSystem().configuration.locales[0].language).code)
        Analytics.setUserProperty("rail_api", "server")
        Analytics.setUserProperty("font_scale", jsNumber(config.fontScale))
        syncAppearance(context, settings)
        syncWidgets(context)
    }

    /** RN trackInstalledWidgets: whether any widget is placed, and which kinds ("false" too, so removed ones clear). */
    fun syncWidgets(context: Context) {
        val installed = runCatching { com.betterrail.widget.WidgetPinning.installedFamilies(context) }.getOrNull() ?: return
        val properties = mutableMapOf("widget_installed" to (installed.isNotEmpty()).toString())
        com.betterrail.widget.WidgetFamily.entries.forEach { properties[it.analyticsProperty] = (it in installed).toString() }
        Analytics.syncUserProperties(properties)
    }

    /** RN applyColorScheme / applyTheme: the scheme in use and the rider's preference, and the accent theme. */
    fun syncAppearance(context: Context, settings: AppSettings) {
        Analytics.syncUserProperties(
            mapOf(
                "color_scheme" to if (settings.colorScheme == "automatic") systemScheme(context) else settings.colorScheme,
                "color_scheme_preference" to settings.colorScheme,
                "accent_theme" to settings.accentTheme,
            ),
        )
    }

    fun systemScheme(context: Context): String =
        if (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES) "dark" else "light"

    /** A float as JavaScript prints it: "1" rather than "1.0". */
    private fun jsNumber(value: Float): String = if (value == value.toLong().toFloat()) value.toLong().toString() else value.toString()
}
