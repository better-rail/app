package com.betterrail.data.status

import com.betterrail.data.prefs.DelayGuard
import com.betterrail.data.prefs.StationAlert
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// Ported from RN screens/service-status/{user-lines,station-alerts-lines}.test.ts and the settings store's tests
class UserLinesTest {
    private val rail = TestRailLines.catalog

    // Nahariya – Modi'in: Nahariya (1600), Akko, …, Haifa Center (2100), Bat Galim, Hof HaCarmel, Atlit, Binyamina (2800), …
    private val line1 = TestRailLines.line("1")

    private fun disruption(id: String, level: ServiceStatusLevel, stationIds: List<String>?) = Disruption(
        id = id,
        kind = if (stationIds != null) DisruptionKind.Suspension else DisruptionKind.Delays,
        level = level,
        section = stationIds?.let { DisruptionSection(it.first(), it.last(), it) },
    )

    private fun lineStatus(lineId: String, disruptions: List<Disruption>) = LineStatus(
        lineId = lineId,
        level = disruptions.firstOrNull()?.level ?: ServiceStatusLevel.GoodService,
        disruptions = disruptions,
        trains = LineTrainCounts(active = 10),
        line = LineEcho(lineId, "#000000"),
    )

    @Test
    fun thePlannedRouteComesFirstThenTheFavouritesEachPairOnce() {
        val routes = userRoutes("2100", "3700", listOf("3700" to "2100", "1600" to "2800"))
        assertEquals(listOf(UserRoute("2100", "3700"), UserRoute("1600", "2800")), routes)
        // A half-planned route and a route to the same station are no routes
        assertEquals(emptyList<UserRoute>(), userRoutes("2100", null, listOf("3700" to "3700")))
    }

    @Test
    fun theLinesCallingAtBothEnds() {
        assertEquals(listOf("1", "3"), rail.linesServing(UserRoute("1600", "2100")).map { it.id })
        val telAviv = rail.linesServing(UserRoute("3600", "3700")).map { it.id }
        assertTrue("1" in telAviv && telAviv.size > 2)
        // Nahariya and Dimona: a change is needed between them
        assertEquals(emptyList<RailLine>(), rail.linesServing(UserRoute("1600", "7500")))
    }

    @Test
    fun userLinesInTheOrderOfTheRoutesEachOnce() {
        val ids = rail.userLineIds(listOf(UserRoute("1600", "2100"), UserRoute("3600", "3700")))
        assertEquals("1", ids[0])
        assertEquals(ids.size, ids.toSet().size)
    }

    @Test
    fun theStretchBetweenTheEndsInclusiveWhicheverWayRound() {
        val stretch = listOf("2100", "2200", "2300", "2500", "2800")
        assertEquals(stretch, routeStretch(line1, UserRoute("2100", "2800")))
        assertEquals(stretch, routeStretch(line1, UserRoute("2800", "2100")))
        assertEquals(emptyList<String>(), routeStretch(line1, UserRoute("2100", "7300")))
    }

    @Test
    fun whatConcernsTheRidersRoute() {
        val route = UserRoute("2100", "2800")
        // A stretch overlapping the rider's does; one elsewhere on the line doesn't
        assertTrue(concernsRoute(line1, disruption("a", ServiceStatusLevel.PartSuspended, listOf("2300", "2500", "2800", "2820")), route))
        assertFalse(concernsRoute(line1, disruption("b", ServiceStatusLevel.PartSuspended, listOf("3600", "3700", "4600")), route))
        // The whole line counts when it's worse than minor delays
        assertTrue(concernsRoute(line1, disruption("c", ServiceStatusLevel.SevereDelays, null), route))
        assertFalse(concernsRoute(line1, disruption("d", ServiceStatusLevel.MinorDelays, null), route))
        // Good news isn't a disruption
        assertFalse(concernsRoute(line1, disruption("e", ServiceStatusLevel.GoodService, listOf("2300", "2500")), route))
    }

    @Test
    fun userDisruptionsWorstFirstEachOnceAcrossRoutesOnTheSameLine() {
        val minor = disruption("minor", ServiceStatusLevel.MinorDelays, listOf("2100", "2200"))
        val suspended = disruption("suspended", ServiceStatusLevel.Suspended, listOf("2500", "2800"))
        val elsewhere = disruption("elsewhere", ServiceStatusLevel.SevereDelays, listOf("300", "400"))
        // Line 2 doesn't reach Haifa, so what's wrong on it isn't the rider's concern
        val lines = listOf(lineStatus("1", listOf(minor, suspended, elsewhere)), lineStatus("2", listOf(disruption("x", ServiceStatusLevel.Suspended, null))))
        val found = rail.userDisruptions(lines, listOf(UserRoute("2100", "2800"), UserRoute("2200", "2500")))
        assertEquals(listOf("suspended", "minor"), found.map { it.disruption.id })
        assertEquals("1", found[0].status.lineId)
        assertEquals(emptyList<UserDisruption>(), rail.userDisruptions(null, listOf(UserRoute("2100", "2800"))))
    }

    @Test
    fun theTrafficLight() {
        assertEquals(ServiceStatusLevel.GoodService, trafficLight(ServiceStatusLevel.GoodService))
        assertEquals(ServiceStatusLevel.MinorDelays, trafficLight(ServiceStatusLevel.MinorDelays))
        assertEquals(ServiceStatusLevel.SevereDelays, trafficLight(ServiceStatusLevel.SevereDelays))
        assertEquals(ServiceStatusLevel.SevereDelays, trafficLight(ServiceStatusLevel.PartSuspended))
        assertEquals(ServiceStatusLevel.SevereDelays, trafficLight(ServiceStatusLevel.Suspended))
        assertNull(trafficLight(ServiceStatusLevel.NoService))
        assertNull(trafficLight(ServiceStatusLevel.Unknown))
        assertNull(trafficLight(null))
    }

    @Test
    fun theLinesAStationsAlertsCanBeLimitedTo() {
        val ids = rail.alertLinesFor("3700").map { it.id }
        assertTrue("1" in ids && "2" in ids)
        assertEquals(emptyList<RailLine>(), rail.alertLinesFor("1234"))
    }

    @Test
    fun tappingALineNarrowsFromEveryLineGrowsAndFallsBackToEveryLine() {
        val all = listOf("1", "2", "7")
        assertEquals(listOf("2"), toggleChoice(null, "2", all))
        assertEquals(listOf("2", "7"), toggleChoice(listOf("2"), "7", all))
        assertNull(toggleChoice(listOf("2", "7"), "1", all))
        assertNull(toggleChoice(listOf("2"), "2", all))
        assertEquals(listOf("7"), toggleChoice(listOf("7", "2"), "2", all))
    }

    @Test
    fun stationAlertsAddingNarrowingToLinesAndDaysRemoving() {
        var alerts = emptyList<StationAlert>().withStationAlert("3700").withAlertLines("3500", listOf("1", "2"))
        assertEquals(listOf(StationAlert("3700"), StationAlert("3500", listOf("1", "2"))), alerts)

        // Changing one choice keeps the other and the station's place; an empty set means every one
        alerts = alerts.withAlertDays("3700", listOf(DayType.Night, DayType.Night)).withAlertLines("3700", listOf("7")).withAlertLines("3500", emptyList())
        assertEquals(listOf(StationAlert("3700", listOf("7"), listOf("night")), StationAlert("3500")), alerts)
        assertEquals(listOf(DayType.Night), knownDayTypes(alerts.alertFor("3700")?.dayTypes))
        assertEquals(listOf(DayType.Weekday), knownDayTypes(listOf("weekday", "sometime")))

        assertEquals(listOf(StationAlert("3500")), alerts.withoutStationAlert("3700"))
    }

    @Test
    fun delayGuardsAddingChangingTheThresholdRemoving() {
        val guard = DelayGuard(230, "3500", "5900", "08:30", 3)
        var guards = emptyList<DelayGuard>()
            .withDelayGuard(guard)
            .withDelayGuard(guard.copy(trainNumber = 232, departureTime = "09:00"))
            .withDelayGuard(guard.copy(thresholdMinutes = 5))
        assertEquals(listOf(guard.copy(thresholdMinutes = 5), guard.copy(trainNumber = 232, departureTime = "09:00")), guards)
        assertEquals(5, guards.guardFor(230, "3500")?.thresholdMinutes)
        guards = guards.withoutDelayGuard("230@3500")
        assertEquals(listOf(guard.copy(trainNumber = 232, departureTime = "09:00")), guards)
        assertEquals(3, normalizedThreshold(99))
        assertEquals(10, normalizedThreshold(10))
    }
}
