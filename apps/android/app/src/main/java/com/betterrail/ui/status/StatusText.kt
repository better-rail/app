package com.betterrail.ui.status

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import com.betterrail.R
import com.betterrail.data.ride.AppLanguages
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.AffectedTrain
import com.betterrail.data.status.AffectedTrainStatus
import com.betterrail.data.status.DayType
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.DisruptionKind
import com.betterrail.data.status.LineStatus
import com.betterrail.data.status.LineStop
import com.betterrail.data.status.LocalizedText
import com.betterrail.data.status.MINOR_DELAY_MINUTES
import com.betterrail.data.status.OpenState
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.StationStatusKind
import com.betterrail.data.status.TransportMode
import com.betterrail.data.status.TravelAlternative
import com.betterrail.data.status.parseNaiveTime
import com.betterrail.ui.currentLanguage
import java.time.DayOfWeek
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale

/** The status screens' words (RN screens/service-status/service-status-text.ts), in the app language. */
class StatusTexts(private val context: Context, private val stations: StationsRepository, private val rail: RailLines, val language: AppLanguage) {
    private val locale: Locale = Locale.forLanguageTag(language.code)

    fun string(id: Int, vararg args: Any): String = context.getString(id, *args)

    /** The station's name in the app language, or the id for a station the app doesn't know. */
    fun stationName(id: String): String = stations[id]?.name(language) ?: id

    /** The line's name in the app language, falling back to what the server sent. */
    fun lineName(status: LineStatus): String =
        rail.line(status.lineId)?.name?.forLanguage(language) ?: if (language == AppLanguage.Hebrew) status.line.name.he else status.line.name.en

    fun lineName(lineId: String): String? = rail.line(lineId)?.name?.forLanguage(language)

    fun levelLabel(level: ServiceStatusLevel): String = string(
        when (level) {
            ServiceStatusLevel.GoodService -> R.string.serviceStatus_levels_goodService
            ServiceStatusLevel.MinorDelays -> R.string.serviceStatus_levels_minorDelays
            ServiceStatusLevel.SevereDelays -> R.string.serviceStatus_levels_severeDelays
            ServiceStatusLevel.PartSuspended -> R.string.serviceStatus_levels_partSuspended
            ServiceStatusLevel.Suspended -> R.string.serviceStatus_levels_suspended
            ServiceStatusLevel.NoService -> R.string.serviceStatus_levels_noService
            ServiceStatusLevel.Unknown -> R.string.serviceStatus_levels_unknown
        },
    )

    fun levelDescription(level: ServiceStatusLevel): String = string(
        when (level) {
            ServiceStatusLevel.GoodService -> R.string.serviceStatus_levelDescriptions_goodService
            ServiceStatusLevel.MinorDelays -> R.string.serviceStatus_levelDescriptions_minorDelays
            ServiceStatusLevel.SevereDelays -> R.string.serviceStatus_levelDescriptions_severeDelays
            ServiceStatusLevel.PartSuspended -> R.string.serviceStatus_levelDescriptions_partSuspended
            ServiceStatusLevel.Suspended -> R.string.serviceStatus_levelDescriptions_suspended
            ServiceStatusLevel.NoService -> R.string.serviceStatus_levelDescriptions_noService
            ServiceStatusLevel.Unknown -> R.string.serviceStatus_levelDescriptions_unknown
        },
    )

    /**
     * What is wrong on the line in words, worst first ("Part suspended, Minor delays"), or its level alone. Cancelled
     * trains go by that name: the server has no level for them, and files a lone one under severe delays.
     */
    fun lineLevels(status: LineStatus): String {
        val labels = status.headlineDisruptions.map {
            if (it.kind == DisruptionKind.Cancellations || it.partlyCancelled) disruptionTitle(it) else levelLabel(it.level)
        }
        return labels.distinct().ifEmpty { listOf(levelLabel(status.level)) }.joinToString(", ")
    }

    fun disruptionTitle(disruption: Disruption): String = string(
        if (disruption.partlyCancelled) R.string.serviceStatus_partlyCancelled_title else when (disruption.kind) {
            DisruptionKind.Delays -> R.string.serviceStatus_disruptions_delays
            DisruptionKind.Cancellations -> R.string.serviceStatus_disruptions_cancellations
            DisruptionKind.SkippedStops -> R.string.serviceStatus_disruptions_skippedStops
            DisruptionKind.Curtailment -> R.string.serviceStatus_disruptions_curtailment
            DisruptionKind.Suspension -> R.string.serviceStatus_disruptions_suspension
            DisruptionKind.ExtraTrains -> R.string.serviceStatus_disruptions_extraTrains
        },
    )

    /** One sentence on what the disruption means for the line, when there is a stretch to name. */
    fun disruptionSummary(disruption: Disruption): String? {
        // A partly cancelled train tells of itself: other trains still call at the stations it leaves out
        if (disruption.partlyCancelled) return null
        val section = disruption.section ?: return null
        val from = stationName(section.fromStationId)
        val to = stationName(section.toStationId)
        return when (disruption.kind) {
            DisruptionKind.SkippedStops -> string(R.string.serviceStatus_notStoppingAt, section.stationIds.joinToString(", ", transform = ::stationName))
            DisruptionKind.Suspension, DisruptionKind.Curtailment, DisruptionKind.Cancellations -> string(R.string.serviceStatus_noServiceBetween, from, to)
            DisruptionKind.Delays, DisruptionKind.ExtraTrains -> string(R.string.serviceStatus_affectedStretch, from, to)
        }
    }

    /** The one-line consequence for a train: late by, cancelled, terminates early, skips stops. */
    fun trainConsequence(train: AffectedTrain): String = when (train.status) {
        AffectedTrainStatus.Cancelled -> string(R.string.serviceStatus_cancelled)
        AffectedTrainStatus.Curtailed -> string(R.string.serviceStatus_terminatesAt, stationName(train.actualDestinationStationId ?: train.destinationStationId))
        AffectedTrainStatus.SkippingStops -> string(R.string.serviceStatus_skipsStations, train.skippedStationIds.orEmpty().joinToString(", ", transform = ::stationName))
        AffectedTrainStatus.Added -> string(R.string.serviceStatus_addedTrain, clockTime(train.departureTime))
        AffectedTrainStatus.Delayed -> string(R.string.serviceStatus_minutesLate, train.delayMinutes.toString())
    }

    /**
     * Everything there is to say of a train on its disruption's card, a line each. A partly cancelled train has when it
     * leaves, where it doesn't run, and the train that runs there instead; any other just its consequence.
     * Either says how late the train is, as it isn't listed again among the delays.
     */
    fun trainDetails(train: AffectedTrain, disruption: Disruption): List<String> {
        val isLateToo = (train.status == AffectedTrainStatus.Curtailed || train.status == AffectedTrainStatus.SkippingStops) &&
            train.delayMinutes >= MINOR_DELAY_MINUTES
        val late = if (isLateToo) string(R.string.serviceStatus_minutesLate, train.delayMinutes.toString()) else null
        if (!disruption.partlyCancelled) return listOfNotNull(trainConsequence(train), late)
        val departs = string(
            R.string.serviceStatus_partlyCancelled_departs,
            stationName(train.actualOriginStationId ?: train.originStationId),
            clockTime(train.actualDepartureTime ?: train.departureTime),
        )
        return listOfNotNull(
            listOfNotNull(departs, late).joinToString(" · "),
            train.notRunning?.let {
                string(R.string.serviceStatus_partlyCancelled_notRunning, stationName(it.fromStationId), stationName(it.toStationId))
            } ?: trainConsequence(train),
            train.replacement?.let {
                string(
                    R.string.serviceStatus_partlyCancelled_replacement,
                    it.trainNumber.toString(), stationName(it.originStationId), clockTime(it.departureTime),
                )
            },
        )
    }

    /** What a disruption means at a stop on the line's strip: the trains that miss it, or how the line runs there. */
    fun stopNote(stop: LineStop): String? =
        if (stop.missedBy.isEmpty()) stop.level?.let(::levelLabel)
        else string(R.string.serviceStatus_partlyCancelled_notStoppingHere, stop.missedBy.joinToString(", "))

    /** The app language, or English, or whatever there is. */
    fun localizedText(text: LocalizedText): String = localizedTextIn(text, language)

    fun modeLabel(mode: TransportMode): String = string(
        when (mode) {
            TransportMode.Shuttle -> R.string.serviceStatus_modes_shuttle
            TransportMode.Bus -> R.string.serviceStatus_modes_bus
            TransportMode.Train -> R.string.serviceStatus_modes_train
            TransportMode.LightRail -> R.string.serviceStatus_modes_lightRail
            TransportMode.Other -> R.string.serviceStatus_modes_other
        },
    )

    /** "Shuttle buses · free of charge": the kind of alternative, and whether it costs anything. */
    fun alternativeLabel(alternative: TravelAlternative): String {
        val mode = modeLabel(alternative.mode)
        return if (alternative.free) "$mode · ${string(R.string.serviceStatus_free)}" else mode
    }

    /** "Until Sun, 23 Aug 04:00" for an announced disruption with an end; nothing when open-ended. */
    fun disruptionUntil(disruption: Disruption): String? {
        val to = disruption.validity?.to?.let(::parseNaiveTime) ?: return null
        return string(R.string.serviceStatus_until, to.format(DateTimeFormatter.ofPattern("EEE, d MMM HH:mm", locale)))
    }

    /** A day of the week (1 = Sunday … 7 = Saturday), short, in the app language. */
    fun dayName(day: Int): String = DayOfWeek.of((day + 5) % 7 + 1).getDisplayName(TextStyle.SHORT, locale)

    /**
     * When an open state changes next: "until 22:30" while open, "opens 05:00" (today) or "opens Sun 05:00" while
     * closed; nothing when there is no time to name.
     */
    fun openStateDetail(state: OpenState, today: Int): String? = when (state) {
        is OpenState.Open -> state.until?.let { string(R.string.serviceStatus_station_until, it) }
        is OpenState.Closed -> state.opensAt?.let { (day, time) ->
            if (day == today) string(R.string.serviceStatus_station_opensAt, time) else string(R.string.serviceStatus_station_opensOn, dayName(day), time)
        }
        OpenState.Unknown -> null
    }

    fun dayTypeLabel(dayType: DayType): String = string(
        when (dayType) {
            DayType.Weekday -> R.string.serviceStatus_dayType_weekday
            DayType.Weekend -> R.string.serviceStatus_dayType_weekend
            DayType.Night -> R.string.serviceStatus_dayType_night
        },
    )

    fun stationKindLabel(kind: StationStatusKind): String = string(
        when (kind) {
            StationStatusKind.Good -> R.string.serviceStatus_station_kinds_good
            StationStatusKind.Delays -> R.string.serviceStatus_station_kinds_delays
            StationStatusKind.Cancellations -> R.string.serviceStatus_station_kinds_cancellations
            StationStatusKind.Planned -> R.string.serviceStatus_station_kinds_planned
            StationStatusKind.NoService -> R.string.serviceStatus_station_kinds_noService
            StationStatusKind.Closed -> R.string.serviceStatus_station_kinds_closed
            StationStatusKind.Unknown -> R.string.serviceStatus_station_kinds_unknown
        },
    )
}

/** "HH:mm" of a naive wall-clock ISO string from the timetable ("2026-09-10T08:30:00"). */
fun clockTime(naiveIso: String): String = parseNaiveTime(naiveIso)?.format(DateTimeFormatter.ofPattern("HH:mm")) ?: naiveIso.drop(11).take(5)

/** The language's text, or English, or whatever there is. */
fun localizedTextIn(text: LocalizedText, language: AppLanguage): String = when (language) {
    AppLanguage.Hebrew -> text.he
    AppLanguage.English -> text.en
    AppLanguage.Russian -> text.ru
    AppLanguage.Arabic -> text.ar
}.ifEmpty { text.en.ifEmpty { text.he.ifEmpty { text.ru.ifEmpty { text.ar } } } }

@Composable
fun rememberStatusTexts(stations: StationsRepository, rail: RailLines): StatusTexts {
    val context = LocalContext.current
    val language = currentLanguage()
    return remember(context, stations, rail, language) { StatusTexts(context, stations, rail, language) }
}

/** The texts outside composition (a notification, the planner's icon label), in the app language. */
fun statusTexts(context: Context, stations: StationsRepository, rail: RailLines) =
    StatusTexts(AppLanguages.localized(context), stations, rail, AppLanguages.current(context))
