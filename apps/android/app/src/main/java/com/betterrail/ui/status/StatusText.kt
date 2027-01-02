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
import com.betterrail.data.status.DayPart
import com.betterrail.data.status.DayType
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.DisruptionKind
import com.betterrail.data.status.DisruptionSection
import com.betterrail.data.status.LineStatus
import com.betterrail.data.status.LineStop
import com.betterrail.data.status.LineTrainEntry
import com.betterrail.data.status.LineTrains
import com.betterrail.data.status.LocalizedText
import com.betterrail.data.status.MINOR_DELAY_MINUTES
import com.betterrail.data.status.OpenState
import com.betterrail.data.status.RailLine
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.ServiceDates
import com.betterrail.data.status.ServiceMoment
import com.betterrail.data.status.ServiceStatusLevel
import com.betterrail.data.status.ServiceUpdate
import com.betterrail.data.status.StationEntrance
import com.betterrail.data.status.StationStatusKind
import com.betterrail.data.status.TrainKind
import com.betterrail.data.status.TransportMode
import com.betterrail.data.status.TravelAlternative
import com.betterrail.data.status.dates
import com.betterrail.data.status.parseNaiveTime
import com.betterrail.data.status.stationRows
import com.betterrail.data.status.stationRun
import com.betterrail.data.status.until
import com.betterrail.ui.currentLanguage
import java.time.DayOfWeek
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale

/** HaShalom's entrance over the footbridge from Azrieli Mall. */
internal const val AZRIELI_GATE_ID = 639L

/** HaMifrats Central's entrance from the second floor of Lev HaMifratz Mall. */
internal const val LEV_HAMIFRATZ_GATE_ID = 769L

internal fun StationEntrance.forDisplay(stationId: String, string: (Int) -> String): StationEntrance = when {
    stationId == "4600" && id == AZRIELI_GATE_ID -> copy(name = string(R.string.serviceStatus_station_azrieliEntrance))
    stationId == "1220" && id == LEV_HAMIFRATZ_GATE_ID -> copy(name = string(R.string.serviceStatus_station_levHaMifratzEntrance))
    else -> this
}

/** The status screens' words (RN screens/service-status/service-status-text.ts), in the app language. */
class StatusTexts(private val context: Context, private val stations: StationsRepository, private val rail: RailLines, val language: AppLanguage) {
    private val locale: Locale = Locale.forLanguageTag(language.code)

    fun string(id: Int, vararg args: Any): String = context.getString(id, *args)

    /** The station's name in the app language, or the id for a station the app doesn't know. */
    fun stationName(id: String): String = stations[id]?.name(language) ?: id

    /** The station's name for where there is little room: "Ashdod". */
    private fun shortStationName(id: String): String = stations[id]?.shortName(language) ?: stationName(id)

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

    /**
     * One sentence on what the disruption means for the line, when there is a stretch to name. With the [line] it is
     * on, a long row of skipped stations goes by its two ends.
     */
    fun disruptionSummary(disruption: Disruption, line: RailLine? = null): String? {
        // A partly cancelled train tells of itself: other trains still call at the stations it leaves out
        if (disruption.partlyCancelled) return null
        val section = disruption.section ?: return null
        val from = stationName(section.fromStationId)
        val to = stationName(section.toStationId)
        return when (disruption.kind) {
            DisruptionKind.SkippedStops -> line?.stationRun(section.stationIds)?.let { (first, last) ->
                string(R.string.serviceStatus_trainList_notStoppingBetween, section.stationIds.size.toString(), stationName(first), stationName(last))
            } ?: string(R.string.serviceStatus_notStoppingAt, section.stationIds.joinToString(", ", transform = ::stationName))
            DisruptionKind.Suspension, DisruptionKind.Curtailment, DisruptionKind.Cancellations -> string(R.string.serviceStatus_noServiceBetween, from, to)
            DisruptionKind.Delays, DisruptionKind.ExtraTrains -> string(R.string.serviceStatus_affectedStretch, from, to)
        }
    }

    /** "Between Ashdod and Ashkelon" for a disruption's stretch, or the station alone when both ends are the same. */
    fun disruptionStretch(section: DisruptionSection): String {
        val from = stationName(section.fromStationId)
        return if (section.fromStationId == section.toStationId) from
        else string(R.string.serviceStatus_between, from, stationName(section.toStationId))
    }

    /** The one-line consequence for a train: late by, cancelled, terminates early, skips stops. */
    fun trainConsequence(train: AffectedTrain): String = when (train.status) {
        AffectedTrainStatus.Cancelled -> string(R.string.serviceStatus_cancelled)
        AffectedTrainStatus.Curtailed -> string(R.string.serviceStatus_terminatesAt, stationName(train.actualDestinationStationId ?: train.destinationStationId))
        AffectedTrainStatus.SkippingStops ->
            string(R.string.serviceStatus_skipsStations, train.skippedStationIds.orEmpty().joinToString(", ", transform = ::stationName))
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

    // The line's list of trains

    /** A kind of train on the list's filter: "Route change", "Cancelled", "Delayed", "Extra". */
    fun trainKindLabel(kind: TrainKind): String = string(
        when (kind) {
            TrainKind.PartlyCancelled -> R.string.serviceStatus_partlyCancelled_title
            TrainKind.Cancelled -> R.string.serviceStatus_trainList_cancelled
            TrainKind.Delayed -> R.string.serviceStatus_trainList_delayed
            TrainKind.Added -> R.string.serviceStatus_trainList_extra
        },
    )

    /** The list's title when its trains are all of one kind: "Delayed trains". */
    fun trainKindTitle(kind: TrainKind): String = string(
        when (kind) {
            TrainKind.PartlyCancelled -> R.string.serviceStatus_partlyCancelled_title
            TrainKind.Cancelled -> R.string.serviceStatus_disruptions_cancellations
            TrainKind.Delayed -> R.string.serviceStatus_disruptions_delays
            TrainKind.Added -> R.string.serviceStatus_disruptions_extraTrains
        },
    )

    /** Where the train is heading: "To Herzliya". */
    fun trainHeading(entry: LineTrainEntry): String = string(R.string.serviceStatus_trainList_to, stationName(entry.train.destinationStationId))

    /**
     * "08:02 from Hadera - East": when and where a cancelled train was due to set out, which may be short of the line's
     * first station. Nothing for any other train.
     */
    fun trainScheduled(entry: LineTrainEntry): String? {
        if (entry.kind != TrainKind.Cancelled) return null
        return string(R.string.serviceStatus_trainList_scheduled, clockTime(entry.train.departureTime), stationName(entry.train.originStationId))
    }

    /** "19 min late" for a train that runs late; nothing for one on time, or one that doesn't run. */
    fun trainLateness(entry: LineTrainEntry): String? {
        val minutes = entry.train.delayMinutes
        val late = if (entry.kind == TrainKind.Delayed) minutes > 0 else minutes >= MINOR_DELAY_MINUTES
        if (!late || entry.kind == TrainKind.Cancelled) return null
        return string(R.string.serviceStatus_trainList_late, minutes.toString())
    }

    /**
     * What became of the train's route ([trainDetails] says the same at length): where it starts or ends instead and
     * how many stations it skips, and as details when it leaves, where it doesn't run and what runs there. With the
     * [line] it runs on, many skipped stations are a number, and named in the details.
     */
    fun trainNote(entry: LineTrainEntry, line: RailLine? = null): TrainNote {
        val train = entry.train
        if (entry.kind != TrainKind.PartlyCancelled) return TrainNote()
        val news = mutableListOf<String>()
        val details = mutableListOf<String>()
        entry.lateOrigin?.let {
            news += string(R.string.serviceStatus_trainList_startsAt, shortStationName(it))
            details += string(R.string.serviceStatus_partlyCancelled_departs, stationName(it), clockTime(entry.departureTime))
        }
        entry.earlyDestination?.let { news += string(R.string.serviceStatus_terminatesAt, shortStationName(it)) }
        val stretch = train.notRunning
        if (stretch != null) {
            val notRunning = string(R.string.serviceStatus_partlyCancelled_notRunning, stationName(stretch.fromStationId), stationName(stretch.toStationId))
            if (news.isEmpty()) news += notRunning else details += notRunning
        } else if (train.status != AffectedTrainStatus.Cancelled) {
            // A train that starts late or ends early may pass stations on its way too
            val skipped = entry.skippedOnTheWay(line)
            if (skipped.size >= 3 && line != null) {
                news += string(R.string.serviceStatus_trainList_skipsCount, skipped.size.toString())
                val rows = line.stationRows(skipped).flatMap { row ->
                    if (row.size >= 3) listOf(string(R.string.serviceStatus_trainList_fromTo, stationName(row.first()), stationName(row.last())))
                    else row.map(::stationName)
                }
                details += string(R.string.serviceStatus_skipsStations, rows.joinToString(", "))
            } else if (skipped.isNotEmpty()) {
                news += string(R.string.serviceStatus_skipsStations, skipped.joinToString(", ", transform = ::shortStationName))
            }
        }
        if (news.isEmpty()) news += trainConsequence(train)
        // Two changes are as much as a row has room for
        val late = trainLateness(entry)
        if (late != null) (if (news.size == 1) news else details).add(late)
        train.replacement?.let {
            details += string(
                R.string.serviceStatus_partlyCancelled_replacement,
                it.trainNumber.toString(), stationName(it.originStationId), clockTime(it.departureTime),
            )
        }
        return TrainNote(news, details)
    }

    /** Short trailing status on a single-line train row: "Cancelled", "Route change", "24 min late", "Extra train". */
    fun trainRowStatus(entry: LineTrainEntry): String = when (entry.kind) {
        TrainKind.Cancelled -> string(R.string.serviceStatus_cancelled)
        TrainKind.PartlyCancelled -> string(R.string.serviceStatus_partlyCancelled_title)
        TrainKind.Delayed -> trainLateness(entry) ?: trainConsequence(entry.train)
        TrainKind.Added -> string(R.string.serviceStatus_trainList_extraTrain)
    }

    /** A row's one line on what became of the train: "Cancelled", "24 min late", "Starts at Ashdod · 7 min late". */
    fun trainSummary(entry: LineTrainEntry, line: RailLine? = null): String = when (entry.kind) {
        TrainKind.Cancelled -> string(R.string.serviceStatus_cancelled)
        TrainKind.Added -> string(R.string.serviceStatus_trainList_extraTrain)
        TrainKind.Delayed -> trainLateness(entry) ?: trainConsequence(entry.train)
        TrainKind.PartlyCancelled -> trainNote(entry, line).news.joinToString(" · ")
    }

    /** What a row says, for TalkBack: "Train 665, To Be'er Sheva, Starts at… · 8 min late". */
    fun trainDescription(entry: LineTrainEntry, line: RailLine? = null): String = listOfNotNull(
        string(R.string.serviceStatus_trainNumber, entry.train.trainNumber.toString()),
        trainHeading(entry),
        trainScheduled(entry),
        trainSummary(entry, line),
    ).joinToString(", ")

    /** The list's heading: "Affected trains", or with one kind of them which: "Delayed trains". */
    fun trainListTitle(trains: LineTrains): String =
        trains.kinds.singleOrNull()?.let(::trainKindTitle) ?: string(R.string.serviceStatus_trainList_title)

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

    /** "Until Sat, 22 Aug" for an announced disruption with an end, with the hour where it was given; nothing when open-ended. */
    fun disruptionUntil(disruption: Disruption): String? = disruption.until?.let(::datesLabel)

    /** Why a change is made, when the announcement said. */
    fun updateReason(update: ServiceUpdate): String? = update.reason?.let(::localizedText)?.takeIf { it.isNotEmpty() }

    /** When an announced change is in force: "Until Fri, 8 Jan", "Since Sat, 26 Dec", "Fri, 8 Jan – Sat evening, 9 Jan". */
    fun updateDates(update: ServiceUpdate): String? = update.dates?.let(::datesLabel)

    private fun datesLabel(dates: ServiceDates): String = when (dates) {
        is ServiceDates.Since -> string(R.string.serviceStatus_updates_since, momentLabel(dates.start))
        is ServiceDates.Until -> string(R.string.serviceStatus_until, momentLabel(dates.end))
        is ServiceDates.From -> string(R.string.serviceStatus_updates_from, momentLabel(dates.start))
        is ServiceDates.On -> momentLabel(dates.moment)
        is ServiceDates.Within -> "${momentLabel(ServiceMoment(dates.day))}, ${dayPartName(dates.first)}–${dayPartName(dates.last)}"
        // The clock reads left to right, in a right-to-left sentence too
        is ServiceDates.Hours -> "${momentLabel(ServiceMoment(dates.day))} \u2066${clock(dates.from)}–${clock(dates.to)}\u2069"
        is ServiceDates.After -> string(R.string.serviceStatus_dayFromTime, momentLabel(ServiceMoment(dates.day)), clock(dates.time))
        is ServiceDates.Before -> string(R.string.serviceStatus_dayUntilTime, momentLabel(dates.start), clock(dates.time))
        is ServiceDates.Range -> "${momentLabel(dates.start)} – ${momentLabel(dates.end)}"
    }

    private fun clock(time: LocalTime): String = time.format(DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT))

    /** "Fri, 8 Jan", "Fri, 8 Jan 14:30"; a part of the day goes with the day's name: "Fri evening, 8 Jan", "מוצאי שבת, 2 ינו׳". */
    private fun momentLabel(moment: ServiceMoment): String {
        val weekday = moment.day.format(DateTimeFormatter.ofPattern("EEE", locale))
        val name = when {
            moment.part == null -> weekday
            // Hebrew has one name of its own for both: "מוצאי שבת"
            moment.day.dayOfWeek == DayOfWeek.SATURDAY && moment.part == DayPart.Evening -> string(R.string.serviceStatus_saturdayEvening)
            moment.day.dayOfWeek == DayOfWeek.SATURDAY && moment.part == DayPart.Night -> string(R.string.serviceStatus_saturdayNight)
            else -> "$weekday ${inDayPart(moment.part)}"
        }
        val date = "$name, ${moment.day.format(DateTimeFormatter.ofPattern("d MMM", locale))}"
        return if (moment.time == null) date else "$date ${clock(moment.time)}"
    }

    /** "בערב" */
    private fun inDayPart(part: DayPart): String = string(
        when (part) {
            DayPart.Morning -> R.string.serviceStatus_dayPart_morning
            DayPart.Noon -> R.string.serviceStatus_dayPart_noon
            DayPart.Afternoon -> R.string.serviceStatus_dayPart_afternoon
            DayPart.Evening -> R.string.serviceStatus_dayPart_evening
            DayPart.Night -> R.string.serviceStatus_dayPart_night
        },
    )

    /** "ערב" */
    private fun dayPartName(part: DayPart): String = string(
        when (part) {
            DayPart.Morning -> R.string.serviceStatus_dayPartName_morning
            DayPart.Noon -> R.string.serviceStatus_dayPartName_noon
            DayPart.Afternoon -> R.string.serviceStatus_dayPartName_afternoon
            DayPart.Evening -> R.string.serviceStatus_dayPartName_evening
            DayPart.Night -> R.string.serviceStatus_dayPartName_night
        },
    )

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

/** What became of a train's route: the changes to it in few words, and what a rider who asks for more is told. */
data class TrainNote(val news: List<String> = emptyList(), val details: List<String> = emptyList())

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
