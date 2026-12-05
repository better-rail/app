package com.betterrail.ui

import android.app.LocaleManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.LocaleList
import android.text.format.DateFormat
import androidx.appcompat.app.AppCompatDelegate
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.core.os.LocaleListCompat
import com.betterrail.data.stations.AppLanguage

/** The app language from the current configuration, which follows the per-app locale. */
@Composable
@ReadOnlyComposable
fun currentLanguage(): AppLanguage = AppLanguage.fromLocale(LocalConfiguration.current.locales[0].language)

/**
 * AM/PM only for an English app on an English device set to a 12-hour clock (RN `resolveUse12HourClock`);
 * route cards, the hour index and its bubble all use this one rule.
 */
@Composable
@ReadOnlyComposable
fun use12HourClock(): Boolean {
    val deviceLanguage = android.content.res.Resources.getSystem().configuration.locales[0].language
    return currentLanguage() == AppLanguage.English && deviceLanguage == "en" && !DateFormat.is24HourFormat(LocalContext.current)
}

object AppLocale {
    /**
     * Sets the per-app locale before any activity exists. AppCompatDelegate needs a live activity on Android 13+,
     * so the platform LocaleManager is used there; older versions pick up AppCompat's stored request on first launch.
     */
    fun setFromApplication(context: Context, code: String) {
        remember(context, code)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val manager = context.getSystemService(LocaleManager::class.java)
            if (manager.applicationLocales.isEmpty) manager.applicationLocales = LocaleList.forLanguageTags(code)
        } else if (AppCompatDelegate.getApplicationLocales().isEmpty) {
            AppCompatDelegate.setApplicationLocales(LocaleListCompat.forLanguageTags(code))
        }
    }

    /**
     * AppCompat's one-time copy of its stored locale to the platform (Android 13+, first AppCompat activity after
     * install) reads the platform locale as empty when no activity is alive yet, then writes its own empty record over
     * it: an upgrade lost the language the RN data set. Done here instead, from the app's own record, before any
     * activity exists; marking it done makes AppCompat skip it. Call from Application.onCreate.
     */
    fun claimFrameworkSync(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val holder = ComponentName(context, APPCOMPAT_LOCALES_HOLDER)
        val packages = context.packageManager
        if (packages.getComponentEnabledSetting(holder) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) return
        val manager = context.getSystemService(LocaleManager::class.java)
        if (manager.applicationLocales.isEmpty) {
            // What AppCompat would have copied: the language chosen on Android 12 or below
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
                ?.let { manager.applicationLocales = LocaleList.forLanguageTags(it) }
        }
        packages.setComponentEnabledSetting(holder, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
    }

    /**
     * The first launch sets the locale from the RN data moments before the activity starts, before the process
     * configuration catches up; this hands that activity the requested locale.
     */
    fun withAppLocale(base: Context): Context {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return base
        val wanted = base.getSystemService(LocaleManager::class.java)?.applicationLocales ?: return base
        if (wanted.isEmpty) return base
        val current = base.resources.configuration.locales[0]
        if (AppLanguage.fromLocale(current.language) == AppLanguage.fromLocale(wanted[0].language)) return base
        val config = Configuration(base.resources.configuration).apply { setLocales(wanted) }
        return base.createConfigurationContext(config)
    }

    /** Applies the per-app locale; AppCompat recreates the activity, so no restart is needed. */
    fun set(context: Context, language: AppLanguage) {
        remember(context, language.code)
        AppCompatDelegate.setApplicationLocales(LocaleListCompat.forLanguageTags(language.code))
    }

    /**
     * The rider's language outside an activity (a push, a receiver, a worker). Android 13+ keeps it for the app;
     * below, AppCompat only applies it to activities, so the choice is also kept here.
     */
    fun chosen(context: Context): AppLanguage? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.getSystemService(LocaleManager::class.java)?.applicationLocales?.takeUnless { it.isEmpty }?.let { return AppLanguage.fromLocale(it[0].language) }
        }
        AppCompatDelegate.getApplicationLocales()[0]?.let { return AppLanguage.fromLocale(it.language) }
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)?.let(AppLanguage::fromCode)
    }

    private fun remember(context: Context, code: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, code).apply()
    }

    private const val PREFS = "app_language"
    private const val KEY = "language"
    private const val APPCOMPAT_LOCALES_HOLDER = "androidx.appcompat.app.AppLocalesMetadataHolderService"
}
