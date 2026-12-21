package com.betterrail.data.buses

import com.betterrail.data.stations.AppLanguage
import java.net.URLEncoder

/** A transit app a stop or a line can be opened in. [id] is what the rider's choice is saved as (iOS's raw values). */
enum class TransitApp(val id: String, val packageName: String) {
    Moovit("moovit", "com.tranzmate"),
    BusNearby("busNearby", "com.mosko.bus"),
    GoogleMaps("googleMaps", "com.google.android.apps.maps"),
    Egg("egg", "com.egged.egg"),
    RavPass("ravPass", "co.hopon.client");

    /** Its links only reach its front door, so the installed app is launched rather than given one of them */
    val hasOnlyHomeLink: Boolean get() = this == Egg || this == RavPass

    companion object {
        fun fromId(id: String?): TransitApp? = entries.firstOrNull { it.id == id }
    }
}

/** How the "open in transit app" pill presents itself for the apps installed on the phone (iOS: `TransitAppPicker`). */
sealed interface TransitAppPicker {
    /** None of the supported apps are installed: hide the pill. */
    data object Hidden : TransitAppPicker

    /** Exactly one app is installed: a direct button with no dropdown menu. */
    data class Direct(val app: TransitApp) : TransitAppPicker

    /** Multiple apps are installed, with the rider's preferred one (if still installed) ready on the button. */
    data class Menu(val preferred: TransitApp?, val apps: List<TransitApp>) : TransitAppPicker

    companion object {
        fun resolve(installed: List<TransitApp>, preferred: TransitApp?): TransitAppPicker = when (installed.size) {
            0 -> Hidden
            1 -> Direct(installed[0])
            else -> Menu(preferred?.takeIf { it in installed }, installed)
        }
    }
}

/**
 * Links that open a bus stop or a line in other apps, as far as each app allows (checked December 2026):
 * - Bus Nearby opens a line by the Ministry of Transport's route id. Its stop pages go by GTFS `stop_id`, which the
 *   server doesn't have, so a stop opens its map there.
 * - Moovit and Google Maps have no link for a line or a stop: a stop opens its place, and a line a trip from the stop
 *   to where the line ends.
 * - Egged's egg and HopOn Rav-Pass have no public link for either: their link opens the app, or its website.
 *
 * Each answer lists the links to try in order: an app's own scheme first, then the web link that stands in when the
 * app isn't installed. The same links as iOS's `BusLinks`; opening them is the UI's (`ui/buses/BusesSheet.kt`).
 */
object BusLinks {
    /** What Moovit asks its partners to sign their links with */
    private const val MOOVIT_PARTNER = "betterrail"


    fun stop(stop: BusStop, app: TransitApp, language: AppLanguage): List<String> {
        if (!stop.hasLocation) return home(app)
        val place = "${stop.lat},${stop.lon}"
        return when (app) {
            TransitApp.Moovit -> listOf(
                url("moovit://nearby", "lat" to "${stop.lat}", "lon" to "${stop.lon}", "partner_id" to MOOVIT_PARTNER),
                moovitWeb(stop.name, stop.lat, stop.lon, language),
            )
            TransitApp.BusNearby -> listOf("https://busnearby.co.il/@$place,18")
            TransitApp.GoogleMaps -> listOf(url("https://www.google.com/maps/search/", "api" to "1", "query" to place))
            TransitApp.Egg, TransitApp.RavPass -> home(app)
        }
    }

    /** [stop] is where the line leaves from; null for a saved line that isn't running. */
    fun line(line: BusLine, stop: BusStop?, app: TransitApp, language: AppLanguage): List<String> {
        val fallback = if (stop != null) BusLinks.stop(stop, app, language) else home(app)
        val first = line.departures.firstOrNull()
        val endLat = first?.destinationLat
        val endLon = first?.destinationLon
        return when (app) {
            TransitApp.BusNearby -> {
                val routeId = first?.routeId
                if (routeId.isNullOrEmpty()) fallback else listOf("https://busnearby.co.il/route/1:$routeId")
            }
            TransitApp.Moovit -> {
                if (stop == null || !stop.hasLocation || endLat == null || endLon == null) return fallback
                listOf(
                    url(
                        "moovit://directions",
                        "dest_lat" to "$endLat", "dest_lon" to "$endLon", "dest_name" to line.destination,
                        "orig_lat" to "${stop.lat}", "orig_lon" to "${stop.lon}", "orig_name" to stop.name,
                        "auto_run" to "true", "partner_id" to MOOVIT_PARTNER,
                    ),
                    moovitWeb(line.destination, endLat, endLon, language),
                )
            }
            TransitApp.GoogleMaps -> {
                if (stop == null || !stop.hasLocation || endLat == null || endLon == null) return fallback
                listOf(
                    url(
                        "https://www.google.com/maps/dir/",
                        "api" to "1", "origin" to "${stop.lat},${stop.lon}", "destination" to "$endLat,$endLon", "travelmode" to "transit",
                    ),
                )
            }
            TransitApp.Egg, TransitApp.RavPass -> home(app)
        }
    }

    /** The app itself, for one with nothing more specific to open */
    private fun home(app: TransitApp): List<String> = listOf(
        when (app) {
            TransitApp.Moovit -> "https://moovit.com/"
            TransitApp.BusNearby -> "https://busnearby.co.il/"
            TransitApp.GoogleMaps -> "https://www.google.com/maps/"
            TransitApp.Egg -> "https://egg.hopon.co/"
            TransitApp.RavPass -> "https://app.ravpass.co.il/"
        },
    )

    /** Moovit's website planning a trip to a place, for a phone without the app */
    private fun moovitWeb(name: String, lat: Double, lon: Double, language: AppLanguage): String = url(
        "https://moovit.com/",
        "to" to name, "tll" to "${lat}_$lon", "metroId" to "1", "lang" to (if (language == AppLanguage.Hebrew) "he" else "en"),
    )

    /** The link with its query, in the order written */
    private fun url(base: String, vararg query: Pair<String, String>): String =
        base + "?" + query.joinToString("&") { (name, value) -> "$name=${encode(value)}" }

    /** Percent-encoded as iOS's links are: a space is %20, and the comma between coordinates stays */
    private fun encode(value: String): String = URLEncoder.encode(value, "UTF-8").replace("+", "%20").replace("%2C", ",")
}
