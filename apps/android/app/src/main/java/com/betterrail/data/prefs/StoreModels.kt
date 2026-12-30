package com.betterrail.data.prefs

import com.betterrail.data.ride.ArrivalAlarm
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement

// One DataStore file per domain. Shapes follow the RN stores' snapshots (`apps/mobile/src/models/*`).

@Serializable
data class AppSettings(
    val seenUrgentMessagesIds: List<Int> = emptyList(),
    val profileCode: Int = 0,
    val totalTip: Double = 0.0,
    val recordedTipTransactionIds: List<String> = emptyList(),
    val showRouteCardHeader: Boolean = false,
    val colorScheme: String = "automatic",
    val accentTheme: String = "default",
    val showThemeBackground: Boolean = false,
    val hideSlowTrains: Boolean = false,
    /** null = no limit, 0 = direct only, 1 = up to one change */
    val maxChanges: Int? = null,
    val trainSearchCount: Int = 0,
    val seenTrainInfoPrompt: Boolean = false,
    /** Route details' tooltip on the change-station button (iOS: `ChangeStationTip`): closed, or the button used */
    val seenChangeStationTip: Boolean = false,
    /** Route details opens with a change station to pick, capped at 2: the tooltip waits for the second */
    val changeStationRouteOpens: Int = 0,
    val arrivalAlarmSound: String = "default",
    /** The app bus lines and stops open in (a `TransitApp` id); null asks every time. Native only: RN has none. */
    val transitApp: String? = null,
    /** Stations to get pushed about when they're disrupted (RN settings `stationAlerts`) */
    val stationAlerts: List<StationAlert> = emptyList(),
    /**
     * The push token the server holds this device's station alerts under (null: none), so an emptied list, a revoked
     * permission or a new token can still be told to it
     */
    val stationAlertsToken: String? = null,
) {
    val activeFilterCount: Int get() = (if (hideSlowTrains) 1 else 0) + (if (maxChanges != null) 1 else 0)
}

/**
 * A station to get pushed about when it's disrupted: on every line calling there (null) or only on some, and always
 * (null) or only on some of the timetable's days. Day types are kept as their keys ("weekday", "weekend", "night"), so a
 * value this build doesn't know can't make the settings file unreadable.
 */
@Serializable
data class StationAlert(val stationId: String, val lineIds: List<String>? = null, val dayTypes: List<String>? = null)

@Serializable
data class PlannedStation(val id: String)

/** Origin and destination persist; the date and date type always start fresh, as in the RN app. */
@Serializable
data class RoutePlan(val origin: PlannedStation? = null, val destination: PlannedStation? = null)

@Serializable
data class RecentSearchEntry(val id: String, val updatedAt: Long)

@Serializable
data class RecentSearches(val entries: List<RecentSearchEntry> = emptyList())

@Serializable
data class FavoriteRoute(
    val id: String,
    val originId: String,
    val destinationId: String,
    val label: String? = null,
)

@Serializable
data class Favorites(val routes: List<FavoriteRoute> = emptyList())

/**
 * The live ride's persisted state besides the ride itself. The ride's id and route live in the default
 * SharedPreferences (`rideId`, `rideRoute`), which the notification's receivers read and clear without the app.
 */
@Serializable
data class RideData(
    val rideCount: Int = 0,
    val arrivalAlarm: ArrivalAlarm? = null,
    val arrivalAlarmStops: List<Int>? = null,
    val arrivalAlarmRangStops: List<Int> = emptyList(),
    val pendingArrivalAlarmRemoval: String? = null,
    val arrivalAlarmFullScreenPrompted: Boolean = false,
)

@Serializable
data class UserData(val disableTelemetry: Boolean? = null)

@Serializable
data class Voucher(
    val confirmationCode: String,
    val trainNumber: Int,
    /** yyyy-MM-dd, as Israel Rail keys the train */
    val departureDate: String,
    val departureTime: Long,
    val arrivalTime: Long,
    val fromStationId: Int,
    val toStationId: Int,
    val passengers: Int,
    val phone: String,
    val createdAt: Long,
    /**
     * Native tickets also keep the Israel wall-clock times (ISO), which don't move with the device's zone; the RN
     * records only have the millis above, read in the device's zone as the RN app read them.
     */
    val departureAt: String? = null,
    val arrivalAt: String? = null,
)

/**
 * An order sent to Israel Rail whose outcome isn't known (the process died, or the connection dropped after sending):
 * it may have been accepted, so the same train can't be ordered again until it's resolved or the train is long gone.
 */
@Serializable
data class PendingVoucherOrder(
    val trainNumber: Int,
    val departureDate: String,
    val fromStationId: Int,
    val toStationId: Int,
    /** Israel wall-clock ISO arrival; the record goes a day after it, as tickets do */
    val arrivalAt: String,
    val startedAt: Long,
)

@Serializable
data class VouchersData(
    val vouchers: List<Voucher> = emptyList(),
    val phone: String = "",
    val pendingOrders: List<PendingVoucherOrder> = emptyList(),
)

@Serializable
data class RecurringRide(
    val id: String,
    val originId: Int,
    val destinationId: Int,
    val viaStationId: Int? = null,
    /** "HH:mm", Israel time */
    val departureTime: String,
    /** 0 = Sunday … 6 = Saturday; empty for a one-time ride */
    val days: List<Int> = emptyList(),
    /** "YYYY-MM-DD": the one date a one-time ride runs on */
    val date: String? = null,
    val leadMinutes: Int,
    val mode: String,
    val enabled: Boolean,
    val skipDates: List<String> = emptyList(),
)

@Serializable
data class RecurringRidesData(val rides: List<RecurringRide> = emptyList())

/**
 * A bus line (`BusDeparture.lineId`) the rider starred at one of a station's stops, which route details' buses section
 * shows: enough to find it among the departures, and to name it in the meantime.
 */
@Serializable
data class FavoriteBusLine(
    val id: String,
    val line: String,
    /** Where it goes and its operator's colour when starred, for its row when it doesn't leave in the hour */
    val destination: String = "",
    val color: String? = null,
    /**
     * The stop it was starred at (`BusStop.code`): the same line calls at several of the station's. Null for a line starred
     * before the stop was kept, which `BusLines` follows at the nearest stop it leaves from
     */
    val stopCode: String? = null,
    /** The stop's name when starred, for its row when the line is starred at several */
    val stopName: String? = null,
) {
    /** The `BoardRow.id` of the line's row at its stop */
    val rowId: String get() = "$id|${stopCode.orEmpty()}"
}

/** The bus lines the rider starred by train station (its id), in the order starred. Native only: RN has none. */
@Serializable
data class BusFavoritesData(val stations: Map<String, List<FavoriteBusLine>> = emptyMap())

/** Loose AsyncStorage keys and the RN native module's SharedPreferences. */
@Serializable
data class AppFlags(
    val appLanguage: String? = null,
    val telemetryDisabled: Boolean? = null,
    val lastInAppReview: String? = null,
    val appInstallDate: String? = null,
    val deviceLastSync: JsonElement? = null,
    val posthogUserProperties: JsonElement? = null,
    val posthogState: JsonElement? = null,
    /** No longer imported (the ride lives in the RN preferences); an earlier import's copy is cleared on launch */
    val nativeRideRoute: String? = null,
    val nativeRideId: String? = null,
    val nativeApiBaseUrl: String? = null,
    val nativelyStoppedRideId: String? = null,
    val nativeUserLocale: String? = null,
    /**
     * The announced changes the list of them has shown (`UnreadUpdates.kt`), by id. Native only: RN has none. Here and
     * not in the settings, whose every write counts as the rider's own change and holds back a pending import.
     */
    val seenServiceUpdateIds: List<String> = emptyList(),
) {
    val hasRideCopy: Boolean get() = nativeRideRoute != null || nativeRideId != null || nativeApiBaseUrl != null || nativelyStoppedRideId != null

    fun withoutRideCopy() = copy(nativeRideRoute = null, nativeRideId = null, nativeApiBaseUrl = null, nativelyStoppedRideId = null)
}

/** The anonymous device identity from expo-secure-store, stored encrypted with this app's keystore key. */
@Serializable
data class DeviceIdentity(val deviceId: String, val secret: String)

/** Which legacy stores were imported; a store is retried on the next launch until it's in `completedStores`. */
@Serializable
data class MigrationState(
    val version: Int = 0,
    val migratedAt: Long = 0,
    val completedStores: Set<String> = emptySet(),
    val report: Map<String, String> = emptyMap(),
    /** Launches that tried and didn't complete; past [com.betterrail.data.migration.LegacyMigration.MAX_ATTEMPTS] the rest is given up */
    val attempts: Int = 0,
)
