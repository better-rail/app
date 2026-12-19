package com.betterrail.data.buses

import com.betterrail.data.stations.AppLanguage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The same links as iOS's `BusLinksTests`, so a stop or a line opens the same place from either app. */
class BusLinksTest {
    private val stop = BusStop("42220", "Hadera West", 123, 32.438802, 34.900417)
    private val unplaced = BusStop("1", "Nowhere")

    private fun line(routeId: String? = "12240", end: Pair<Double, Double>? = 32.462767 to 35.058217): BusLine {
        val departure = BusDeparture(
            lineId = "18:60א:1", line = "60א", destination = "Kidma", stopCode = "42220", time = 0, routeId = routeId,
            destinationLat = end?.first, destinationLon = end?.second,
        )
        return BusLine("18:60א:1", "60א", null, "Kidma", "42220", listOf(departure))
    }

    @Test
    fun `a stop opens its place, or the app`() {
        assertEquals(
            listOf(
                "moovit://nearby?lat=32.438802&lon=34.900417&partner_id=betterrail",
                "https://moovit.com/?to=Hadera%20West&tll=32.438802_34.900417&metroId=1&lang=he",
            ),
            BusLinks.stop(stop, TransitApp.Moovit, AppLanguage.Hebrew),
        )
        assertEquals(listOf("https://busnearby.co.il/@32.438802,34.900417,18"), BusLinks.stop(stop, TransitApp.BusNearby, AppLanguage.English))
        assertEquals(
            listOf("https://www.google.com/maps/search/?api=1&query=32.438802,34.900417"),
            BusLinks.stop(stop, TransitApp.GoogleMaps, AppLanguage.English),
        )
        // No public link for a stop: the app, or its website
        assertEquals(listOf("https://egg.hopon.co/"), BusLinks.stop(stop, TransitApp.Egg, AppLanguage.English))
        assertEquals(listOf("https://app.ravpass.co.il/"), BusLinks.stop(stop, TransitApp.RavPass, AppLanguage.English))
        assertEquals(listOf("https://moovit.com/"), BusLinks.stop(unplaced, TransitApp.Moovit, AppLanguage.English))
    }

    @Test
    fun `a line opens by its route id, or as a trip to its last stop`() {
        assertEquals(listOf("https://busnearby.co.il/route/1:12240"), BusLinks.line(line(), stop, TransitApp.BusNearby, AppLanguage.Hebrew))
        assertEquals(
            listOf("https://www.google.com/maps/dir/?api=1&origin=32.438802,34.900417&destination=32.462767,35.058217&travelmode=transit"),
            BusLinks.line(line(), stop, TransitApp.GoogleMaps, AppLanguage.Hebrew),
        )
        assertEquals(
            listOf(
                "moovit://directions?dest_lat=32.462767&dest_lon=35.058217&dest_name=Kidma&orig_lat=32.438802&orig_lon=34.900417&orig_name=Hadera%20West&auto_run=true&partner_id=betterrail",
                "https://moovit.com/?to=Kidma&tll=32.462767_35.058217&metroId=1&lang=en",
            ),
            BusLinks.line(line(), stop, TransitApp.Moovit, AppLanguage.English),
        )
        assertEquals(listOf("https://egg.hopon.co/"), BusLinks.line(line(), stop, TransitApp.Egg, AppLanguage.Hebrew))
    }

    @Test
    fun `a line without what a link needs opens its stop`() {
        assertEquals(
            listOf("https://busnearby.co.il/@32.438802,34.900417,18"),
            BusLinks.line(line(routeId = null), stop, TransitApp.BusNearby, AppLanguage.Hebrew),
        )
        assertEquals(
            listOf("https://www.google.com/maps/search/?api=1&query=32.438802,34.900417"),
            BusLinks.line(line(end = null), stop, TransitApp.GoogleMaps, AppLanguage.Hebrew),
        )
        // A saved line that isn't running has no stop either
        val idle = BusLine("18:60א:1", "60א", null, "Kidma", "", emptyList())
        assertEquals(listOf("https://busnearby.co.il/"), BusLinks.line(idle, null, TransitApp.BusNearby, AppLanguage.Hebrew))
        assertEquals(listOf("https://moovit.com/"), BusLinks.line(idle, null, TransitApp.Moovit, AppLanguage.Hebrew))
    }

    @Test
    fun `a name is percent-encoded in a link`() {
        val hebrew = BusStop("42220", "ת. מרכזית", 10, 32.5, 34.9)
        assertEquals(
            "https://moovit.com/?to=%D7%AA.%20%D7%9E%D7%A8%D7%9B%D7%96%D7%99%D7%AA&tll=32.5_34.9&metroId=1&lang=en",
            BusLinks.stop(hebrew, TransitApp.Moovit, AppLanguage.Arabic)[1],
        )
    }

    @Test
    fun `the saved choice is read back by its id`() {
        assertEquals(listOf("moovit", "busNearby", "googleMaps", "egg", "ravPass"), TransitApp.entries.map { it.id })
        for (app in TransitApp.entries) assertEquals(app, TransitApp.fromId(app.id))
        assertNull(TransitApp.fromId(null))
        assertNull(TransitApp.fromId("waze"))
    }

    @Test
    fun `picker matches installed transit apps`() {
        assertEquals(TransitAppPicker.Hidden, TransitAppPicker.resolve(emptyList(), TransitApp.Moovit))
        assertEquals(TransitAppPicker.Direct(TransitApp.BusNearby), TransitAppPicker.resolve(listOf(TransitApp.BusNearby), null))
        assertEquals(
            TransitAppPicker.Direct(TransitApp.BusNearby),
            TransitAppPicker.resolve(listOf(TransitApp.BusNearby), TransitApp.Moovit),
        )
        assertEquals(
            TransitAppPicker.Menu(null, listOf(TransitApp.BusNearby, TransitApp.GoogleMaps)),
            TransitAppPicker.resolve(listOf(TransitApp.BusNearby, TransitApp.GoogleMaps), null),
        )
        assertEquals(
            TransitAppPicker.Menu(TransitApp.GoogleMaps, listOf(TransitApp.BusNearby, TransitApp.GoogleMaps)),
            TransitAppPicker.resolve(listOf(TransitApp.BusNearby, TransitApp.GoogleMaps), TransitApp.GoogleMaps),
        )
        // A saved choice that was uninstalled is ignored until the rider picks again
        assertEquals(
            TransitAppPicker.Menu(null, listOf(TransitApp.BusNearby, TransitApp.GoogleMaps)),
            TransitAppPicker.resolve(listOf(TransitApp.BusNearby, TransitApp.GoogleMaps), TransitApp.Moovit),
        )
    }
}
