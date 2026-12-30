package com.betterrail.data.status

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// Ported from RN screens/service-status/station-status.test.ts
class StationStatusTest {
    private val rail = TestRailLines.catalog

    private fun lineStatus(lineId: String, level: ServiceStatusLevel, disruptions: List<Disruption> = emptyList()): LineStatus {
        val line = TestRailLines.line(lineId)
        return LineStatus(
            lineId = lineId,
            level = level,
            disruptions = disruptions,
            trains = LineTrainCounts(active = 3),
            line = LineEcho(line.id, line.color, LineEchoName(line.name.he, line.name.en), line.stationIds),
        )
    }

    private fun disruption(id: String, level: ServiceStatusLevel, stationIds: List<String>, kind: DisruptionKind = DisruptionKind.Suspension) =
        Disruption(id = id, kind = kind, level = level, section = DisruptionSection(stationIds.first(), stationIds.last(), stationIds))

    private fun departure(trainNumber: Int, minutes: Int, delayMinutes: Int = 0, cancelled: Boolean = false) = StationDeparture(
        trainNumber = trainNumber,
        time = inMinutes(minutes),
        delayMinutes = delayMinutes,
        platform = 1,
        destinationStationId = "2800",
        cancelled = cancelled,
        live = true,
    )

    private fun board(stationId: String, trains: List<StationDeparture>, realtime: Boolean = true) = StationDepartures(
        schemaVersion = 1,
        stationId = stationId,
        generatedAt = "2026-09-13T10:00:00Z",
        realtime = DeparturesRealtime(realtime),
        lines = listOf(StationLineDepartures("1", listOf(StationDepartureDirection("2800", trains)))),
    )

    private fun loaded(departures: StationDepartures) = DeparturesState.Loaded(departures)

    /** The live delays on a line, somewhere along it: no section, just the trains. */
    private fun lateTrains(vararg delays: Int) = Disruption(
        id = "delays",
        kind = DisruptionKind.Delays,
        level = if (delays.any { it >= 15 }) ServiceStatusLevel.SevereDelays else ServiceStatusLevel.MinorDelays,
        section = null,
        source = DisruptionSource.Realtime,
        trains = delays.mapIndexed { i, delay ->
            AffectedTrain(100 + i, AffectedTrainStatus.Delayed, "2300", "1300", inMinutes(-60), inMinutes(60), delay)
        },
    )

    private fun snapshot(lines: List<LineStatus>) = ServiceStatusSnapshot(
        schemaVersion = 1,
        generatedAt = "2026-09-13T10:00:00Z",
        serviceDate = "2026-09-13",
        realtime = RealtimeState(true, "2026-09-13T10:00:00Z"),
        network = NetworkStatus(ServiceStatusLevel.GoodService),
        lines = lines,
    )

    private fun level(snap: ServiceStatusSnapshot?, stationId: String, dayType: DayType, departures: DeparturesState) =
        rail.stationStatus(snap, stationId, dayType, departures, NOW).level

    @Test
    fun theLinesCallingAtAStationFollowTheDaysTimetable() {
        // Savidor: on the Nahariya, Binyamina, Karmiel express and Herzliya lines on weekdays…
        val weekday = rail.linesCallingAt("3700", DayType.Weekday).map { it.id }
        assertTrue(weekday.containsAll(listOf("1", "2", "3X")))
        // …but line 3X doesn't run at the weekend, and at night only lines 1 and 7 run
        assertFalse("3X" in rail.linesCallingAt("3700", DayType.Weekend).map { it.id })
        assertEquals(listOf("1", "7"), rail.linesCallingAt("3700", DayType.Night).map { it.id }.sorted())
        // Herzliya: line 1 runs through it on weekdays without calling
        assertFalse("1" in rail.linesCallingAt("3500", DayType.Weekday).map { it.id })
        // Binyamina: line 3 runs through it on weekdays, and calls at the weekend
        assertFalse("3" in rail.linesCallingAt("2800", DayType.Weekday).map { it.id })
        assertTrue("3" in rail.linesCallingAt("2800", DayType.Weekend).map { it.id })
        // University at night: both lines run through it (iOS StationStatusTests)
        assertEquals(emptyList<RailLine>(), rail.linesCallingAt("3600", DayType.Night))
    }

    @Test
    fun withNoSnapshotNothingIsKnownAndALineMissingFromItHasNoTrains() {
        assertEquals(ServiceStatusLevel.Unknown, level(null, "3700", DayType.Night, DeparturesState.Unavailable))
        val status = rail.stationStatus(snapshot(listOf(lineStatus("1", ServiceStatusLevel.GoodService))), "3700", DayType.Night, DeparturesState.Unavailable, NOW)
        assertEquals(listOf("1" to ServiceStatusLevel.GoodService, "7" to ServiceStatusLevel.NoService), status.lines.map { it.line.id to it.level })
        assertEquals(ServiceStatusLevel.GoodService, status.level)
        assertEquals(ServiceStatusLevel.NoService, level(snapshot(emptyList()), "3700", DayType.Night, DeparturesState.Unavailable))
    }

    @Test
    fun aLineWithNoTrainsAroundNowIsListedLastAndLeftOffTheStationCard() {
        val snap = snapshot(
            listOf(
                lineStatus("1", ServiceStatusLevel.GoodService),
                lineStatus("2", ServiceStatusLevel.NoService),
                lineStatus("3", ServiceStatusLevel.Unknown),
                lineStatus("7", ServiceStatusLevel.Suspended),
            ),
        )
        assertEquals(listOf("1", "3", "7"), snap.runningLines.map { it.lineId })
        assertEquals(listOf("1", "3", "7", "2"), snap.listedLines.map { it.lineId })
        val station = rail.stationStatus(snap, "3100", DayType.Weekday, DeparturesState.Unavailable, NOW)
        assertEquals(listOf("2", "7"), station.lines.map { it.line.id })
        assertEquals(listOf("7"), station.runningLines.map { it.line.id })
    }

    @Test
    fun noLineIsListedWhenNothingRuns() {
        val snap = snapshot(listOf(lineStatus("1", ServiceStatusLevel.NoService), lineStatus("2", ServiceStatusLevel.NoService)))
        assertEquals(emptyList<LineStatus>(), snap.listedLines)
    }

    @Test
    fun aDisruptionNamingTheStationIsTheHeadlineAheadOfTheLinesOwnLevels() {
        val works = disruption("announcement:5800-5900", ServiceStatusLevel.PartSuspended, listOf("5800", "5900"))
        val late = disruption("delays", ServiceStatusLevel.MinorDelays, listOf("3700", "4600", "4900"), DisruptionKind.Delays)
        val snap = snapshot(
            listOf(
                lineStatus("2", ServiceStatusLevel.PartSuspended, listOf(works)),
                lineStatus("6", ServiceStatusLevel.MinorDelays, listOf(late)),
                lineStatus("1", ServiceStatusLevel.GoodService),
            ),
        )
        // Ashdod: the works name it
        val ashdod = rail.stationStatus(snap, "5800", DayType.Weekday, DeparturesState.Unavailable, NOW)
        assertEquals(ServiceStatusLevel.PartSuspended, ashdod.level)
        assertEquals(listOf("announcement:5800-5900"), ashdod.disruptions.map { it.id })
        // Savidor: only the delays name it, though line 2 through it is part suspended elsewhere
        val savidor = rail.stationStatus(snap, "3700", DayType.Weekday, DeparturesState.Unavailable, NOW)
        assertEquals(ServiceStatusLevel.MinorDelays, savidor.level)
        assertEquals(listOf("delays"), savidor.disruptions.map { it.id })
        // Binyamina: nothing names it, so the worst of its lines that is a disruption
        val binyamina = rail.stationStatus(snap, "2800", DayType.Weekday, DeparturesState.Unavailable, NOW)
        assertEquals(emptyList<Disruption>(), binyamina.disruptions)
        assertEquals(ServiceStatusLevel.PartSuspended, binyamina.level)
    }

    @Test
    fun theStationsOwnNextTrainsDecideItsDelaysNotALateTrainElsewhere() {
        // Hod HaSharon Sokolov (1500) on line 1, whose trains are late somewhere along it
        val snap = snapshot(listOf(lineStatus("1", ServiceStatusLevel.MinorDelays, listOf(lateTrains(7))), lineStatus("5", ServiceStatusLevel.GoodService)))
        // One train here a few minutes late is not news; nothing late here at all even less
        assertEquals(ServiceStatusLevel.GoodService, level(snap, "1500", DayType.Weekday, loaded(board("1500", listOf(departure(101, 10, 7), departure(103, 25))))))
        assertEquals(ServiceStatusLevel.GoodService, level(snap, "1500", DayType.Weekday, loaded(board("1500", listOf(departure(103, 25))))))
        // Two late trains in the next hour are delays; one badly late, or one cancelled, is enough alone
        assertEquals(ServiceStatusLevel.MinorDelays, level(snap, "1500", DayType.Weekday, loaded(board("1500", listOf(departure(101, 10, 7), departure(103, 25, 8))))))
        assertEquals(ServiceStatusLevel.SevereDelays, level(snap, "1500", DayType.Weekday, loaded(board("1500", listOf(departure(101, 10, 18))))))
        assertEquals(ServiceStatusLevel.SevereDelays, level(snap, "1500", DayType.Weekday, loaded(board("1500", listOf(departure(101, 10, 0, true))))))
        // Late trains more than an hour off don't count yet
        assertEquals(ServiceStatusLevel.GoodService, level(snap, "1500", DayType.Weekday, loaded(board("1500", listOf(departure(101, 70, 7), departure(103, 95, 8))))))
    }

    @Test
    fun aStationsOwnTrainsWeighInOnlyOnceTheyAreInAndTheLinesStandInWhenTheyCantBeHad() {
        val snap = snapshot(listOf(lineStatus("1", ServiceStatusLevel.MinorDelays, listOf(lateTrains(7)))))
        // Loading: the headline waits rather than saying delays, then good
        val loading = rail.stationStatus(snap, "1500", DayType.Weekday, DeparturesState.Loading, NOW)
        assertNull(loading.level)
        assertNull(stationStatusKind(loading))
        assertEquals(StationStatusKind.Closed, stationStatusKind(loading, stationClosed = true))
        // Nothing late on the lines: no reason to wait
        assertEquals(ServiceStatusLevel.GoodService, level(snapshot(listOf(lineStatus("1", ServiceStatusLevel.GoodService))), "1500", DayType.Weekday, DeparturesState.Loading))
        // No board, or a board without the live feed: the lines' level, as before
        assertEquals(ServiceStatusLevel.MinorDelays, level(snap, "1500", DayType.Weekday, DeparturesState.Unavailable))
        assertEquals(ServiceStatusLevel.MinorDelays, level(snap, "1500", DayType.Weekday, loaded(board("1500", listOf(departure(101, 10, 7)), realtime = false))))
    }

    @Test
    fun whatNamesTheStationOrAStretchOfItsLineElsewhereStillCountsBesideItsOwnTrains() {
        val works = disruption("announcement:5800-5900", ServiceStatusLevel.PartSuspended, listOf("5800", "5900"))
        val onTime = loaded(board("2800", listOf(departure(221, 10))))
        // Binyamina: line 2 is part suspended past Ashdod, and its trains elsewhere are late
        val snap = snapshot(listOf(lineStatus("2", ServiceStatusLevel.PartSuspended, listOf(works, lateTrains(9)))))
        assertEquals(ServiceStatusLevel.PartSuspended, level(snap, "2800", DayType.Weekday, onTime))
        // Ashdod: the works name it, whatever its board says
        assertEquals(ServiceStatusLevel.PartSuspended, level(snap, "5800", DayType.Weekday, DeparturesState.Loading))
        // A cancellation on a stretch naming the station beats a minor delay on the board
        val twoLate = loaded(board("2800", listOf(departure(221, 10, 7), departure(223, 25, 6))))
        val named = snapshot(
            listOf(lineStatus("2", ServiceStatusLevel.PartSuspended, listOf(disruption("cancellations:2800-3100", ServiceStatusLevel.PartSuspended, listOf("2800", "3100"))))),
        )
        assertEquals(ServiceStatusLevel.PartSuspended, level(named, "2800", DayType.Weekday, twoLate))
    }

    @Test
    fun theNextTrainsLevelCountsCancelledAndLateTrainsAcrossLinesAndDirections() {
        val departures = board("3700", emptyList()).copy(
            lines = listOf(
                StationLineDepartures("1", listOf(StationDepartureDirection("2800", listOf(departure(101, 5, 0, true))))),
                StationLineDepartures("2", listOf(StationDepartureDirection("5900", listOf(departure(202, 15, 0, true))))),
            ),
        )
        assertEquals(ServiceStatusLevel.PartSuspended, nextTrainsLevel(departures, NOW))
        assertNull(nextTrainsLevel(board("3700", listOf(departure(101, 5, 4), departure(103, 15, 4))), NOW))
    }

    @Test
    fun theSameDisruptionOnTwoLinesIsListedOnceWorstFirst() {
        val shared = disruption("announcement:3500-3700", ServiceStatusLevel.Suspended, listOf("3500", "3600", "3700"))
        val minor = disruption("delays", ServiceStatusLevel.MinorDelays, listOf("3600"), DisruptionKind.Delays)
        val snap = snapshot(listOf(lineStatus("1", ServiceStatusLevel.Suspended, listOf(shared, minor)), lineStatus("2", ServiceStatusLevel.Suspended, listOf(shared))))
        assertEquals(listOf("announcement:3500-3700", "delays"), stationDisruptions(snap, "3600").map { it.id })
    }

    @Test
    fun theCardsColourGreenOrangeRedPlannedWorksAndGrey() {
        fun kind(snap: ServiceStatusSnapshot?, dayType: DayType = DayType.Weekday) =
            stationStatusKind(rail.stationStatus(snap, "1500", dayType, DeparturesState.Unavailable, NOW))
        val good = rail.stationStatus(snapshot(listOf(lineStatus("1", ServiceStatusLevel.GoodService))), "1500", DayType.Weekday, DeparturesState.Unavailable, NOW)
        assertEquals(StationStatusKind.Good, stationStatusKind(good))
        assertEquals(StationStatusKind.Closed, stationStatusKind(good, stationClosed = true))
        assertEquals(StationStatusKind.Delays, kind(snapshot(listOf(lineStatus("1", ServiceStatusLevel.MinorDelays)))))
        assertEquals(StationStatusKind.Delays, kind(snapshot(listOf(lineStatus("1", ServiceStatusLevel.SevereDelays)))))
        assertEquals(StationStatusKind.Cancellations, kind(snapshot(listOf(lineStatus("1", ServiceStatusLevel.PartSuspended)))))
        assertEquals(StationStatusKind.NoService, kind(snapshot(emptyList()), DayType.Night))
        assertEquals(StationStatusKind.Unknown, kind(null, DayType.Night))

        val works = disruption("announcement:1500-1600", ServiceStatusLevel.PartSuspended, listOf("1500", "1600")).copy(source = DisruptionSource.Announcement)
        val live = disruption("cancellations", ServiceStatusLevel.PartSuspended, listOf("1500", "1600"), DisruptionKind.Cancellations)
        assertEquals(StationStatusKind.Planned, kind(snapshot(listOf(lineStatus("1", ServiceStatusLevel.PartSuspended, listOf(works))))))
        // Live cancellations naming the station aren't planned, even beside announced works elsewhere on the line
        assertEquals(StationStatusKind.Cancellations, kind(snapshot(listOf(lineStatus("1", ServiceStatusLevel.PartSuspended, listOf(live, works))))))
    }

    @Test
    fun aLoneCancelledTrainIsACancellationNotADelay() {
        val cancelled = Disruption("cancellations", DisruptionKind.Cancellations, ServiceStatusLevel.SevereDelays)
        val snap = snapshot(listOf(lineStatus("1", ServiceStatusLevel.SevereDelays, listOf(cancelled))))
        fun kind(departures: DeparturesState, of: ServiceStatusSnapshot = snap) =
            stationStatusKind(rail.stationStatus(of, "1500", DayType.Weekday, departures, NOW))
        fun kind(vararg trains: StationDeparture) = kind(loaded(board("1500", trains.toList())))

        assertEquals(StationStatusKind.Cancellations, kind(departure(101, 10, cancelled = true)))
        assertEquals(StationStatusKind.Cancellations, kind(departure(101, 10, cancelled = true), departure(103, 25, 18)))
        // The cancelled train is elsewhere on the line, or too far off: only the station's own late one counts
        assertEquals(StationStatusKind.Delays, kind(departure(103, 25, 18)))
        assertEquals(StationStatusKind.Delays, kind(departure(103, 25, 18), departure(105, 90, cancelled = true)))
        assertEquals(StationStatusKind.Good, kind(departure(103, 25)))
        // Without the board the lines stand in
        assertEquals(StationStatusKind.Cancellations, kind(DeparturesState.Unavailable))
        // Unless something else names the station
        val named = disruption("delays", ServiceStatusLevel.SevereDelays, listOf("1500", "1600"), DisruptionKind.Delays)
        val both = snapshot(listOf(lineStatus("1", ServiceStatusLevel.SevereDelays, listOf(named, cancelled))))
        assertEquals(StationStatusKind.Delays, kind(DeparturesState.Unavailable, both))
    }

    @Test
    fun theDayTypeFollowsIsraelsClock() {
        // Sunday afternoon, Monday 02:00 (the night after Sunday), Friday evening, Saturday 01:00 (Friday's service day)
        assertEquals(DayType.Weekday, currentDayType(NOW))
        assertEquals(DayType.Night, currentDayType(NOW.plusDays(1).withHour(2)))
        assertEquals(DayType.Weekday, currentDayType(NOW.plusDays(1).withHour(4).withMinute(30)))
        assertEquals(DayType.Weekend, currentDayType(NOW.plusDays(5).withHour(19)))
        assertEquals(DayType.Weekend, currentDayType(NOW.plusDays(6).withHour(1)))
        // Saturday night after 03:00 is the next service day, Sunday's
        assertEquals(DayType.Weekday, currentDayType(NOW.plusDays(7).withHour(3).withMinute(30)))
        // A line that doesn't run at night is shown on the first timetable it runs on
        val night = NOW.plusDays(1).withHour(2)
        assertEquals(DayType.Weekday, rail.dayTypeForLine("2", night))
        assertEquals(DayType.Night, rail.dayTypeForLine("1", night))
        assertEquals(DayType.Night, rail.dayTypeForStation("3700", night))
        // University's night trains only run through it
        assertEquals(DayType.Weekday, rail.dayTypeForStation("3600", night))
    }

    @Test
    fun aStationWhereSomeTrainsTurnBackIsMarked() {
        // At peak hours every other train of the Haifa line starts or ends at Hadera East
        val stops = rail.lineStops(TestRailLines.line("12"), null, DayType.Weekday)
        assertEquals(listOf("3900"), stops.filter { it.shortTerminal }.map { it.stationId })
    }

    @Test
    fun aLinesStopsSkipRunThroughStationsAndFlagDisruptedOnes() {
        val line1 = TestRailLines.line("1")
        val works = disruption("works", ServiceStatusLevel.PartSuspended, listOf("2300", "2500", "2800"))
        val extra = Disruption("extra", DisruptionKind.ExtraTrains, ServiceStatusLevel.GoodService, DisruptionSection("2100", "2300", listOf("2100", "2200", "2300")))
        val stops = rail.lineStops(line1, lineStatus("1", ServiceStatusLevel.PartSuspended, listOf(works, extra)), DayType.Weekday)
        // Herzliya (3500) is run through on weekdays; Binyamina (2500) has some trains skip it
        assertFalse(stops.any { it.stationId == "3500" })
        assertTrue(stops.first { it.stationId == "2500" }.irregular)
        assertEquals(ServiceStatusLevel.PartSuspended, stops.first { it.stationId == "2800" }.level)
        assertNull(stops.first { it.stationId == "2100" }.level)
    }
}
