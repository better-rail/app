package com.betterrail.data.status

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
    fun aLineCallingAtAnEndOnlyAtNightServesTheRouteOnlyAtNight() {
        // Hadera West to Tel Aviv: the Nahariya – Modi'in trains run through Hadera West by day
        val rider = listOf(UserRoute("3100", "3700"))
        assertTrue("1" in rail.userLineIds(rider))
        assertTrue("1" in rail.userLineIds(rider, DayType.Night))
        for (dayType in listOf(DayType.Weekday, DayType.Weekend)) {
            val ids = rail.userLineIds(rider, dayType)
            assertFalse("1" in ids)
            assertTrue("2" in ids)
        }
        val lines = listOf(lineStatus("1", listOf(disruption("cut", ServiceStatusLevel.Suspended, listOf("3100", "3300")))))
        assertEquals(ServiceStatusLevel.SevereDelays, rail.alertLevel(lines, rider, DayType.Night))
        assertNull(rail.alertLevel(lines, rider, DayType.Weekday))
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
    fun aLateTrainConcernsTheRouteOnlyWithBothEndsStillAhead() {
        val route = UserRoute("2100", "2800")
        fun late(next: String?, destination: String, status: AffectedTrainStatus = AffectedTrainStatus.Delayed) =
            disruption("late", ServiceStatusLevel.SevereDelays, null).copy(
                trains = listOf(
                    AffectedTrain(
                        trainNumber = 1, status = status, originStationId = "1600", destinationStationId = destination,
                        departureTime = "2026-09-13T09:00:00", arrivalTime = "2026-09-13T11:00:00", delayMinutes = 20,
                        nextStationId = next,
                    ),
                ),
            )
        // Still to call at Haifa Center and then Binyamina: in the way
        assertTrue(concernsRoute(line1, late("1400", "3100"), route))
        // Already past Haifa Center, past Binyamina, or ending at Haifa Center: not
        assertFalse(concernsRoute(line1, late("2200", "3100"), route))
        assertFalse(concernsRoute(line1, late("3100", "3600"), route))
        assertFalse(concernsRoute(line1, late("1500", "2100"), route))
        // Calling at both, but the other way
        assertFalse(concernsRoute(line1, late("3100", "1600"), route))
        // A cancelled train counts for its whole run, from Nahariya
        assertTrue(concernsRoute(line1, late("3100", "3600", AffectedTrainStatus.Cancelled), route))
        // A train off the line's stations can't be placed, so it counts
        assertTrue(concernsRoute(line1, late("9999", "3100"), route))
    }

    @Test
    fun aPartlyCancelledTrainConcernsOnlyTheRidersItLeavesBehind() {
        val replaced = partlyCancelled()
        // To or across Bat Galim, the train's way: in the way
        assertTrue(concernsRoute(line1, replaced, UserRoute("1600", "3700")))
        assertTrue(concernsRoute(line1, replaced, UserRoute("2100", "2200")))
        // Where it or its replacement runs, or the other way: not
        assertFalse(concernsRoute(line1, replaced, UserRoute("1600", "2100")))
        assertFalse(concernsRoute(line1, replaced, UserRoute("2300", "3700")))
        assertFalse(concernsRoute(line1, replaced, UserRoute("3700", "1600")))
        assertTrue(concernsRoute(line1, partlyCancelled(replaced = false), UserRoute("2300", "3700")))
        // Badly late, it is also in the way of the riders it still takes, and of nobody going the other way
        val late = replaced.copy(trains = replaced.trains.map { it.copy(delayMinutes = 15) })
        assertTrue(concernsRoute(line1, late, UserRoute("1600", "2100")))
        assertFalse(concernsRoute(line1, late, UserRoute("3700", "1600")))
    }

    @Test
    fun aPartlyCancelledTrainIsNamedAtTheStopsItMisses() {
        val status = lineStatus("1", listOf(partlyCancelled()))
        val missed = rail.lineStops(line1, status, DayType.Weekday).filter { it.missedBy.isNotEmpty() }
        assertEquals(listOf("2200" to listOf(121)), missed.map { it.stationId to it.missedBy })
    }

    @Test
    fun theIconAlertsOnlyToTroubleInTheRidersWay() {
        val rider = listOf(UserRoute("2100", "2800"))
        // Line 2 suspended and line 1 disrupted far from the rider: nothing to alert
        val elsewhere = listOf(
            lineStatus("1", listOf(disruption("far", ServiceStatusLevel.Suspended, listOf("300", "400")))),
            lineStatus("2", listOf(disruption("x", ServiceStatusLevel.Suspended, null))),
        )
        assertNull(rail.alertLevel(elsewhere, rider))
        // Minor delays on the rider's stretch are orange, a suspension on it red
        val minor = listOf(lineStatus("1", listOf(disruption("minor", ServiceStatusLevel.MinorDelays, listOf("2200", "2300")))))
        assertEquals(ServiceStatusLevel.MinorDelays, rail.alertLevel(minor, rider))
        val suspended = listOf(
            lineStatus(
                "1",
                listOf(disruption("minor", ServiceStatusLevel.MinorDelays, listOf("2200")), disruption("cut", ServiceStatusLevel.Suspended, listOf("2500"))),
            ),
        )
        assertEquals(ServiceStatusLevel.SevereDelays, rail.alertLevel(suspended, rider))
        assertNull(rail.alertLevel(suspended, emptyList()))
        assertNull(rail.alertLevel(null, rider))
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
    fun aRetiredLineOpensTheFirstLineThatTookOverFromIt() {
        val lines = listOf(RailLine("1"), RailLine("2"), RailLine("3"))
        val catalogue = RailLines(lines, emptyMap(), retired = mapOf("9" to listOf("8", "2"), "8" to listOf("7"), "6" to listOf("6")))
        assertEquals("1", catalogue.lineInForce("1")?.id)
        // A successor itself retired is followed on, and one that leads nowhere is passed over
        assertEquals("2", catalogue.lineInForce("9")?.id)
        // A loop, or a line never heard of, opens nothing
        assertNull(catalogue.lineInForce("6"))
        assertNull(catalogue.lineInForce("42"))
        // The shipped catalogue reads its retired lines (none today)
        assertEquals("1", rail.lineInForce("1")?.id)
    }

    @Test
    fun theLinesAStationsAlertsCanBeLimitedTo() {
        val ids = rail.alertLinesFor("3700").map { it.id }
        assertTrue("1" in ids && "2" in ids)
        assertEquals(emptyList<RailLine>(), rail.alertLinesFor("1234"))
    }

    @Test
    fun theLinesThatCallAtAStationOnlyAtNight() {
        assertEquals(setOf("1"), rail.linesOnlyAtNight("3100"))
        // At Tel Aviv it calls by day too
        assertEquals(emptySet<String>(), rail.linesOnlyAtNight("3700"))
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
    fun theDaysAreAlwaysSundayToThursdayWithItsNightTrainsOrTheWeekend() {
        assertEquals(AlertDaySchedule.Always, AlertDaySchedule.of(null))
        assertEquals(AlertDaySchedule.Always, AlertDaySchedule.of(emptyList()))
        assertEquals(AlertDaySchedule.Weekday, AlertDaySchedule.of(listOf(DayType.Weekday, DayType.Night)))
        assertEquals(AlertDaySchedule.Weekday, AlertDaySchedule.of(listOf(DayType.Weekday)))
        // The night trains alone show as their nearest choice
        assertEquals(AlertDaySchedule.Weekday, AlertDaySchedule.of(listOf(DayType.Night)))
        assertEquals(AlertDaySchedule.Weekend, AlertDaySchedule.of(listOf(DayType.Weekend)))
        assertEquals(AlertDaySchedule.Always, AlertDaySchedule.of(listOf(DayType.Weekday, DayType.Weekend)))
        // Sunday to Thursday saves the night trains too
        assertEquals(listOf(DayType.Weekday, DayType.Night), AlertDaySchedule.Weekday.dayTypes)
        assertNull(AlertDaySchedule.Always.dayTypes)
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

        // Following a station already there keeps its choice; a new one can start out on some of its lines
        assertEquals(alerts, alerts.withStationAlert("3700", listOf("1")))
        assertEquals(StationAlert("3600", listOf("2")), alerts.withStationAlert("3600", listOf("2")).alertFor("3600"))

        assertEquals(listOf(StationAlert("3500")), alerts.withoutStationAlert("3700"))

        // Restoring a removed alert brings back its exact lines, days, and original index
        val removed = StationAlert("3700", listOf("7"), listOf("night"))
        val restored = listOf(StationAlert("3500")).withRestoredStationAlert(removed, atIndex = 0)
        assertEquals(listOf(removed, StationAlert("3500")), restored)

        // A station followed again before Undo keeps its newer lines and days
        val readded = listOf(StationAlert("3700"))
        assertEquals(readded, readded.withRestoredStationAlert(removed, atIndex = 0))
    }

    @Test
    fun theLinesConnectingTwoStations() {
        fun ids(originId: String, destinationId: String, dayType: DayType = DayType.Weekday) =
            rail.linesConnecting(UserRoute(originId, destinationId), dayType).map { it.id }.sorted()
        assertEquals(listOf("2", "7"), ids("3600", "3100"))
        // No line calls at both Karmiel and Jerusalem: the two that share stations
        assertEquals(listOf("3X", "7"), ids("1840", "680"))
        // No trains to Dimona at night: by another timetable, then
        assertEquals(listOf("8"), ids("7300", "7500", DayType.Night))
        assertEquals(emptyList<String>(), ids("3600", "0"))
    }

    @Test
    fun aStationsAlertsStartWithTheLinesOfTheRidersRoutes() {
        fun ids(stationId: String, vararg routes: Pair<String, String>) =
            rail.suggestedAlertLineIds(stationId, routes.map { UserRoute(it.first, it.second) })
        // Tel Aviv University to Hadera West, whichever way round
        assertEquals(listOf("2", "7"), ids("3600", "3600" to "3100"))
        assertEquals(listOf("2", "7"), ids("3600", "3100" to "3600"))
        // Every route at the station counts, and only those
        assertEquals(listOf("7"), ids("3600", "680" to "3600", "1600" to "2100"))
        assertEquals(listOf("2", "7"), ids("3600", "680" to "3600", "3600" to "3100"))
        // With a change on the way, the lines of the leg from here
        assertEquals(listOf("3X"), ids("1840", "1840" to "680"))
        assertEquals(listOf("7"), ids("680", "1840" to "680"))
        // A station on none of the routes, or where every line is theirs, is followed on every line
        assertNull(ids("3700", "3600" to "3100"))
        assertNull(ids("3600"))
        assertNull(ids("7500", "7300" to "7500"))
    }

    @Test
    fun suggestedStationsPrioritizePlannedRouteThenFavoritesWithoutDuplicatesOrFollowed() {
        val known = setOf("3700", "2100", "680", "2800")
        val favorites = listOf("2100" to "680", "2800" to "9999")
        val suggested = suggestedAlertStationIds(
            followed = listOf(StationAlert("3700")),
            plannedOriginId = "3700",
            plannedDestinationId = "2100",
            favoritePairs = favorites,
            isKnownStation = { it in known },
        )
        assertEquals(listOf("2100", "680", "2800"), suggested)

        val capped = suggestedAlertStationIds(
            followed = emptyList(),
            plannedOriginId = "3700",
            plannedDestinationId = "2100",
            favoritePairs = favorites,
            isKnownStation = { it in known },
            limit = 2,
        )
        assertEquals(listOf("3700", "2100"), capped)
    }
}
