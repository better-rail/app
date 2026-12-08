package com.betterrail.data.ride

import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import android.text.format.DateFormat
import com.betterrail.ui.AppLocale
import com.betterrail.R
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.DateFormatting

/** The app language outside an activity: a push or a receiver has no activity carrying the per-app locale. */
object AppLanguages {
    fun current(context: Context): AppLanguage =
        AppLocale.chosen(context) ?: AppLanguage.fromLocale(context.resources.configuration.locales[0].language)

    /** A context whose resources are in the app language. */
    fun localized(context: Context): Context {
        val language = current(context)
        if (AppLanguage.fromLocale(context.resources.configuration.locales[0].language) == language) return context
        val config = Configuration(context.resources.configuration).apply { setLocale(java.util.Locale.forLanguageTag(language.code)) }
        return context.createConfigurationContext(config)
    }

    /** RN `resolveUse12HourClock`: AM/PM only in English on an English device set to a 12-hour clock. */
    fun use12HourClock(context: Context): Boolean =
        current(context) == AppLanguage.English && Resources.getSystem().configuration.locales[0].language == "en" && !DateFormat.is24HourFormat(context)
}

/** The live ride notification's texts from the app's string resources. */
class AndroidLiveRideTexts(private val context: Context, private val stations: StationsRepository) : LiveRideTexts {
    // Read per use: the language can change while the process lives
    private val localized get() = AppLanguages.localized(context)
    private val language get() = AppLanguages.current(context)
    private val twelveHour get() = AppLanguages.use12HourClock(context)

    override fun text(key: String, vararg args: Any): String {
        val id = KEYS[key] ?: error("No string for $key")
        return localized.getString(id, *args.map { it.toString() }.toTypedArray())
    }

    override fun stationName(id: Int): String = stations[id.toString()]?.name(language).orEmpty()

    override fun formatTime(epochMs: Long): String = DateFormatting.time(epochToIsrael(epochMs), twelveHour)

    private companion object {
        val KEYS = mapOf(
            "plan.rideTo" to R.string.plan_rideTo,
            "routes.delayTime" to R.string.routes_delayTime,
            "ride.connectionIssues" to R.string.ride_connectionIssues,
            "ride.arrivingAt" to R.string.ride_arrivingAt,
            "ride.arrived" to R.string.ride_arrived,
            "ride.greeting" to R.string.ride_greeting,
            "ride.trainInfo" to R.string.ride_trainInfo,
            "ride.departsNow" to R.string.ride_departsNow,
            "ride.departsIn" to R.string.ride_departsIn,
            "ride.departsInHours" to R.string.ride_departsInHours,
            "ride.departsInHoursAndMinutes" to R.string.ride_departsInHoursAndMinutes,
            "ride.arrivingIn" to R.string.ride_arrivingIn,
            "ride.arrivingInHours" to R.string.ride_arrivingInHours,
            "ride.arrivingInHoursAndMinutes" to R.string.ride_arrivingInHoursAndMinutes,
            "ride.hoursOne" to R.string.ride_hoursOne,
            "ride.hoursTwo" to R.string.ride_hoursTwo,
            "ride.hoursCount" to R.string.ride_hoursCount,
            "ride.getOff" to R.string.ride_getOff,
            "ride.getOffNextStop" to R.string.ride_getOffNextStop,
            "ride.getOffInStops" to R.string.ride_getOffInStops,
            "ride.chipNoSignal" to R.string.ride_chipNoSignal,
            "ride.chipInHoursAndMinutes" to R.string.ride_chipInHoursAndMinutes,
            "ride.chipInHours" to R.string.ride_chipInHours,
            "ride.chipInMinutes" to R.string.ride_chipInMinutes,
            "ride.chipNow" to R.string.ride_chipNow,
            "ride.chipDelay" to R.string.ride_chipDelay,
            "ride.chipOnTime" to R.string.ride_chipOnTime,
            "ride.stopRide" to R.string.ride_stopRide,
        )
    }
}
