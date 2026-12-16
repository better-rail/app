package com.betterrail.data.vouchers

import kotlinx.coroutines.delay
import kotlin.random.Random

/**
 * Debug builds only (`setprop debug.betterrail.fakevouchers 1`): the whole voucher flow without Israel Railways, so no
 * SMS is sent and no seat is reserved. The code is 12345; a phone ending in 0000 fails to get one, 99999 expires the
 * sign-in, and a train number ending in 7 is sold out.
 */
class FakeVoucherBackend : VoucherBackend {
    private val booked = mutableMapOf<Pair<Int, String>, Int>()

    override suspend fun getConfig() = VoucherConfig(
        isActive = true,
        bookingWindowHours = 72.0,
        lateBookingMinutes = 60.0,
        lowCapacityPercent = 5.0,
        defaultTrainCapacity = 500.0,
    )

    override suspend fun getRemainingCapacity(date: String): List<TrainRemainingCapacity> {
        delay(300)
        // Every train has seats except those ending in 7; trains ending in 3 are nearly full
        return (1..9999).map { train ->
            val remaining = when (train % 10) {
                7 -> 0
                3 -> 12
                else -> 140
            }
            TrainRemainingCapacity(train, date, remaining - (booked[train to date] ?: 0))
        }
    }

    override suspend fun sendCode(phone: String) {
        delay(600)
        if (phone.endsWith("0000")) throw VoucherApiException("Voucher request failed", "OTP_SEND_FAILED")
    }

    override suspend fun verifyCode(phone: String, code: String) {
        delay(600)
        if (code == "99999") expiredSession = true
        else if (code != CODE) throw VoucherApiException("Voucher request failed", "INVALID_OTP")
        else expiredSession = false
    }

    override suspend fun getCapacityLimit(trainNumber: Int, departureDate: String): CapacityLimit {
        delay(400)
        if (expiredSession) throw VoucherApiException("HTTP 401", status = 401)
        return CapacityLimit(trainNumber, departureDate, booked[trainNumber to departureDate] ?: 0, MAX_PER_PHONE)
    }

    override suspend fun order(params: OrderVoucherParams): String {
        delay(900)
        if (expiredSession) throw VoucherApiException("HTTP 401", status = 401)
        val key = params.trainNumber to params.departureDate
        booked[key] = (booked[key] ?: 0) + params.passengers
        return (1..12).joinToString("") { Random.nextInt(10).toString() }
    }

    private var expiredSession = false

    override fun signOut() {
        expiredSession = true
    }

    companion object {
        const val CODE = "12345"
        const val MAX_PER_PHONE = 4
    }
}
