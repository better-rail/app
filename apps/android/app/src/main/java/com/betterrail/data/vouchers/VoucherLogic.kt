package com.betterrail.data.vouchers

import com.betterrail.data.prefs.Voucher
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.Train
import com.betterrail.data.time.IsraelTime
import kotlinx.serialization.Serializable
import java.io.IOException
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

/** Jerusalem – Yitzhak Navon, the only station that requires an entry voucher */
const val VOUCHER_STATION_ID = 680

/** The train leg a voucher is ordered for; Israel Rail keys it by train number and date. Times are ISO Israel wall-clock. */
@Serializable
data class VoucherTrain(
    val trainNumber: Int,
    val departureTime: String,
    val arrivalTime: String,
    val originStationId: Int,
    val destinationStationId: Int,
) {
    val departure: LocalDateTime get() = LocalDateTime.parse(departureTime)
    val arrival: LocalDateTime get() = LocalDateTime.parse(arrivalTime)
    val departureDate: String get() = voucherDate(departure)

    companion object {
        fun of(train: Train) = VoucherTrain(
            train.trainNumber,
            train.departureTime.toString(),
            train.arrivalTime.toString(),
            train.originStationId,
            train.destinationStationId,
        )
    }
}

data class VoucherTrip(val trainNumber: Int, val departureDate: String, val fromStationId: Int, val toStationId: Int)

fun VoucherTrain.trip() = VoucherTrip(trainNumber, departureDate, originStationId, destinationStationId)

/** The date Israel Rail keys a train's vouchers by (yyyy-MM-dd). */
fun voucherDate(departure: LocalDateTime): String = departure.format(DateTimeFormatter.ISO_LOCAL_DATE)

/** The leg of a route that boards or alights at Yitzhak Navon. */
fun voucherTrainOf(route: RouteItem): Train? =
    route.trains.firstOrNull { it.originStationId == VOUCHER_STATION_ID || it.destinationStationId == VOUCHER_STATION_ID }

/**
 * Vouchers the rider holds for a trip, newest first. Israel Railways orders them per station pair, but a voucher on the
 * same train counts when only the non-Navon end differs, e.g. boarding a stop later.
 */
fun findVouchers(vouchers: List<Voucher>, trip: VoucherTrip): List<Voucher> = vouchers
    .filter {
        it.trainNumber == trip.trainNumber && it.departureDate == trip.departureDate &&
            // Every trip has Navon on one end, so sharing either end means sharing the Navon one
            (it.fromStationId == trip.fromStationId || it.toStationId == trip.toStationId)
    }
    .sortedByDescending { it.createdAt }

/** The voucher the rider holds for the route's Yitzhak Navon leg, if any. */
fun findRouteVoucher(vouchers: List<Voucher>, route: RouteItem): Voucher? =
    voucherTrainOf(route)?.let { findVouchers(vouchers, VoucherTrain.of(it).trip()).firstOrNull() }

/** The ticket's departure on Israel's clock: its ISO time when native, else the RN millis read as the RN app read them. */
fun Voucher.departure(): LocalDateTime = departureAt?.let { runCatching { LocalDateTime.parse(it) }.getOrNull() } ?: IsraelTime.fromLegacyMillis(departureTime)

fun Voucher.arrival(): LocalDateTime = arrivalAt?.let { runCatching { LocalDateTime.parse(it) }.getOrNull() } ?: IsraelTime.fromLegacyMillis(arrivalTime)

/** The next voucher the rider still needs: the earliest one whose train hasn't arrived by `now` (Israel time). */
fun findUpcomingVoucher(vouchers: List<Voucher>, now: LocalDateTime): Voucher? =
    vouchers.filter { it.arrival().isAfter(now) }.minByOrNull { it.departure() }

/** Kept a day past arrival, in case the rider is asked for it after the trip (RN hydrateVouchersStore). */
fun isVoucherKept(voucher: Voucher, now: LocalDateTime): Boolean = voucher.arrival().plusDays(1).isAfter(now)

/** Mirrors rail.co.il: bookable from `bookingWindowHours` before departure until `lateBookingMinutes` after arrival. */
fun isVoucherBookable(departure: LocalDateTime, arrival: LocalDateTime, config: VoucherConfig, now: LocalDateTime): Boolean {
    val opensAt = departure.atZone(IsraelTime.zone).toInstant().toEpochMilli() - (config.bookingWindowHours * HOUR_MS).toLong()
    val closesAt = arrival.atZone(IsraelTime.zone).toInstant().toEpochMilli() + (config.lateBookingMinutes * MINUTE_MS).toLong()
    val at = now.atZone(IsraelTime.zone).toInstant().toEpochMilli()
    return at in opensAt..closesAt
}

/** Normalizes an Israeli mobile number to the 05XXXXXXXX form Israel Rail expects, or null if it isn't one. */
fun normalizeIsraeliMobile(input: String): String? {
    var digits = input.filter(Char::isDigit)
    if (digits.startsWith("972")) digits = "0" + digits.substring(3)
    return digits.takeIf { Regex("^05\\d{8}$").matches(it) }
}

/** The code in Israel Rail's SMS: exactly `length` digits, not part of a longer number. Null when there's none. */
fun extractVoucherCode(message: String, length: Int): String? =
    Regex("(?:^|\\D)(\\d{$length})(?!\\d)").find(message)?.groupValues?.get(1)

/** What to tell the rider about a failed voucher request (RN voucher-error.ts); the screen picks the string. */
sealed interface VoucherError {
    data object Connection : VoucherError
    /** The sign-in cookie lasts 5 minutes; past that, capacity and order calls are rejected */
    data object CodeExpired : VoucherError
    data class Known(val code: String) : VoucherError
    /** Free text from the server, already localized */
    data class Message(val text: String) : VoucherError
    /** An earlier order for the train got no answer: it may have gone through */
    data object MaybeOrdered : VoucherError
    data object Generic : VoucherError
}

private val KNOWN_ERROR_CODES = setOf("INVALID_OTP", "OTP_NOT_FOUND", "MAX_PASSENGERS_PER_TRIP_EXCEEDED")
private val STATUS_CODE = Regex("^[A-Z_]+$")

fun voucherError(error: Throwable): VoucherError {
    if (error is OrderMayHaveGoneThroughException) return VoucherError.MaybeOrdered
    if (error is IOException) return VoucherError.Connection
    val api = error as? VoucherApiException
    if (api?.status == 401) return VoucherError.CodeExpired
    val message = api?.serverMessage?.takeIf { it.isNotBlank() }
    return when {
        message != null && message in KNOWN_ERROR_CODES -> VoucherError.Known(message)
        // Unmapped status codes (UPPER_SNAKE) aren't meant for people; free text is already localized
        message != null && !STATUS_CODE.matches(message) -> VoucherError.Message(message)
        else -> VoucherError.Generic
    }
}

/** Analytics-safe failure category; free-text server messages are dropped. */
fun voucherErrorReason(error: Throwable): String {
    if (error is BookingClosedException) return "booking_closed"
    if (error is OrderMayHaveGoneThroughException) return "outcome_unknown"
    if (error is IOException) return "connection"
    val api = error as? VoucherApiException
    if (api?.status == 401) return "session_expired"
    val message = api?.serverMessage?.takeIf { it.isNotBlank() }
    return when {
        message != null && STATUS_CODE.matches(message) -> message
        message != null -> "server_message"
        api?.status != null -> "http_${api.status}"
        else -> "unknown"
    }
}

private const val HOUR_MS = 60 * 60 * 1000.0
private const val MINUTE_MS = 60 * 1000.0
