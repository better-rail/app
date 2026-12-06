package com.betterrail.data.links

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.net.URI
import java.net.URLDecoder

/** What an app link asks for (RN use-deep-linking.ts and +native-intent.tsx), before its stations are checked. */
sealed interface AppLink {
    /** A widget tap: that route's list at "now". `family` is the widget kind, for analytics. */
    data class WidgetRoute(val originId: String, val destinationId: String, val family: String?) : AppLink

    /** A favorite route's home-screen shortcut: that route's list at "now". */
    data class ShortcutRoute(val originId: String, val destinationId: String) : AppLink

    /** The live ride's notification or Live Activity: the ride in progress. */
    data object LiveRide : AppLink
}

object AppLinks {
    /** The action the RN app's shortcuts (react-native-quick-actions-shortcuts) launch with. */
    const val LEGACY_SHORTCUT_ACTION = "com.react_native_shortcuts.action.SHORTCUT"
    const val LEGACY_SHORTCUT_EXTRA = "shortcutItem"
    const val SHORTCUT_ACTION = "com.betterrail.action.FAVORITE_ROUTE"
    const val EXTRA_ORIGIN_ID = "originId"
    const val EXTRA_DESTINATION_ID = "destinationId"

    private val WIDGET_HOST = Regex("^(modern_)?widget\\w*$", RegexOption.IGNORE_CASE)
    private val STATION_ID = Regex("^\\d{1,6}$")

    /** The Android widgets' link hosts, by widget kind (RN ANDROID_WIDGET_TYPE_FAMILIES). */
    private val FAMILIES = mapOf("modern_widget2x2" to "compact", "modern_widget4x2" to "wide", "modern_widget4x3" to "large")

    /** The families RN's links carry (RN widget-helpers: Android's and iOS's) */
    private val KNOWN_FAMILIES = FAMILIES.values + setOf("small", "medium", "extraLargePortrait")

    /**
     * `betterrail://modern_widget4x2?originId=…&destinationId=…`, `widget://…` and `betterrail://liveactivity`; anything
     * else, or a widget link without two valid stations, is null.
     */
    fun parse(url: String): AppLink? {
        val uri = runCatching { URI(url.trim()) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase(java.util.Locale.ROOT) ?: return null
        val host = uri.rawAuthority?.lowercase(java.util.Locale.ROOT).orEmpty()
        val isWidget = scheme == "widget" || (scheme == "betterrail" && WIDGET_HOST.matches(host))
        val isLive = scheme == "liveactivity" || (scheme == "betterrail" && host == "liveactivity")
        return when {
            isWidget -> {
                val params = query(uri.rawQuery)
                route(params["originId"], params["destinationId"]) { o, d -> AppLink.WidgetRoute(o, d, params["family"]?.takeIf { it in KNOWN_FAMILIES } ?: FAMILIES[host]) }
            }
            isLive -> AppLink.LiveRide
            else -> null
        }
    }

    /** A shortcut published by this app (extras), or by the RN app (a bundle with the route as JSON text). */
    fun shortcut(action: String?, originId: String?, destinationId: String?, legacyData: String?): AppLink.ShortcutRoute? = when (action) {
        SHORTCUT_ACTION -> route(originId, destinationId) { o, d -> AppLink.ShortcutRoute(o, d) }
        LEGACY_SHORTCUT_ACTION -> legacyData?.let { data ->
            val json = runCatching { Json.parseToJsonElement(data) as? JsonObject }.getOrNull()
            fun field(name: String) = (json?.get(name) as? JsonPrimitive)?.content
            route(field("originId"), field("destinationId")) { o, d -> AppLink.ShortcutRoute(o, d) }
        }
        else -> null
    }

    private fun <T> route(originId: String?, destinationId: String?, make: (String, String) -> T): T? {
        if (originId == null || destinationId == null) return null
        if (!STATION_ID.matches(originId) || !STATION_ID.matches(destinationId) || originId == destinationId) return null
        return make(originId, destinationId)
    }

    private fun query(raw: String?): Map<String, String> = raw.orEmpty().split('&').filter { it.isNotEmpty() }.associate { pair ->
        val name = pair.substringBefore('=')
        val value = if ('=' in pair) pair.substringAfter('=') else ""
        decode(name) to decode(value)
    }

    private fun decode(text: String) = runCatching { URLDecoder.decode(text, "UTF-8") }.getOrDefault(text)
}
