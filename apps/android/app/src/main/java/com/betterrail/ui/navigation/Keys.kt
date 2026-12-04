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
) : NavKey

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

@Serializable
data object AboutKey : NavKey

@Serializable
data object PrivacyKey : NavKey

/** Where a link, a shortcut or a notification sends the app once it's ready. */
sealed interface PendingNavigation {
    data class RouteList(val key: RouteListKey) : PendingNavigation

    /** The ride in progress, unless it's already on screen */
    data class ActiveRide(val key: ActiveRideKey) : PendingNavigation
}
