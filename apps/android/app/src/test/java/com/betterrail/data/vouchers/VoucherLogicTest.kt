package com.betterrail.data.vouchers

import com.betterrail.data.prefs.Voucher
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.Train
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime

/** RN voucher-helpers.test.ts, plus the input parsing the flow relies on. */
class VoucherLogicTest {
    private val now = LocalDateTime.of(2026, 10, 15, 12, 0)
    private val config = VoucherConfig(true, bookingWindowHours = 72.0, lateBookingMinutes = 60.0, lowCapacityPercent = 5.0, defaultTrainCapacity = 500.0)

    @Test
    fun `vouchers are bookable from 72 hours before departure until an hour after arrival`() {
        fun bookable(departureHours: Double, arrivalHours: Double) =
            isVoucherBookable(now.plusMinutes((departureHours * 60).toLong()), now.plusMinutes((arrivalHours * 60).toLong()), config, now)
        assertFalse(bookable(73.0, 74.0))
        assertTrue(bookable(72.0, 73.0))
        assertTrue(bookable(-1.5, -0.5))
        assertFalse(bookable(-2.5, -1.5))
    }

    private fun train(number: Int, origin: Int, departure: LocalDateTime) = Train(
        trainNumber = number, originStationId = origin, destinationStationId = VOUCHER_STATION_ID, departureTime = departure,
        arrivalTime = departure.plusMinutes(30), originPlatform = 1, destinationPlatform = 1, stopStations = emptyList(), routeStations = emptyList(),
        lastStopStationId = null, isLastStopChanged = false, isCancelled = false, originCancelled = false, destinationCancelled = false,
        originPlatformChanged = false, destinationPlatformChanged = false, delay = 0, position = null, carType = null,
    )

    private fun route(train: Train) = RouteItem(train.departureTime, train.arrivalTime, listOf(train), delay = 0, isCancelled = false)

    @Test
    fun `a voucher matches the same train's Yitzhak Navon leg from any station`() {
        val voucher = Voucher("1", 2, "2026-10-15", 0, 0, 4600, VOUCHER_STATION_ID, 1, "0501234567", 0)
        assertEquals(voucher, findRouteVoucher(listOf(voucher), route(train(2, 4600, now))))
        // Same train, boarding at a different station
        assertEquals(voucher, findRouteVoucher(listOf(voucher), route(train(2, 3700, now))))
        // Another train, or the same train number on another day
        assertNull(findRouteVoucher(listOf(voucher), route(train(3, 4600, now))))
        assertNull(findRouteVoucher(listOf(voucher), route(train(2, 4600, now.plusDays(1)))))
    }

    private fun ticket(code: String, departure: LocalDateTime) =
        Voucher(code, 1, "d", 0, 0, 1, 680, 1, "", 0, departureAt = departure.toString(), arrivalAt = departure.plusMinutes(30).toString())

    @Test
    fun `the upcoming voucher is the earliest whose train hasn't arrived`() {
        val gone = ticket("a", now.minusHours(2))
        val later = ticket("b", now.plusHours(5))
        val next = ticket("c", now.plusHours(1))
        assertEquals(next, findUpcomingVoucher(listOf(gone, later, next), now))
        assertNull(findUpcomingVoucher(listOf(gone), now))
    }

    @Test
    fun `native tickets keep their Israel times, RN records read their millis as before`() {
        val departure = LocalDateTime.of(2026, 10, 15, 10, 0)
        // Millis that would read differently: the ISO time wins
        assertEquals(departure, ticket("n", departure).copy(departureTime = 1).departure())
        val legacyMillis = com.betterrail.data.time.IsraelTime.legacyMillis(departure)
        val rn = Voucher("r", 1, "d", legacyMillis, legacyMillis + 1_800_000, 1, 680, 1, "", 0)
        assertEquals(departure, rn.departure())
        assertEquals(departure.plusMinutes(30), rn.arrival())
    }

    @Test
    fun `a ticket is kept until a day after its arrival`() {
        assertTrue(isVoucherKept(ticket("k", now.minusHours(20)), now))
        assertFalse(isVoucherKept(ticket("k", now.minusHours(25)), now))
    }

    @Test
    fun `phone numbers normalize to the local mobile form`() {
        assertEquals("0501234567", normalizeIsraeliMobile("050-123-4567"))
        assertEquals("0501234567", normalizeIsraeliMobile("+972 50 123 4567"))
        assertNull(normalizeIsraeliMobile("03-1234567"))
        assertNull(normalizeIsraeliMobile("05012345678"))
    }

    @Test
    fun `the SMS code is exactly five digits, not part of a longer number`() {
        assertEquals("48213", extractVoucherCode("קוד האימות שלך: 48213", 5))
        assertNull(extractVoucherCode("Call 0501234567", 5))
        assertEquals("12345", extractVoucherCode("12345 is your code", 5))
    }
}
