package com.betterrail.data.telemetry

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** The flags PostHog sent last, with their payloads. Before any arrived, `loaded` is false. */
data class FlagSnapshot(
    val loaded: Boolean = false,
    val values: Map<String, Any> = emptyMap(),
    val payloads: Map<String, Any> = emptyMap(),
) {
    /**
     * posthog-react-native's `getFeatureFlag`: unknown (null) until flags load, then `false` for a flag the response
     * didn't hold, so a missing flag reads as off.
     */
    fun value(key: String): Any? = if (!loaded) null else values[key] ?: false

    fun payload(key: String): Any? = payloads[key]

    /** `useFeatureFlag(key)` used as a boolean: on for `true` or a variant name. */
    fun isOn(key: String): Boolean = when (val value = value(key)) {
        is Boolean -> value
        is String -> value.isNotEmpty()
        else -> false
    }
}

object FlagKeys {
    const val JERUSALEM_VOUCHERS = "jerusalem-vouchers"
    const val FORCE_APP_UPDATE = "force-app-update"
    const val SHOW_TRAIN_INFO_PROMPT = "show-train-info-prompt"
}

/** The app's feature flags; release builds fill them from PostHog, debug builds keep the defaults (or the debug overrides). */
object FeatureFlags {
    private val snapshot = MutableStateFlow(FlagSnapshot())
    val state: StateFlow<FlagSnapshot> = snapshot.asStateFlow()

    internal fun publish(value: FlagSnapshot) {
        snapshot.value = value
    }

    /**
     * The flags after a load: a failed load that brought nothing keeps what was known (a launch offline mustn't read
     * as "every flag off"); a load that answered replaces it, so a flag it lacks reads false from then on.
     */
    fun afterLoad(previous: FlagSnapshot, loaded: FlagSnapshot, errorsLoading: Boolean): FlagSnapshot =
        if (errorsLoading && loaded.values.isEmpty()) previous else loaded

    /** A snapshot as stored between launches; payloads keep their text only. */
    fun encode(snapshot: FlagSnapshot): String = JsonObject(
        mapOf(
            "values" to JsonObject(snapshot.values.mapValues { (_, v) -> if (v is Boolean) JsonPrimitive(v) else JsonPrimitive(v.toString()) }),
            "payloads" to JsonObject(snapshot.payloads.mapValues { (_, v) -> JsonPrimitive(v.toString()) }),
        ),
    ).toString()

    fun decode(text: String): FlagSnapshot? = runCatching {
        val root = Json.parseToJsonElement(text) as JsonObject
        val values = (root["values"] as JsonObject).mapValues { (_, v) -> (v as JsonPrimitive).let { it.booleanOrNull ?: it.content } as Any }
        val payloads = (root["payloads"] as JsonObject).mapValues { (_, v) -> (v as JsonPrimitive).content as Any }
        FlagSnapshot(loaded = true, values = values, payloads = payloads)
    }.getOrNull()

    /** RN use-vouchers-enabled.ts: on unless the flag evaluates to false, which a missing flag does once flags loaded. */
    fun vouchersEnabled(flags: FlagSnapshot): Boolean = flags.value(FlagKeys.JERUSALEM_VOUCHERS) != false

    /** RN use-force-update.ts: the flag's payload is the lowest version that may run. */
    fun isUpdateRequired(flags: FlagSnapshot, currentVersion: String): Boolean {
        val minimum = payloadString(flags.payload(FlagKeys.FORCE_APP_UPDATE)) ?: return false
        return isVersionBelow(currentVersion, minimum)
    }

    /** A payload PostHog may hand over as the JSON text of a string ("\"4.2.0\"") or as the string itself. */
    fun payloadString(payload: Any?): String? {
        val text = (payload as? String)?.trim() ?: return null
        val unquoted = if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) text.substring(1, text.length - 1) else text
        return unquoted.ifEmpty { null }
    }

    /** Dotted numeric comparison; a part that isn't a number (e.g. "0-compose") reads as its leading digits. */
    fun isVersionBelow(current: String, minimum: String): Boolean {
        fun parts(version: String) = version.split(".").map { part -> part.takeWhile(Char::isDigit).toIntOrNull() ?: 0 }
        val currentParts = parts(current)
        val minimumParts = parts(minimum)
        for (i in 0 until maxOf(currentParts.size, minimumParts.size)) {
            val c = currentParts.getOrElse(i) { 0 }
            val m = minimumParts.getOrElse(i) { 0 }
            if (c < m) return true
            if (c > m) return false
        }
        return false
    }

    /** Debug overrides as `key=value;…`: true/false set the flag, anything else turns it on with that payload. */
    fun parseOverrides(text: String): FlagSnapshot {
        val values = mutableMapOf<String, Any>()
        val payloads = mutableMapOf<String, Any>()
        text.split(';', ',').map(String::trim).filter { it.contains('=') }.forEach { entry ->
            val key = entry.substringBefore('=').trim()
            when (val value = entry.substringAfter('=').trim()) {
                "true" -> values[key] = true
                "false" -> values[key] = false
                else -> {
                    values[key] = true
                    payloads[key] = value
                }
            }
        }
        return FlagSnapshot(loaded = true, values = values, payloads = payloads)
    }
}
