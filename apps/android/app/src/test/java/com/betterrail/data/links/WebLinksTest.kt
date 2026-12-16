package com.betterrail.data.links

import com.betterrail.data.stations.AppLanguage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime

/** RN web-links.test.ts */
class WebLinksTest {
    private val now = LocalDateTime.of(2026, 12, 3, 8, 15, 30)

    @Test
    fun `recognizes better-rail links only`() {
        assertTrue(WebLinks.isWebsiteUrl("https://better-rail.co.il"))
        assertTrue(WebLinks.isWebsiteUrl("https://www.better-rail.co.il/en/routes/3700/4600"))
        assertFalse(WebLinks.isWebsiteUrl("https://better-rail.co.il.evil.com/routes/3700/4600"))
        assertFalse(WebLinks.isWebsiteUrl("betterrail://route-list"))
    }

    @Test
    fun `reads links as a browser does - case, the default port, a trailing slash and raw query text`() {
        assertTrue(WebLinks.isWebsiteUrl("HTTPS://Better-Rail.co.il/routes/3700/4600"))
        assertTrue(WebLinks.isWebsiteUrl("https://better-rail.co.il:443/routes/3700/4600"))
        assertFalse(WebLinks.isWebsiteUrl("https://better-rail.co.il:8443/routes/3700/4600"))
        assertFalse(WebLinks.isWebsiteUrl("http://better-rail.co.il/routes/3700/4600"))
        val route = WebLinks.parseRouteUrl("https://better-rail.co.il/routes/3700/4600/?utm_term=תל אביב&date=2026-10-06&time=09%3A30", now)
        assertEquals(LocalDateTime.of(2026, 10, 6, 9, 30), route?.time)
        assertEquals("3700", route?.originId)
    }

    @Test
    fun `parses a routes page link with a date, time and trip`() {
        val route = WebLinks.parseRouteUrl("https://better-rail.co.il/en/routes/3700/4600?date=2026-10-06&time=09:30&trip=101-202", now)
        assertEquals(WebLinks.WebsiteRoute("3700", "4600", LocalDateTime.of(2026, 10, 6, 9, 30), trip = "101-202"), route)
    }

    @Test
    fun `a missing or invalid time searches from now, and bad params are dropped`() {
        // As RN: the current minute when the link has none, the exact time when its date doesn't parse
        assertEquals(now.withSecond(0), WebLinks.parseRouteUrl("https://better-rail.co.il/routes/3700/4600", now)?.time)
        val bad = WebLinks.parseRouteUrl("https://better-rail.co.il/routes/3700/4600?date=2026-02-30&time=09:30&trip=abc&viaStation=x", now)
        assertEquals(now, bad?.time)
        assertNull(bad?.trip)
        assertNull(bad?.viaStationId)
    }

    @Test
    fun `other pages aren't routes`() {
        assertNull(WebLinks.parseRouteUrl("https://better-rail.co.il/about", now))
        assertNull(WebLinks.parseRouteUrl("https://better-rail.co.il/og/routes/3700/4600.jpg", now))
    }

    @Test
    fun `builds the website link, round-tripping the time`() {
        val time = LocalDateTime.of(2026, 10, 6, 9, 30)
        val he = WebLinks.routeUrl("3700", "4600", time, AppLanguage.Hebrew)
        assertEquals("https://better-rail.co.il/routes/3700/4600?date=2026-10-06&time=09%3A30", he)
        assertEquals(time, WebLinks.parseRouteUrl(he, now)?.time)
        assertEquals(
            "https://better-rail.co.il/en/routes/3700/4600?date=2026-10-06&time=09%3A30&trip=101-202",
            WebLinks.routeUrl("3700", "4600", time, AppLanguage.Russian, trainNumbers = listOf(101, 202)),
        )
        assertEquals("https://better-rail.co.il/", WebLinks.homeUrl(AppLanguage.Hebrew))
        assertEquals("https://better-rail.co.il/en", WebLinks.homeUrl(AppLanguage.Russian))
    }
}
