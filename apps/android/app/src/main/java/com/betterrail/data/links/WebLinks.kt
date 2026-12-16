package com.betterrail.data.links

import com.betterrail.data.stations.AppLanguage
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.ResolverStyle

/** better-rail.co.il links (RN web-links.ts): opening a shared routes page in the app, and building one. */
object WebLinks {
    const val WEBSITE_ORIGIN = "https://better-rail.co.il"
    private val ROUTE_PATH = Regex("^(?:/en)?/routes/(\\d+)/(\\d+)/?$")
    private val DATE = DateTimeFormatter.ofPattern("uuuu-MM-dd").withResolverStyle(ResolverStyle.STRICT)
    private val CLOCK = DateTimeFormatter.ofPattern("HH:mm").withResolverStyle(ResolverStyle.STRICT)

    data class WebsiteRoute(
        val originId: String,
        val destinationId: String,
        /** Israel wall-clock */
        val time: LocalDateTime,
        /** Train numbers joined with "-" */
        val trip: String? = null,
        val viaStationId: String? = null,
    )

    // OkHttp's parser follows the WHATWG URL rules RN's `new URL()` uses: case-insensitive scheme and host, the
    // default port read as none, and raw characters in the query accepted
    private fun parse(url: String): HttpUrl? = url.trim().toHttpUrlOrNull()

    fun isWebsiteUrl(url: String): Boolean {
        val parsed = parse(url) ?: return false
        return parsed.isHttps && parsed.port == 443 && !hasExplicitOtherPort(url) && (parsed.host == "better-rail.co.il" || parsed.host == "www.better-rail.co.il")
    }

    /** WHATWG drops ":443" on https, so only a different port rules a link out. */
    private fun hasExplicitOtherPort(url: String): Boolean =
        Regex("^https://[^/?#]*:(\\d+)", RegexOption.IGNORE_CASE).find(url.trim())?.groupValues?.get(1)?.let { it.toIntOrNull() != 443 } ?: false

    /** A routes page link's stations and time; a missing or invalid date or time is "now" in Israel. */
    fun parseRouteUrl(url: String, now: LocalDateTime): WebsiteRoute? {
        if (!isWebsiteUrl(url)) return null
        val parsed = parse(url) ?: return null
        val match = ROUTE_PATH.find(parsed.encodedPath) ?: return null
        val params = parsed.queryParameterNames.associateWith { parsed.queryParameter(it).orEmpty() }
        val date = params["date"] ?: now.format(DATE)
        val clock = params["time"] ?: now.format(CLOCK)
        val time = runCatching { LocalDateTime.of(LocalDate.parse(date, DATE), LocalTime.parse(clock, CLOCK)) }.getOrNull()
            ?: now
        return WebsiteRoute(
            originId = match.groupValues[1],
            destinationId = match.groupValues[2],
            time = time,
            trip = params["trip"]?.takeIf { Regex("^\\d+(?:-\\d+)*$").matches(it) },
            viaStationId = params["viaStation"]?.takeIf { Regex("^\\d+$").matches(it) },
        )
    }

    fun homeUrl(language: AppLanguage) = if (language == AppLanguage.Hebrew) "$WEBSITE_ORIGIN/" else "$WEBSITE_ORIGIN/en"

    fun routeUrl(
        originId: String,
        destinationId: String,
        time: LocalDateTime,
        language: AppLanguage,
        trainNumbers: List<Int> = emptyList(),
        viaStationId: String? = null,
    ): String {
        val prefix = if (language == AppLanguage.Hebrew) "" else "/en"
        // URLSearchParams escapes the colon
        val params = buildList {
            add("date=${time.format(DATE)}")
            add("time=${time.format(CLOCK).replace(":", "%3A")}")
            if (trainNumbers.isNotEmpty()) add("trip=${trainNumbers.joinToString("-")}")
            if (viaStationId != null) add("viaStation=$viaStationId")
        }
        return "$WEBSITE_ORIGIN$prefix/routes/$originId/$destinationId?${params.joinToString("&")}"
    }

}
