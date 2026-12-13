package com.betterrail.data.status

import com.betterrail.data.prefs.DelayGuard
import com.betterrail.data.prefs.StationAlert

// The station alerts and Delay Notifications lists the settings keep (RN models/settings/settings.ts): pure edits, so
// the store's updates and the tests share them.

const val DEFAULT_GUARD_MINUTES = 3

/** The thresholds the rider picks from. */
val GUARD_MINUTES_OPTIONS = listOf(1, 2, 3, 5, 10, 15)

/** A set of ids, without repeats, or null for "every one" when it's empty. */
private fun <T> someOrNull(ids: List<T>?): List<T>? = ids?.distinct()?.takeIf { it.isNotEmpty() }

/** Day type keys this build knows, in their order; anything else is dropped. */
fun knownDayTypes(keys: List<String>?): List<DayType>? = keys?.mapNotNull { key -> DAY_TYPES.firstOrNull { it.key == key } }

/** Adds or changes one station's alert, keeping its place in the list when it was there. */
private fun List<StationAlert>.upsert(stationId: String, change: (StationAlert) -> StationAlert): List<StationAlert> {
    val at = indexOfFirst { it.stationId == stationId }
    val current = getOrNull(at) ?: StationAlert(stationId)
    val next = change(current).let { it.copy(lineIds = someOrNull(it.lineIds), dayTypes = someOrNull(it.dayTypes)) }
    return if (at >= 0) toMutableList().also { it[at] = next } else this + next
}

/** Adds the station (every line, always), or leaves it as it is when it's there. */
fun List<StationAlert>.withStationAlert(stationId: String): List<StationAlert> = upsert(stationId) { it }

/** The lines the station's alerts are limited to; null or empty: every line. */
fun List<StationAlert>.withAlertLines(stationId: String, lineIds: List<String>?): List<StationAlert> = upsert(stationId) { it.copy(lineIds = lineIds) }

/** The days the station's alerts are wanted on; null or empty: always. */
fun List<StationAlert>.withAlertDays(stationId: String, dayTypes: List<DayType>?): List<StationAlert> =
    upsert(stationId) { it.copy(dayTypes = dayTypes?.map { day -> day.key }) }

fun List<StationAlert>.withoutStationAlert(stationId: String): List<StationAlert> = filterNot { it.stationId == stationId }

/** A station's alert from the list, when it's on it. */
fun List<StationAlert>.alertFor(stationId: String): StationAlert? = firstOrNull { it.stationId == stationId }

/** Adds the guard, or changes one already there (same train and boarding station), keeping its place. */
fun List<DelayGuard>.withDelayGuard(guard: DelayGuard): List<DelayGuard> {
    val at = indexOfFirst { it.key == guard.key }
    return if (at >= 0) toMutableList().also { it[at] = guard } else this + guard
}

fun List<DelayGuard>.withoutDelayGuard(key: String): List<DelayGuard> = filterNot { it.key == key }

/** The guard for a train boarded at a station, when there is one. */
fun List<DelayGuard>.guardFor(trainNumber: Int, originStationId: String): DelayGuard? =
    firstOrNull { it.trainNumber == trainNumber && it.originStationId == originStationId }

/** What the Delay Notifications sheet is about: a train from a route, or a guard already kept. */
@kotlinx.serialization.Serializable
data class DelayGuardDraft(
    val trainNumber: Int,
    val originStationId: String,
    val destinationStationId: String,
    /** Scheduled departure from the origin, "HH:mm" */
    val departureTime: String,
    val thresholdMinutes: Int? = null,
) {
    val key: String get() = "$trainNumber@$originStationId"

    fun guard(thresholdMinutes: Int) = DelayGuard(trainNumber, originStationId, destinationStationId, departureTime, thresholdMinutes)
}

fun DelayGuard.toDraft() = DelayGuardDraft(trainNumber, originStationId, destinationStationId, departureTime, thresholdMinutes)

/** A threshold the picker offers, else the default. */
fun normalizedThreshold(minutes: Int?): Int = minutes?.takeIf { it in GUARD_MINUTES_OPTIONS } ?: DEFAULT_GUARD_MINUTES
