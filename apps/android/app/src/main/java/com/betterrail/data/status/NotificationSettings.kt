package com.betterrail.data.status

import com.betterrail.data.prefs.StationAlert

// The station alerts list the settings keep (RN models/settings/settings.ts): pure edits, so
// the store's updates and the tests share them.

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

/** The most stations the server takes in one subscription (`StationAlertSubscriptionSchema`, apps/api station-alerts.ts) */
const val MAX_ALERT_STATIONS = 30

/** Whether the station can be followed: it already is, or the list has room for one more. */
fun List<StationAlert>.canFollow(stationId: String): Boolean = alertFor(stationId) != null || size < MAX_ALERT_STATIONS

/** Adds the station (every line, always), or leaves it as it is when it's there or the list is full. */
fun List<StationAlert>.withStationAlert(stationId: String): List<StationAlert> = if (canFollow(stationId)) upsert(stationId) { it } else this

/** The lines the station's alerts are limited to; null or empty: every line. */
fun List<StationAlert>.withAlertLines(stationId: String, lineIds: List<String>?): List<StationAlert> = upsert(stationId) { it.copy(lineIds = lineIds) }

/** The days the station's alerts are wanted on; null or empty: always. */
fun List<StationAlert>.withAlertDays(stationId: String, dayTypes: List<DayType>?): List<StationAlert> =
    upsert(stationId) { it.copy(dayTypes = dayTypes?.map { day -> day.key }) }

fun List<StationAlert>.withoutStationAlert(stationId: String): List<StationAlert> = filterNot { it.stationId == stationId }

/** Stops alerts for every followed station at once. */
fun List<StationAlert>.withoutAllStationAlerts(): List<StationAlert> = emptyList()

/** Restores a removed alert with its exact lines and days, reinserting near its original index when possible. */
fun List<StationAlert>.withRestoredStationAlert(alert: StationAlert, atIndex: Int? = null): List<StationAlert> {
    if (!canFollow(alert.stationId)) return this
    val cleaned = alert.copy(lineIds = someOrNull(alert.lineIds), dayTypes = someOrNull(alert.dayTypes))
    val existing = indexOfFirst { it.stationId == alert.stationId }
    if (existing >= 0) return toMutableList().also { it[existing] = cleaned }
    val pos = atIndex?.coerceIn(0, size) ?: size
    return toMutableList().also { it.add(pos, cleaned) }
}

/** Restores a batch of removed alerts (for Undo after Remove all), keeping existing entries intact and respecting the max limit. */
fun List<StationAlert>.withRestoredStationAlerts(alerts: List<StationAlert>): List<StationAlert> {
    var result = this
    for (alert in alerts) result = result.withRestoredStationAlert(alert)
    return result
}

/** A station's alert from the list, when it's on it. */
fun List<StationAlert>.alertFor(stationId: String): StationAlert? = firstOrNull { it.stationId == stationId }

/**
 * Pure station suggestion ordering for station alerts: the rider's currently planned route first, then favorite
 * routes, deduplicated, excluding unknown and already-followed stations (iOS `StationAlertSuggestions`).
 */
fun suggestedAlertStationIds(
    followed: List<StationAlert>,
    plannedOriginId: String?,
    plannedDestinationId: String?,
    favoritePairs: List<Pair<String, String>>,
    isKnownStation: (String) -> Boolean,
    limit: Int? = null,
): List<String> {
    val seen = followed.map { it.stationId }.toMutableSet()
    val candidates = buildList {
        plannedOriginId?.let(::add)
        plannedDestinationId?.let(::add)
        for ((origin, destination) in favoritePairs) {
            add(origin)
            add(destination)
        }
    }
    val ordered = candidates.filter { isKnownStation(it) && seen.add(it) }
    return if (limit != null) ordered.take(limit) else ordered
}
