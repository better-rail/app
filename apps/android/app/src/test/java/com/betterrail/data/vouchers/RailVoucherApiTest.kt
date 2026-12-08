package com.betterrail.data.vouchers

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/** The real client against recorded-shape responses (RN voucher-api.types.ts); never Israel Rail itself. */
class RailVoucherApiTest {
    private val server = MockWebServer()
    private lateinit var api: RailVoucherApi

    @Before
    fun setUp() {
        server.start()
        api = RailVoucherApi(OkHttpClient(), languageId = { "Hebrew" }, baseUrl = server.url("/common/api/v1/").toString())
    }

    @After
    fun tearDown() = server.close()

    private fun respond(body: String, code: Int = 200, vararg headers: Pair<String, String>) =
        server.enqueue(MockResponse.Builder().code(code).body(body).apply { headers.forEach { (k, v) -> addHeader(k, v) } }.build())

    private fun envelope(data: String, success: Boolean = true, errorMessage: String? = null) =
        """{"successStatus":0,"statusCode":200,"errorMessages":null,"result":{"success":$success,"errorMessage":${errorMessage?.let { "\"$it\"" } ?: "null"},"data":$data}}"""

    @Test
    fun `the config's list sits directly in result, and zero or missing values take the defaults`() = runTest {
        respond("""{"result":[{"key":"isCapacityLimitionActive","value":"true"},{"key":"reservationAvailableTime","value":"48"},{"key":"ReservationMinutesLimit","value":"0"},{"key":"VouchersLimitPercent","value":null}]}""")
        val config = api.getConfig()
        assertTrue(config.isActive)
        assertEquals(48.0, config.bookingWindowHours, 0.0)
        assertEquals(60.0, config.lateBookingMinutes, 0.0)
        assertEquals(5.0, config.lowCapacityPercent, 0.0)
        assertEquals(500.0, config.defaultTrainCapacity, 0.0)
        assertEquals("2", server.takeRequest().url.queryParameter("systemTypeId"))
    }

    @Test
    fun `remaining capacity tolerates a train without a number`() = runTest {
        respond(envelope("""[{"trainNumber":null,"departureDate":"2026-10-15","remaining":3},{"trainNumber":512,"departureDate":"2026-10-15","remaining":0}]"""))
        val capacity = api.getRemainingCapacity("2026-10-15")
        assertNull(capacity[0].trainNumber)
        assertEquals(0, capacity.first { it.trainNumber == 512 }.remaining)
    }

    @Test
    fun `a failed envelope carries the server's code, which maps to its message`() = runTest {
        respond(envelope("null", success = false, errorMessage = "INVALID_OTP"))
        try {
            api.verifyCode("0501234567", "11111")
            fail()
        } catch (e: VoucherApiException) {
            assertEquals(VoucherError.Known("INVALID_OTP"), voucherError(e))
            assertEquals("INVALID_OTP", voucherErrorReason(e))
        }
    }

    @Test
    fun `the sign-in cookie from verifying reaches the order, and an expired one reads as such`() = runTest {
        respond(envelope("null"), 200, "Set-Cookie" to "authToken=abc; Path=/; HttpOnly")
        respond(envelope("""{"confirmationCode":"123456789012"}"""))
        respond("""{"result":null,"errorMessages":["Unauthorized"]}""", 401)

        api.verifyCode("0501234567", "12345")
        val verify = server.takeRequest()
        val sent = Json.parseToJsonElement(verify.body!!.utf8()) as JsonObject
        assertEquals("12345", sent["otp"]!!.jsonPrimitive.content)
        assertEquals("Hebrew", sent["languageId"]!!.jsonPrimitive.content)
        assertEquals("5e64d66cf03f4547bcac5de2de06b566", verify.headers["Ocp-Apim-Subscription-Key"])

        val code = api.order(OrderVoucherParams(512, "2026-10-15", 4600, 680, 2))
        assertEquals("123456789012", code)
        val order = server.takeRequest()
        assertEquals("authToken=abc", order.headers["Cookie"])
        val body = Json.parseToJsonElement(order.body!!.utf8()) as JsonObject
        assertEquals("4600", body["fromStation"]!!.jsonPrimitive.content)
        assertEquals("2", body["numberSeats"]!!.jsonPrimitive.content)

        try {
            api.getCapacityLimit(512, "2026-10-15")
            fail()
        } catch (e: VoucherApiException) {
            assertEquals(VoucherError.CodeExpired, voucherError(e))
            assertEquals("session_expired", voucherErrorReason(e))
        }
    }

    @Test
    fun `a non-numeric confirmation code is the server's error message`() = runTest {
        respond(envelope("""{"confirmationCode":"הרכבת מלאה"}"""))
        try {
            api.order(OrderVoucherParams(512, "2026-10-15", 4600, 680, 1))
            fail()
        } catch (e: VoucherApiException) {
            assertEquals(VoucherError.Message("הרכבת מלאה"), voucherError(e))
            assertEquals("server_message", voucherErrorReason(e))
        }
    }

    @Test
    fun `no response at all is a connection error`() = runTest {
        server.close()
        try {
            api.sendCode("0501234567")
            fail()
        } catch (e: Exception) {
            assertTrue(isConnectionError(e))
            assertEquals(VoucherError.Connection, voucherError(e))
            assertFalse(e is VoucherApiException)
        }
    }
}
