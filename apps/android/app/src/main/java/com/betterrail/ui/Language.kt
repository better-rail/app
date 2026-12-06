package com.betterrail.ui

import android.app.LocaleManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Handler
import android.os.LocaleList
import android.os.Looper
import android.text.format.DateFormat
import androidx.appcompat.app.AppCompatDelegate
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.core.os.LocaleListCompat
import com.betterrail.data.prefs.AppStores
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

/** Text in capitals as the app language writes them (the device's locale may case letters differently). */
@Composable
@ReadOnlyComposable
fun String.uppercaseInApp(): String = uppercase(java.util.Locale.forLanguageTag(currentLanguage().code))

object AppLocale {
    /**
     * The legacy import's language, before any activity exists; an earlier choice (the rider's, or the system's per-app
     * setting on Android 13+) stands. AppCompatDelegate needs the main thread and, below Android 13, only keeps a
     * request in memory until an activity stores it, so it's posted there and [restoreOnMainThread] repeats it.
     */
    fun setFromApplication(context: Context, code: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val manager = context.getSystemService(LocaleManager::class.java)
            if (!manager.applicationLocales.isEmpty) return
            remember(context, code)
            manager.applicationLocales = LocaleList.forLanguageTags(code)
            return
        }
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!importsLanguage(prefs.getString(KEY, null))) return
        prefs.edit().putString(KEY, code).commit()
        Handler(Looper.getMainLooper()).post { restoreOnMainThread(context) }
    }

    /** Below Android 13 the app's own record is the language: the import only fills it when nothing was chosen. */
    internal fun importsLanguage(remembered: String?): Boolean = remembered == null

    /**
     * Android 12 and below: hands AppCompat the app's language each process start (call from Application.onCreate),
     * so a language a background start imported reaches the first activity, which then stores it.
     */
    fun restoreOnMainThread(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) return
        val code = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null) ?: return
        if (AppCompatDelegate.getApplicationLocales().isEmpty) AppCompatDelegate.setApplicationLocales(LocaleListCompat.forLanguageTags(code))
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
        // The rider's own choice: a retried legacy import must not replace it
        AppStores.get(context).ledger.markEdited("language")
        AppCompatDelegate.setApplicationLocales(LocaleListCompat.forLanguageTags(language.code))
    }

    /**
     * The rider's language outside an activity (a push, a receiver, a worker). Android 13+ keeps it for the app;
     * below, AppCompat only applies it to activities, so the choice is also kept here.
     */
    fun chosen(context: Context): AppLanguage? {
        val framework = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) context.getSystemService(LocaleManager::class.java) else null
        val code = chosenLanguageCode(
            frameworkKeepsLocale = framework != null,
            framework = framework?.applicationLocales?.takeUnless { it.isEmpty }?.get(0)?.language,
            appCompat = { AppCompatDelegate.getApplicationLocales()[0]?.language },
            remembered = { context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null) },
        ) ?: return null
        return AppLanguage.fromLocale(code)
    }

    /**
     * Android 13+ keeps the per-app locale itself, so its answer is final there: none means the rider picked the
     * system language, even when an older choice is still remembered here.
     */
    internal fun chosenLanguageCode(frameworkKeepsLocale: Boolean, framework: String?, appCompat: () -> String?, remembered: () -> String?): String? =
        if (frameworkKeepsLocale) framework else appCompat() ?: remembered()

    private fun remember(context: Context, code: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, code).apply()
    }

    private const val PREFS = "app_language"
    private const val KEY = "language"
    private const val APPCOMPAT_LOCALES_HOLDER = "androidx.appcompat.app.AppLocalesMetadataHolderService"
}
