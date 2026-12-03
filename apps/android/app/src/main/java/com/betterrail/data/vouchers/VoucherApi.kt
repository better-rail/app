package com.betterrail.data.vouchers

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.util.concurrent.TimeUnit

/** Israel Rail's own API, called directly for Jerusalem vouchers. The key is the one rail.co.il ships publicly. */
object RailWebsiteApi {
    const val BASE_URL = "https://rail-api.rail.co.il/common/api/v1/"
    const val SUBSCRIPTION_KEY = "5e64d66cf03f4547bcac5de2de06b566"
    const val SYSTEM_TYPE = 2
}

data class VoucherConfig(
    val isActive: Boolean,
    /** How far ahead a voucher can be booked */
    val bookingWindowHours: Double,
    /** How long after arrival a voucher can still be booked */
    val lateBookingMinutes: Double,
    /** Below this share of seats left, availability is highlighted */
    val lowCapacityPercent: Double,
    val defaultTrainCapacity: Double,
)

@Serializable
data class TrainRemainingCapacity(val trainNumber: Int? = null, val departureDate: String? = null, val remaining: Int = 0)

@Serializable
data class CapacityLimit(
    val trainNumber: Int = 0,
    val departureDate: String = "",
    val currentPassengers: Int = 0,
    val maxPassengersPerCustomerPerTrip: Int = 0,
)

data class OrderVoucherParams(
    val trainNumber: Int,
    val departureDate: String,
    val fromStationId: Int,
    val toStationId: Int,
    val passengers: Int,
)

/** A failed voucher request: the server's (localized) message when it sent one, and the HTTP status if it answered. */
class VoucherApiException(message: String, val serverMessage: String? = null, val status: Int? = null) : Exception(message)

/** The calls the voucher flow makes; the real one goes to Israel Rail, the debug fake never leaves the device. */
interface VoucherBackend {
    suspend fun getConfig(): VoucherConfig
    /** Seats left on every voucher train for a date (yyyy-MM-dd). Needs no sign-in. */
    suspend fun getRemainingCapacity(date: String): List<TrainRemainingCapacity>
    suspend fun sendCode(phone: String)
    suspend fun verifyCode(phone: String, code: String)
    /** How many vouchers the signed-in phone already holds on a train, and the per-phone cap. */
    suspend fun getCapacityLimit(trainNumber: Int, departureDate: String): CapacityLimit
    /** Books the vouchers and returns their confirmation code. Israel Rail also texts it to the rider. */
    suspend fun order(params: OrderVoucherParams): String

    /** Forgets the sign-in ("delete all data") */
    fun signOut() = Unit
}

/** Keeps cookies in memory only: verifying a code sets a 5-minute `authToken` cookie the capacity and order calls need. */
class MemoryCookieJar : CookieJar {
    private val cookies = mutableListOf<Cookie>()

    @Synchronized
    fun clear() = cookies.clear()

    @Synchronized
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        this.cookies.removeAll { old -> cookies.any { it.name == old.name && it.domain == old.domain && it.path == old.path } }
        this.cookies.addAll(cookies)
    }

    @Synchronized
    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        val now = System.currentTimeMillis()
        cookies.removeAll { it.expiresAt < now }
        return cookies.filter { it.matches(url) }
    }
}

/**
 * Israel Rail's Jerusalem entry vouchers (RN voucher-api.ts), called straight from the device so riders' phone
 * numbers and SMS codes never pass through our server. Every response but the config is wrapped in an envelope.
 */
class RailVoucherApi(
    client: OkHttpClient,
    private val languageId: () -> String,
    baseUrl: String = RailWebsiteApi.BASE_URL,
) : VoucherBackend {
    private val base = baseUrl.toHttpUrl()
    private val cookies = MemoryCookieJar()
    private val http = client.newBuilder().cookieJar(cookies).callTimeout(20, TimeUnit.SECONDS).build()

    override fun signOut() = cookies.clear()

    override suspend fun getConfig(): VoucherConfig {
        // Unlike the other endpoints, `result` is the list itself rather than a { success, data } object
        val body = get("configuration/bysystemtype", "systemTypeId" to RailWebsiteApi.SYSTEM_TYPE.toString())
        val entries = (json.parseToJsonElement(body) as? JsonObject)?.get("result") as? kotlinx.serialization.json.JsonArray
        val values = entries.orEmpty().mapNotNull { entry ->
            val obj = entry as? JsonObject ?: return@mapNotNull null
            val key = (obj["key"] as? JsonPrimitive)?.contentOrNull ?: return@mapNotNull null
            key to (obj["value"] as? JsonPrimitive)?.contentOrNull
        }.toMap()
        // JS `Number(value) || fallback`: missing, unparsable and zero all take the fallback
        fun numberOr(key: String, fallback: Double) = values[key]?.trim()?.toDoubleOrNull()?.takeIf { it != 0.0 && !it.isNaN() } ?: fallback
        return VoucherConfig(
            isActive = values["isCapacityLimitionActive"] == "true",
            bookingWindowHours = numberOr("reservationAvailableTime", 72.0),
            lateBookingMinutes = numberOr("ReservationMinutesLimit", 60.0),
            lowCapacityPercent = numberOr("VouchersLimitPercent", 5.0),
            defaultTrainCapacity = numberOr("DefaultTrainVouchers", 500.0),
        )
    }

    override suspend fun getRemainingCapacity(date: String): List<TrainRemainingCapacity> =
        unwrap(get("TripReservation/GetTrainsWithRemainingCapacity", "date" to date), ListSerializer(TrainRemainingCapacity.serializer())) ?: emptyList()

    override suspend fun sendCode(phone: String) {
        unwrap(post("Otp/Send", buildJsonObject {
            put("userContact", phone)
            put("type", "phone")
            put("languageId", languageId())
        }), JsonElement.serializer())
    }

    override suspend fun verifyCode(phone: String, code: String) {
        unwrap(post("Otp/Verify", buildJsonObject {
            put("userContact", phone)
            put("type", "phone")
            put("otp", code)
            put("languageId", languageId())
        }), JsonElement.serializer())
    }

    override suspend fun getCapacityLimit(trainNumber: Int, departureDate: String): CapacityLimit =
        unwrap(
            get(
                "TripReservation/GetCapacityLimit",
                "trainNumber" to trainNumber.toString(),
                "departureDate" to departureDate,
                "SystemTypeId" to RailWebsiteApi.SYSTEM_TYPE.toString(),
            ),
            CapacityLimit.serializer(),
        ) ?: throw VoucherApiException("Voucher request failed")

    override suspend fun order(params: OrderVoucherParams): String {
        val data = unwrap(post("TripReservation/OrderSeatForTrip", buildJsonObject {
            put("fromStation", params.fromStationId.toString())
            put("toStation", params.toStationId.toString())
            put("departureDate", params.departureDate)
            put("numberSeats", params.passengers)
            put("systemTypeId", RailWebsiteApi.SYSTEM_TYPE.toString())
            put("trainNumber", params.trainNumber)
            put("type", "phone")
            put("languageId", languageId())
        }), JsonElement.serializer())
        val code = ((data as? JsonObject)?.get("confirmationCode") as? JsonPrimitive)?.contentOrNull
        // The website treats a non-numeric confirmation code as an error message
        if (code.isNullOrEmpty() || !code.all(Char::isDigit)) throw VoucherApiException("Voucher order failed", code?.ifEmpty { null })
        return code
    }

    private suspend fun get(path: String, vararg query: Pair<String, String>): String {
        val url = base.newBuilder().addPathSegments(path).apply { query.forEach { (k, v) -> addQueryParameter(k, v) } }.build()
        return execute(Request.Builder().url(url).get())
    }

    private suspend fun post(path: String, body: JsonObject): String {
        val url = base.newBuilder().addPathSegments(path).build()
        return execute(Request.Builder().url(url).post(body.toString().toRequestBody(JSON)))
    }

    private suspend fun execute(builder: Request.Builder): String = withContext(Dispatchers.IO) {
        val request = builder
            .header("Accept", "application/json")
            .header("Ocp-Apim-Subscription-Key", RailWebsiteApi.SUBSCRIPTION_KEY)
            .build()
        // An IOException (no response) stays one, so the screens tell a connection problem apart
        http.newCall(request).execute().use { response ->
            val text = response.body.string()
            if (!response.isSuccessful) {
                throw VoucherApiException("HTTP ${response.code}", serverMessage = errorMessage(text), status = response.code)
            }
            text
        }
    }

    /** `result.data` of a successful envelope; a failed one throws with the server's message. */
    private fun <T> unwrap(body: String, serializer: KSerializer<T>): T? {
        val envelope = runCatching { json.parseToJsonElement(body) as? JsonObject }.getOrNull()
            ?: throw VoucherApiException("Voucher request failed")
        val result = envelope["result"] as? JsonObject
        val success = (result?.get("success") as? JsonPrimitive)?.contentOrNull == "true"
        if (!success) throw VoucherApiException("Voucher request failed", errorMessage(envelope))
        val data = result?.get("data")
        if (data == null || data is JsonNull) return null
        return json.decodeFromJsonElement(serializer, data)
    }

    companion object {
        private val JSON = "application/json".toMediaType()
        private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }

        /** RN voucherErrorMessage: `result.errorMessage`, else the first of `errorMessages`. */
        fun errorMessage(body: String): String? =
            runCatching { json.parseToJsonElement(body) as? JsonObject }.getOrNull()?.let(::errorMessage)

        private fun errorMessage(envelope: JsonObject): String? {
            val result = envelope["result"] as? JsonObject
            // An empty message says nothing: RN's truthiness checks treat it as none too
            (result?.get("errorMessage") as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }?.let { return it }
            val messages = envelope["errorMessages"] as? kotlinx.serialization.json.JsonArray
            return (messages?.firstOrNull() as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
        }
    }
}

/** No response at all (offline, DNS, timeout), as opposed to the server answering with an error (RN isConnectionError). */
fun isConnectionError(error: Throwable?): Boolean = error is IOException
