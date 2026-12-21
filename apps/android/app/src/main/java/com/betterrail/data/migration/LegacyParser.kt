package com.betterrail.data.migration

import com.betterrail.data.prefs.AppFlags
import com.betterrail.data.ride.AlarmStop
import com.betterrail.data.ride.ArrivalAlarm
import com.betterrail.data.prefs.AppSettings
import com.betterrail.data.prefs.FavoriteRoute
import com.betterrail.data.prefs.Favorites
import com.betterrail.data.prefs.PlannedStation
import com.betterrail.data.prefs.RecentSearchEntry
import com.betterrail.data.prefs.RecentSearches
import com.betterrail.data.prefs.RecurringRide
import com.betterrail.data.prefs.RecurringRidesData
import com.betterrail.data.prefs.RideData
import com.betterrail.data.prefs.RoutePlan
import com.betterrail.data.prefs.StationAlert
import com.betterrail.data.prefs.UserData
import com.betterrail.data.prefs.Voucher
import com.betterrail.data.prefs.VouchersData
import com.betterrail.data.prefs.storeJson
import com.betterrail.data.status.DAY_TYPES
import com.betterrail.ui.theme.AccentThemes
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

/** Every store parsed from the RN app; a store is null when it was absent or unreadable (then it's in [unreadable]). */
data class LegacySnapshot(
    val routePlan: RoutePlan? = null,
    val recentSearches: RecentSearches? = null,
    val favorites: Favorites? = null,
    val settings: AppSettings? = null,
    val ride: RideData? = null,
    val user: UserData? = null,
    val vouchers: VouchersData? = null,
    val recurringRides: RecurringRidesData? = null,
    val flags: AppFlags = AppFlags(),
    /**
     * Stores (by their import name) that were present but couldn't be read: they stay pending, so the importer never
     * takes them for empty. A present `root` that isn't a JSON object makes every store in it unreadable.
     */
    val unreadable: Set<String> = emptySet(),
)

/**
 * Parses the RN app's AsyncStorage `root` blob and loose keys, mirroring each store's `hydrate*` rules.
 * Lenient within a store (unknown keys are ignored, fields fall back to defaults) and one broken store never blocks the
 * others; but a store that can't be read as a whole, or a list entry that can't be decoded where dropping it would lose
 * the rider's data (recurring rides, vouchers), makes that store unreadable rather than shorter.
 */
object LegacyParser {
    // The arrival alarm sounds `settings.ts` accepts
    private val alarmSounds = setOf("default", "road", "wedding", "sleepy", "snooze", "morning", "cancan", "squeaky")
    private const val TRAIN_INFO_PROMPT_SEARCH_THRESHOLD = 2
    private const val KEEP_VOUCHER_AFTER_ARRIVAL_MS = 24 * 60 * 60 * 1000L

    /**
     * @param israelNowMillis Israel's wall clock read in the device zone, as the RN `israelNow()` returns it
     * @param israelNow the same moment as a local date-time, for recurring rides' "HH:mm" comparisons
     */
    fun parse(
        rootJson: String?,
        plainKeys: Map<String, String?>,
        nativePrefs: Map<String, String?>,
        israelNowMillis: Long,
        israelNow: LocalDateTime,
    ): LegacySnapshot {
        val parsedRoot = rootJson?.let { runCatching { Json.parseToJsonElement(it) }.getOrNull() }
        val rootUnreadable = rootJson != null && parsedRoot !is JsonObject
        val root = parsedRoot as? JsonObject ?: JsonObject(emptyMap())
        val unreadable = mutableSetOf<String>()
        if (rootUnreadable) unreadable += ROOT_STORES.values

        fun <T> store(key: String, parser: (JsonObject) -> T): T? {
            val node = root[key]
            if (node == null || node is JsonNull) return null
            val name = ROOT_STORES.getValue(key)
            if (node !is JsonObject) return null.also { unreadable += name }
            return runCatching { parser(node) }.onFailure { unreadable += name }.getOrNull()
        }

        return LegacySnapshot(
            routePlan = store("routePlan", ::parseRoutePlan),
            recentSearches = store("recentSearches", ::parseRecentSearches),
            favorites = store("favoriteRoutes", ::parseFavorites),
            settings = store("settings", ::parseSettings),
            ride = store("ride", ::parseRide),
            user = store("user", ::parseUser),
            vouchers = store("vouchers") { parseVouchers(it, israelNowMillis) },
            recurringRides = store("recurringRides") { parseRecurringRides(it, israelNow) },
            flags = parseFlags(plainKeys, nativePrefs),
            unreadable = unreadable,
        )
    }

    /** The `root` blob's stores, by their key there, with the name the importer and its bookkeeping use */
    val ROOT_STORES = mapOf(
        "routePlan" to "routePlan", "recentSearches" to "recentSearches", "favoriteRoutes" to "favorites", "settings" to "settings",
        "ride" to "ride", "user" to "user", "vouchers" to "vouchers", "recurringRides" to "recurringRides",
    )

    // -- helpers ------------------------------------------------------------

    private fun JsonElement?.str(): String? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.let {
        if (it.isString) it.content else it.content
    }
    private fun JsonElement?.bool(): Boolean? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull
    private fun JsonElement?.long(): Long? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.let { it.longOrNull ?: it.doubleOrNull?.toLong() }
    private fun JsonElement?.int(): Int? = long()?.toInt()
    private fun JsonElement?.double(): Double? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
    private fun JsonElement?.array(): JsonArray? = this as? JsonArray

    /** A list where losing entries loses the rider's data: absent or null is empty, any other non-list is unreadable */
    private fun JsonElement?.strictArray(field: String): JsonArray = when (this) {
        null, is JsonNull -> JsonArray(emptyList())
        is JsonArray -> this
        else -> throw IllegalArgumentException("$field isn't a list")
    }
    private fun JsonElement?.obj(): JsonObject? = this as? JsonObject
    private fun JsonElement?.orNull(): JsonElement? = if (this == null || this is JsonNull) null else this

    /** A plain AsyncStorage value is JSON-encoded (`"he"` with quotes); fall back to the raw text. */
    fun decodePlain(raw: String?): JsonElement? =
        raw?.let { runCatching { Json.parseToJsonElement(it) }.getOrElse { JsonPrimitive(raw) } }

    // -- stores -------------------------------------------------------------

    private fun station(node: JsonElement?): PlannedStation? = node.obj()?.get("id").str()?.let(::PlannedStation)

    fun parseRoutePlan(node: JsonObject) = RoutePlan(origin = station(node["origin"]), destination = station(node["destination"]))

    fun parseRecentSearches(node: JsonObject) = RecentSearches(
        entries = node["entries"].array().orEmpty().mapNotNull { entry ->
            val o = entry.obj() ?: return@mapNotNull null
            val id = o["id"].str() ?: return@mapNotNull null
            RecentSearchEntry(id, o["updatedAt"].long() ?: 0L)
        },
    )

    fun parseFavorites(node: JsonObject) = Favorites(
        routes = node["routes"].array().orEmpty().mapNotNull { entry ->
            val o = entry.obj() ?: return@mapNotNull null
            val originId = o["originId"].str() ?: return@mapNotNull null
            val destinationId = o["destinationId"].str() ?: return@mapNotNull null
            FavoriteRoute(
                id = o["id"].str() ?: "$originId$destinationId",
                originId = originId,
                destinationId = destinationId,
                label = o["label"].str()?.takeIf { it.isNotEmpty() },
            )
        },
    )

    fun parseSettings(node: JsonObject): AppSettings {
        // Old "hideCollectorTrains" becomes hideSlowTrains, unless the new key is already there
        val hideSlow = if (!node.containsKey("hideSlowTrains")) node["hideCollectorTrains"].bool() else node["hideSlowTrains"].bool()
        val count = node["trainSearchCount"].double()
        val trainSearchCount = if (count != null && count == Math.floor(count) && count >= 0 && count <= 9007199254740991.0) {
            minOf(count.toInt(), TRAIN_INFO_PROMPT_SEARCH_THRESHOLD)
        } else {
            0
        }
        // The retired fares feature stored 1 for "general", an id the rail API never lists
        val profile = node["profileCode"].int()?.takeIf { it != 1 } ?: 0
        val colorScheme = node["colorScheme"].str()?.takeIf { it in setOf("automatic", "light", "dark") } ?: "automatic"
        // The RN app's special themes (neon, pixel, …) aren't shipped natively, so they become the classic look
        val accent = AccentThemes.resolve(node["accentTheme"].str())
        return AppSettings(
            seenUrgentMessagesIds = node["seenUrgentMessagesIds"].array().orEmpty().mapNotNull { it.int() },
            profileCode = profile,
            totalTip = node["totalTip"].double() ?: 0.0,
            recordedTipTransactionIds = node["recordedTipTransactionIds"].array().orEmpty().mapNotNull { it.str() },
            showRouteCardHeader = node["showRouteCardHeader"].bool() ?: false,
            colorScheme = colorScheme,
            accentTheme = accent,
            showThemeBackground = node["showThemeBackground"].bool() ?: false,
            hideSlowTrains = hideSlow ?: false,
            maxChanges = node["maxChanges"].int()?.takeIf { it == 0 || it == 1 },
            trainSearchCount = trainSearchCount,
            seenTrainInfoPrompt = node["seenTrainInfoPrompt"].bool() ?: false,
            arrivalAlarmSound = node["arrivalAlarmSound"].str()?.takeIf { it in alarmSounds } ?: "default",
            stationAlerts = parseStationAlerts(node),
            // RN `normalizeRegisteredToken`: an older build's `stationAlertsRegistered: true` kept no token ("": unknown)
            stationAlertsToken = node["stationAlertsToken"].str() ?: if (node["stationAlertsRegistered"].bool() == true) "" else null,
        )
    }

    /**
     * RN `normalizeStationAlerts` (iOS LegacyParser.stationAlerts): the alerts as persisted, dropping anything malformed
     * and a station's second entry; an empty set of lines or days means every one. The old per-station list
     * (`stationsNotifications`) migrates to every line, always.
     */
    private fun parseStationAlerts(node: JsonObject): List<StationAlert> {
        val stored = node["stationAlerts"].array()
        val alerts = stored?.mapNotNull { item ->
            val alert = item.obj() ?: return@mapNotNull null
            val stationId = alert["stationId"].str() ?: return@mapNotNull null
            StationAlert(
                stationId = stationId,
                lineIds = alert["lineIds"].array()?.mapNotNull { it.str() }?.ifEmpty { null },
                dayTypes = alert["dayTypes"].array()?.mapNotNull { day -> day.str()?.takeIf { key -> DAY_TYPES.any { it.key == key } } }?.ifEmpty { null },
            )
        } ?: node["stationsNotifications"].array().orEmpty().mapNotNull { it.str()?.let(::StationAlert) }
        return alerts.distinctBy { it.stationId }
    }

    /** The ride's id and route aren't imported: the native prefs the RN app kept alongside are the live copy. */
    fun parseRide(node: JsonObject) = RideData(
        rideCount = node["rideCount"].int() ?: 0,
        // A saved alarm that can't be read fails the store: imported without it, the device's real alarm would be cancelled
        arrivalAlarm = node["arrivalAlarm"].orNull()?.let { parseArrivalAlarm(it.obj() ?: throw IllegalArgumentException("arrivalAlarm")) ?: throw IllegalArgumentException("arrivalAlarm") },
        arrivalAlarmStops = node["arrivalAlarmStops"].array()?.mapNotNull { it.int() },
        arrivalAlarmRangStops = node["arrivalAlarmRangStops"].array().orEmpty().mapNotNull { it.int() },
        pendingArrivalAlarmRemoval = node["pendingArrivalAlarmRemoval"].str(),
        arrivalAlarmFullScreenPrompted = node["arrivalAlarmFullScreenPrompted"].bool() ?: false,
    )

    /** An alarm missing its ids or stops can't be matched to the device's, so it's dropped. */
    private fun parseArrivalAlarm(node: JsonObject): ArrivalAlarm? {
        val stops = node["stops"].array().orEmpty().mapNotNull { stop ->
            val o = stop.obj() ?: return@mapNotNull null
            AlarmStop(o["train"].int() ?: return@mapNotNull null, o["fireDate"].long() ?: return@mapNotNull null)
        }
        return ArrivalAlarm(
            rideId = node["rideId"].str() ?: return null,
            alarmId = node["alarmId"].str() ?: return null,
            leadMinutes = node["leadMinutes"].int() ?: return null,
            stops = stops.ifEmpty { return null },
            sound = node["sound"].str()?.takeIf { it in alarmSounds },
        )
    }

    fun parseUser(node: JsonObject) = UserData(disableTelemetry = node["disableTelemetry"].bool())

    /** Vouchers are kept a day past arrival, then dropped, as `hydrateVouchersStore` does. */
    fun parseVouchers(node: JsonObject, israelNowMillis: Long): VouchersData {
        val cutoff = israelNowMillis - KEEP_VOUCHER_AFTER_ARRIVAL_MS
        // A ticket that can't be decoded fails the store, rather than disappearing from it
        val vouchers = node["vouchers"].strictArray("vouchers").map { storeJson.decodeFromJsonElement(Voucher.serializer(), it) }
        return VouchersData(vouchers = vouchers.filter { it.arrivalTime > cutoff }, phone = node["phone"].str() ?: "")
    }

    /** One-time rides whose train left are dropped, as `hydrateRecurringRidesStore` does. */
    fun parseRecurringRides(node: JsonObject, israelNow: LocalDateTime): RecurringRidesData {
        // A ride that can't be decoded fails the store: a shorter list would sync as the rider removing it
        val rides = node["rides"].strictArray("rides").map { storeJson.decodeFromJsonElement(RecurringRide.serializer(), it) }
        // Kept a few hours past departure (unlike RN), so an auto-start still on its way finds its ride
        return RecurringRidesData(rides.filterNot { com.betterrail.data.recurring.isExpiredOneTimeRide(it, israelNow) })
    }

    fun parseFlags(plain: Map<String, String?>, nativePrefs: Map<String, String?>): AppFlags {
        fun value(key: String) = decodePlain(plain[key])
        val language = value("appLanguage").str()?.takeIf { it in setOf("he", "en", "ar", "ru") }
        return AppFlags(
            appLanguage = language,
            telemetryDisabled = value("telemetry_disabled").bool(),
            lastInAppReview = value("lastInAppReview").str(),
            appInstallDate = value("appInstallDate").str(),
            deviceLastSync = value("device_last_sync").orNull(),
            posthogUserProperties = value("posthog_user_properties").orNull(),
            posthogState = value(".posthog-rn.json").orNull(),
            // The ride itself stays in those preferences, which the native ride reads; only the locale is imported
            nativeUserLocale = nativePrefs["userLocale"],
        )
    }
}
