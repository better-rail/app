package com.betterrail.ui.navigation

import androidx.navigation3.runtime.NavKey
import kotlinx.serialization.Serializable

@Serializable
data object PlannerKey : NavKey

enum class SelectionType { Origin, Destination, Via }

/** For `Via`, the picker lists only `stationIds` and badges the easy changes. */
@Serializable
data class SelectStationKey(
    val selection: SelectionType,
    val stationIds: List<String> = emptyList(),
    val currentStationId: String? = null,
    val trainStartId: String? = null,
    val samePlatformIds: List<String> = emptyList(),
    val acrossPlatformIds: List<String> = emptyList(),
    /** The route details entry a picked change station replaces */
    val replacing: RouteDetailsKey? = null,
    /** The route list whose header opened the picker; the pick moves that list, not whichever one the planner shows */
    val list: RouteListKey? = null,
) : NavKey

/** The stations a pick for [list] leaves it with. */
fun RouteListKey.withPick(selection: SelectionType, stationId: String): Pair<String, String> = when (selection) {
    SelectionType.Origin -> stationId to destinationId
    else -> originId to stationId
}

/**
 * Moves [list] to new stations in place (details opened beside it belong to the old ones and close). Only that entry
 * changes: another list (a link's, above it) keeps its own stations.
 */
fun MutableList<NavKey>.moveRouteList(list: RouteListKey, originId: String, destinationId: String) {
    if (originId == destinationId || (originId == list.originId && destinationId == list.destinationId)) return
    val index = lastIndexOf(list)
    if (index < 0) return
    if (index == lastIndex - 1 && last() is RouteDetailsKey) removeAt(lastIndex)
    set(index, list.copy(originId = originId, destinationId = destinationId))
}

/** `time` is an ISO Israel wall-clock date-time. */
@Serializable
data class RouteListKey(
    val originId: String,
    val destinationId: String,
    val time: String,
    val dateType: String,
    /** A website link's train numbers ("101-202"): its route details open once the day loads */
    val trip: String? = null,
    val viaStationId: String? = null,
    /** Opened from a website link: the next link replaces this list and what was opened from it */
    val deepLink: Boolean = false,
    /** Each link opening is its own entry, so opening the same link again starts fresh (and opens its trip again) */
    val linkId: Long = 0,
) : NavKey

/** Identifies a route by its first departure and train numbers; the data comes from [com.betterrail.data.routes.RouteRepository]. */
@Serializable
data class RouteDetailsKey(
    val originId: String,
    val destinationId: String,
    val departureTime: String,
    val trainNumbers: List<Int>,
    val viaStationId: String? = null,
    /** Another station's train: the stations the rider searched, which have no trains at its hours */
    val askedOriginId: String? = null,
    val askedDestinationId: String? = null,
) : NavKey

@Serializable
data object SettingsKey : NavKey

@Serializable
data object LanguageKey : NavKey

@Serializable
data object AppearanceKey : NavKey


/** The ride in progress, as a full-screen route details opened from the planner's Live chip. */
@Serializable
data class ActiveRideKey(val details: RouteDetailsKey) : NavKey

@Serializable
data object LiveSettingsKey : NavKey

@Serializable
data object AlarmSoundKey : NavKey

/** The voucher flow, a modal stack like the RN `voucher` sheet: phone, code, passengers, then the ticket. */
@Serializable
data class VoucherOrderKey(val train: com.betterrail.data.vouchers.VoucherTrain) : NavKey

@Serializable
data class VoucherCodeKey(val train: com.betterrail.data.vouchers.VoucherTrain, val phone: String) : NavKey

@Serializable
data class VoucherPassengersKey(val train: com.betterrail.data.vouchers.VoucherTrain, val phone: String) : NavKey

/** An ordered voucher, by its confirmation code; going back can't undo the order, so the ticket only closes. */
@Serializable
data class VoucherTicketKey(val code: String) : NavKey

/** The Service Status screen, every line's status (RN app/service-status), a modal stack like the settings. */
@Serializable
data object ServiceStatusKey : NavKey

/** A line's status: what is wrong on it, and its stations (RN service-status/line). */
@Serializable
data class LineStatusKey(val lineId: String) : NavKey

/** A change Israel Railways announced, pushed from the list of them or from a station it is about. */
@Serializable
data class ServiceUpdateKey(val updateId: String) : NavKey

/** A train whose route changed on a line, pushed from the line's page. */
@Serializable
data class LineTrainKey(val lineId: String, val trainNumber: Int) : NavKey

/** A station's card: how it is doing, its entrances and hours, its notifications (RN `/station`, service-status/station). */
@Serializable
data class StationKey(val stationId: String) : NavKey

/** The card of a route's stations, opened from the route list and route details: [stationId] is the one that shows, the origin at first. */
@Serializable
data class RouteStationsKey(val originId: String, val destinationId: String, val stationId: String = originId) : NavKey

/** Station notifications hub: followed stations, suggestions, and sheets for picking or customizing alerts. */
@Serializable
data object NotificationsKey : NavKey

@Serializable
data object AboutKey : NavKey

@Serializable
data object PrivacyKey : NavKey

/** Where a link, a shortcut or a notification sends the app once it's ready. */
sealed interface PendingNavigation {
    data class RouteList(val key: RouteListKey) : PendingNavigation

    /** The ride in progress, unless it's already on screen */
    data class ActiveRide(val key: ActiveRideKey) : PendingNavigation

    /** A station's card over the Service Status screen (a tapped station alert) */
    data class Station(val key: StationKey) : PendingNavigation
}

/**
 * The live ride's notification or link (RN: navigate to the ride's modal). Nothing changes when the ride already shows,
 * live or as its route details; an open ride screen under other screens comes back, showing this ride (an earlier
 * ride's screen is replaced); otherwise the ride opens on top.
 */
fun MutableList<NavKey>.openActiveRide(target: ActiveRideKey) {
    val details = target.details
    fun showsRide(key: NavKey) = key is RouteDetailsKey && key.departureTime == details.departureTime &&
        key.trainNumbers == details.trainNumbers && key.destinationId == details.destinationId
    val top = last()
    if ((top is ActiveRideKey && showsRide(top.details)) || showsRide(top)) return
    val open = indexOfLast { it is ActiveRideKey }
    if (open <= 0) {
        add(target)
        return
    }
    while (size > open + 1) removeAt(lastIndex)
    set(open, target)
}
