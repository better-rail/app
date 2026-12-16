package com.betterrail.data.links

import com.betterrail.data.ride.route
import com.betterrail.data.ride.train
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.Station
import com.betterrail.data.time.IsraelTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDateTime

/** The shared page and its picture follow the website's language, not the app's */
class RouteShareLinkTest {
    private val stations = listOf(
        Station("3700", "תל אביב - סבידור מרכז", "Tel Aviv - Savidor Center", "Тель-Авив - Центр", "تل أبيب - المركز"),
        Station("4600", "תל אביב - השלום", "Tel Aviv - HaShalom", "Тель-Авив - ха-Шалом", "تل أبيب - هشالوم"),
    ).associateBy { it.id }

    private fun millis(time: LocalDateTime) = time.atZone(IsraelTime.zone).toInstant().toEpochMilli()

    private val trip = route(
        listOf(train(101, 3700, 4600, millis(LocalDateTime.of(2026, 12, 13, 9, 30)), millis(LocalDateTime.of(2026, 12, 13, 9, 41)), emptyList())),
    )

    @Test
    fun `other app languages share the English page and preview`() {
        val link = RouteShareLink.make(trip, "3700", "4600", AppLanguage.Russian, stations::get)!!
        assertEquals("https://better-rail.co.il/en/routes/3700/4600?date=2026-12-13&time=09%3A30&trip=101", link.url)
        assertEquals(false, link.isHebrew)
        assertEquals("Tel Aviv - Savidor Center to Tel Aviv - HaShalom", link.routePhrase)
        assertEquals("Tel Aviv - Savidor Center → Tel Aviv - HaShalom", link.title)
        assertEquals("Tel Aviv - Savidor Center", RouteShareLink.make(trip, "3700", "4600", AppLanguage.Arabic, stations::get)!!.origin)
    }

    @Test
    fun `a Hebrew app shares the Hebrew page`() {
        val link = RouteShareLink.make(trip.copy(viaStationId = "4600"), "3700", "4600", AppLanguage.Hebrew, stations::get)!!
        assertEquals("https://better-rail.co.il/routes/3700/4600?date=2026-12-13&time=09%3A30&trip=101&viaStation=4600", link.url)
        assertEquals("מתל אביב - סבידור מרכז לתל אביב - השלום", link.routePhrase)
        assertEquals("09:30", link.departure)
    }

    @Test
    fun `no link without two known, different stations`() {
        assertNull(RouteShareLink.make(trip, "3700", "9999", AppLanguage.English, stations::get))
        assertNull(RouteShareLink.make(trip, "3700", "3700", AppLanguage.English, stations::get))
    }
}
