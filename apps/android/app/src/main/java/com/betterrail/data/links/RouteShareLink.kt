package com.betterrail.data.links

import com.betterrail.data.routes.RouteItem
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.Station
import com.betterrail.data.time.DateFormatting
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * A route's share link and the preview it unfurls into (RN route-share-link.ts). The link is the journey's page on the
 * website; its Open Graph image (`apps/web/src/lib/og/hero.ts`) is what chat apps show, so the share sheet draws it too.
 */
data class RouteShareLink(
    val url: String,
    /** The website only speaks Hebrew and English: every other app language gets the English page and picture */
    val isHebrew: Boolean,
    val originId: String,
    val origin: String,
    val destination: String,
    /** "Sunday 13 December" / "יום ראשון, 13 בדצמבר", the picture's caption */
    val date: String,
    /** "Tel Aviv - Savidor Center to Tel Aviv - HaShalom" / "מתל אביב - סבידור מרכז לתל אביב - השלום" */
    val routePhrase: String,
    /** `HH:mm`, always 24-hour like the picture */
    val departure: String,
    val arrival: String,
    /** "Origin → Destination" (← in Hebrew), the unfurled link's title line; in the page's language like the card */
    val title: String,
) {
    companion object {
        private val HEBREW_DATE = DateTimeFormatter.ofPattern("EEEE, d 'ב'MMMM", Locale.forLanguageTag("he-IL"))
        private val ENGLISH_DATE = DateTimeFormatter.ofPattern("EEEE d MMMM", Locale.UK)

        /** null unless both stations exist and differ */
        fun make(
            route: RouteItem,
            originId: String,
            destinationId: String,
            language: AppLanguage,
            station: (String) -> Station?,
        ): RouteShareLink? {
            val origin = station(originId) ?: return null
            val destination = station(destinationId) ?: return null
            if (originId == destinationId) return null
            val isHebrew = language == AppLanguage.Hebrew
            val pageLanguage = if (isHebrew) AppLanguage.Hebrew else AppLanguage.English
            val from = origin.name(pageLanguage)
            val to = destination.name(pageLanguage)
            return RouteShareLink(
                url = WebLinks.routeUrl(originId, destinationId, route.departureTime, pageLanguage, route.trainNumbers, route.viaStationId),
                isHebrew = isHebrew,
                originId = originId,
                origin = from,
                destination = to,
                date = dayDate(route.departureTime, isHebrew),
                routePhrase = if (isHebrew) "מ$from ל$to" else "$from to $to",
                departure = DateFormatting.time(route.departureTime),
                arrival = DateFormatting.time(route.arrivalTime),
                title = if (isHebrew) "$from ← $to" else "$from → $to",
            )
        }

        /** The web's `formatDayDate` (Intl, long weekday, day and month); timetable times are already Israel's clock */
        fun dayDate(time: LocalDateTime, hebrew: Boolean): String = time.format(if (hebrew) HEBREW_DATE else ENGLISH_DATE)
    }
}
