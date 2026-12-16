package com.betterrail.widget

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.preferences.core.MutablePreferences
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import java.time.ZonedDateTime

/** A placed widget's route and options, as the RN widget stored them. */
data class WidgetConfig(
    val originId: String,
    val destinationId: String,
    /** Kept for the RN format; names are looked up in the app language when drawing */
    val originName: String = "",
    val destinationName: String = "",
    val label: String = "",
    val allowRouteReversal: Boolean = true,
    val autoReverseRoute: Boolean = false,
    /** Epoch millis until which a tap overrides the morning/evening direction */
    val manualOverrideUntil: Long = 0,
    /** null: any number of changes; 0: direct only; 1: up to one change */
    val maxChanges: Int? = null,
)

/**
 * The per-widget keys of the RN widget's `widget_preferences` DataStore. Kept verbatim so widgets placed before the
 * upgrade keep their routes.
 */
object WidgetConfigKeys {
    fun originId(id: Int) = stringPreferencesKey("origin_id_$id")
    fun destinationId(id: Int) = stringPreferencesKey("destination_id_$id")
    fun originName(id: Int) = stringPreferencesKey("origin_name_$id")
    fun destinationName(id: Int) = stringPreferencesKey("destination_name_$id")
    fun label(id: Int) = stringPreferencesKey("label_$id")
    fun allowRouteReversal(id: Int) = booleanPreferencesKey("allow_route_reversal_$id")
    fun autoReverseRoute(id: Int) = booleanPreferencesKey("auto_reverse_route_$id")
    fun manualOverrideUntil(id: Int) = longPreferencesKey("manual_override_until_$id")
    fun maxChanges(id: Int) = intPreferencesKey("max_changes_$id")

    fun all(id: Int): List<Preferences.Key<*>> = listOf(
        originId(id), destinationId(id), originName(id), destinationName(id), label(id),
        allowRouteReversal(id), autoReverseRoute(id), manualOverrideUntil(id), maxChanges(id),
    )
}

/** The widget's config; null when it has no complete route. A value of the wrong type reads as missing, as RN's catch did. */
fun Preferences.widgetConfig(id: Int): WidgetConfig? {
    val values = asMap().mapKeys { it.key.name }
    fun string(key: Preferences.Key<String>) = values[key.name] as? String
    val origin = string(WidgetConfigKeys.originId(id)).orEmpty()
    val destination = string(WidgetConfigKeys.destinationId(id)).orEmpty()
    if (origin.isEmpty() || destination.isEmpty()) return null
    return WidgetConfig(
        originId = origin,
        destinationId = destination,
        originName = string(WidgetConfigKeys.originName(id)).orEmpty(),
        destinationName = string(WidgetConfigKeys.destinationName(id)).orEmpty(),
        label = string(WidgetConfigKeys.label(id)).orEmpty(),
        // RN read a missing flag as false, though new widgets were saved with it on
        allowRouteReversal = values[WidgetConfigKeys.allowRouteReversal(id).name] as? Boolean ?: false,
        autoReverseRoute = values[WidgetConfigKeys.autoReverseRoute(id).name] as? Boolean ?: false,
        manualOverrideUntil = values[WidgetConfigKeys.manualOverrideUntil(id).name] as? Long ?: 0L,
        maxChanges = values[WidgetConfigKeys.maxChanges(id).name] as? Int,
    )
}

fun MutablePreferences.putWidgetConfig(id: Int, config: WidgetConfig) {
    this[WidgetConfigKeys.originId(id)] = config.originId
    this[WidgetConfigKeys.destinationId(id)] = config.destinationId
    this[WidgetConfigKeys.originName(id)] = config.originName
    this[WidgetConfigKeys.destinationName(id)] = config.destinationName
    this[WidgetConfigKeys.label(id)] = config.label
    this[WidgetConfigKeys.allowRouteReversal(id)] = config.allowRouteReversal
    this[WidgetConfigKeys.autoReverseRoute(id)] = config.autoReverseRoute
    this[WidgetConfigKeys.manualOverrideUntil(id)] = config.manualOverrideUntil
    if (config.maxChanges != null) this[WidgetConfigKeys.maxChanges(id)] = config.maxChanges else remove(WidgetConfigKeys.maxChanges(id))
}

fun MutablePreferences.removeWidgetConfig(id: Int) = WidgetConfigKeys.all(id).forEach { remove(it) }

/** The morning/evening direction and its manual override (RN getEffectiveWidgetData / calculateNextWindowStart). */
object WidgetDirection {
    /** 13:00 until 01:00 is the way back */
    fun isEvening(hour: Int) = hour >= 13 || hour < 1

    /** The route the widget shows now: auto-reverse flips it in the evening, an active override flips it back. */
    fun effectiveRoute(config: WidgetConfig, now: ZonedDateTime): Pair<String, String> {
        if (!config.autoReverseRoute) return config.originId to config.destinationId
        val overridden = now.toInstant().toEpochMilli() < config.manualOverrideUntil
        return if (isEvening(now.hour) xor overridden) config.destinationId to config.originId else config.originId to config.destinationId
    }

    /** When the current morning or evening window ends. */
    fun nextWindowStart(now: ZonedDateTime): Long {
        val next = when {
            now.hour in 1..12 -> now.withHour(13)
            now.hour >= 13 -> now.plusDays(1).withHour(1)
            else -> now.withHour(1)
        }
        return next.withMinute(0).withSecond(0).withNano(0).toInstant().toEpochMilli()
    }

    /**
     * A tap on the stations. Auto-reverse toggles an override until the window ends; otherwise the stored route
     * itself swaps, as RN's "permanent swap" did.
     */
    fun reversed(config: WidgetConfig, now: ZonedDateTime): WidgetConfig = if (config.autoReverseRoute) {
        val active = now.toInstant().toEpochMilli() < config.manualOverrideUntil
        config.copy(manualOverrideUntil = if (active) 0L else nextWindowStart(now))
    } else {
        config.copy(
            originId = config.destinationId,
            destinationId = config.originId,
            originName = config.destinationName,
            destinationName = config.originName,
        )
    }
}

// An unreadable file (a write cut short) starts empty instead of failing every later edit
private val Context.widgetPreferences: DataStore<Preferences> by preferencesDataStore(
    name = "widget_preferences",
    corruptionHandler = ReplaceFileCorruptionHandler { emptyPreferences() },
)

/** Per-widget configuration, in the RN widget's DataStore and SharedPreferences so placed widgets survive the upgrade. */
class WidgetConfigStore(context: Context) {
    private val app = context.applicationContext
    private val store = app.widgetPreferences
    private val routeState = app.getSharedPreferences(ROUTE_STATE, Context.MODE_PRIVATE)

    val data: Flow<Preferences> = store.data.catch { emit(emptyPreferences()) }

    fun config(id: Int): Flow<WidgetConfig?> = data.map { it.widgetConfig(id) }.distinctUntilChanged()

    suspend fun get(id: Int): WidgetConfig? = data.first().widgetConfig(id)

    suspend fun save(id: Int, config: WidgetConfig) {
        store.edit { it.putWidgetConfig(id, config) }
    }

    /** Saves a route only when the widget has none yet (a launcher may have run the config screen first). */
    suspend fun saveIfMissing(id: Int, config: WidgetConfig): Boolean {
        var saved = false
        store.edit { if (it.widgetConfig(id) == null) { it.putWidgetConfig(id, config); saved = true } }
        return saved
    }

    suspend fun reverse(id: Int, now: ZonedDateTime) {
        store.edit { prefs ->
            val config = prefs.widgetConfig(id) ?: return@edit
            if (!config.allowRouteReversal) return@edit
            prefs.putWidgetConfig(id, WidgetDirection.reversed(config, now))
            // RN kept this flag next to the swapped route
            if (!config.autoReverseRoute) routeState.edit().putBoolean(reversedKey(id), !routeState.getBoolean(reversedKey(id), false)).apply()
        }
    }

    suspend fun delete(ids: Collection<Int>) {
        store.edit { prefs -> ids.forEach { prefs.removeWidgetConfig(it) } }
        routeState.edit().apply { ids.forEach { remove(reversedKey(it)) } }.apply()
    }

    suspend fun clearAll() {
        store.edit { it.clear() }
        routeState.edit().clear().commit()
    }

    private companion object {
        const val ROUTE_STATE = "widget_route_state"
        fun reversedKey(id: Int) = "widget_${id}_reversed"
    }
}
