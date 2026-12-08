package com.betterrail.data.fares

import com.betterrail.data.cache.QueryClient
import com.betterrail.data.cache.QueryKey
import com.betterrail.data.cache.QueryOptions
import com.betterrail.data.cache.QueryState
import com.betterrail.data.stations.AppLanguage
import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.Serializable
import retrofit2.HttpException
import retrofit2.Response
import retrofit2.http.GET
import retrofit2.http.Query
import java.util.Locale
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.math.roundToLong

/** A string in the four app languages; the rail API publishes Hebrew, the rest are null. */
@Serializable
data class FareLocalized(val he: String = "", val en: String? = null, val ar: String? = null, val ru: String? = null) {
    fun forLanguage(language: AppLanguage): String? = when (language) {
        AppLanguage.Hebrew -> he
        AppLanguage.English -> en
        AppLanguage.Arabic -> ar
        AppLanguage.Russian -> ru
    }
}

/** Prices in ₪, or — on a profile — the fraction taken off each product (0–1). */
@Serializable
data class FarePrices(val single: Double, val daily: Double, val monthly: Double)

@Serializable
data class FareProfile(
    val id: Int,
    val name: FareLocalized,
    /** 1 is a free-travel certificate */
    val discounts: FarePrices,
    /** The single/daily discount is given as stored value at RavKav top-up, not on the ticket */
    val discountAtTopUp: Boolean = false,
    val note: FareLocalized? = null,
)

@Serializable
data class FareProfilesResult(val updatedAt: String = "", val profiles: List<FareProfile> = emptyList())

@Serializable
data class RouteFare(val from: Int, val to: Int, val distanceCode: Int = 0, val prices: FarePrices, val updatedAt: String = "")

/** The server's `/fares`: a snapshot of Israel Railways' tariff, served per station pair. */
interface FaresService {
    @GET("fares")
    suspend fun routeFare(@Query("from") from: String, @Query("to") to: String): Response<RouteFare>

    @GET("fares/profiles")
    suspend fun profiles(): FareProfilesResult
}

/** A fare lookup's answer; "no fare for this pair" is an answer too, cached like any other. */
data class FareLookup(val fare: RouteFare?)

data class FareKey(val originId: String, val destinationId: String) : QueryKey {
    override val queryName get() = "fare"
}

data object FareProfilesKey : QueryKey {
    override val queryName get() = "fareProfiles"
}

/** The fares sheet's queries (RN fares-screen.tsx): one retry, and an hour fresh, as the tariff moves about once a year. */
@Singleton
class FaresRepository @Inject constructor(private val service: FaresService, private val client: QueryClient) {
    /** The fare for a station pair; null when the server has none for it. */
    fun routeFare(originId: String, destinationId: String): Flow<QueryState<FareLookup>> =
        client.observe(FareKey(originId, destinationId), OPTIONS) {
            val response = service.routeFare(originId, destinationId)
            when {
                response.isSuccessful -> FareLookup(response.body())
                response.code() == 404 -> FareLookup(null)
                else -> throw HttpException(response)
            }
        }

    fun profiles(): Flow<QueryState<List<FareProfile>>> = client.observe(FareProfilesKey, OPTIONS) { service.profiles().profiles }

    fun retry() = client.invalidate { it is FareKey || it == FareProfilesKey }

    private companion object {
        val OPTIONS = QueryOptions(staleTime = 60 * 60 * 1000L, retry = { failures, _ -> failures < 2 })
    }
}

/** RN fare-helpers.ts */
object FareLogic {
    /** Israel Railways' "general" profile. The app used to store 1 for it. */
    const val DEFAULT_PROFILE_ID = 0

    fun normalizeProfileCode(code: Int?): Int = if (code == null || code == 1) DEFAULT_PROFILE_ID else code

    /** The app's label when it has one (`label`), else the rail API's name in the app language, else Hebrew. */
    fun profileName(profile: FareProfile, language: AppLanguage, label: String?): String =
        label?.takeIf { it.isNotEmpty() } ?: profile.name.forLanguage(language)?.takeIf { it.isNotEmpty() } ?: profile.name.he

    /** The rail API's footnote for the profile, in the app's language, without its leading asterisk. */
    fun profileNote(profile: FareProfile, language: AppLanguage): String? {
        val note = profile.note ?: return null
        return (note.forLanguage(language) ?: note.he).trimStart { it.isWhitespace() || it == '*' }.trim().ifEmpty { null }
    }

    fun isFree(rate: Double) = rate >= 1

    /** Price after a discount rate, to the agora. */
    fun applyDiscount(price: Double, rate: Double): Double = (price * (1 - rate) * 100).roundToLong() / 100.0

    fun discountedPrices(prices: FarePrices, profile: FareProfile?): FarePrices = profile?.let {
        FarePrices(
            applyDiscount(prices.single, it.discounts.single),
            applyDiscount(prices.daily, it.discounts.daily),
            applyDiscount(prices.monthly, it.discounts.monthly),
        )
    } ?: prices

    /** Police, discharged soldiers and the like ride free on every ticket, so the picker leaves them out. */
    fun ridesFree(profile: FareProfile) = isFree(profile.discounts.single) && isFree(profile.discounts.daily) && isFree(profile.discounts.monthly)

    /** Discounted on the monthly pass only: a single ride is full price, so the sheet says so. */
    fun hasMonthlyOnlyDiscount(profile: FareProfile) =
        profile.discounts.single == 0.0 && profile.discounts.daily == 0.0 && profile.discounts.monthly > 0

    /** "11.5 ₪", "5.75 ₪", "23 ₪". */
    fun formatPrice(price: Double): String {
        val amount = if (price == Math.floor(price) && !price.isInfinite()) price.toLong().toString()
        else String.format(Locale.US, "%.2f", price).removeSuffix("0")
        return "$amount ₪"
    }
}
