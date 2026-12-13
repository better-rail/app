package com.betterrail.data.status

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime

// Ported from RN screens/service-status/simulated-service-status.test.ts
class SimulatedServiceStatusTest {
    private val rail = TestRailLines.catalog
    private val snapshot = simulatedServiceStatus(rail, LocalDateTime.of(2026, 9, 11, 18, 30))

    @Test
    fun hasEveryLineOfTheCatalogueEveryLevelAndEveryKindOfDisruption() {
        assertEquals(rail.ids.sorted(), snapshot.lines.map { it.lineId }.sorted())
        val levels = snapshot.lines.map { it.level }.toSet()
        assertTrue(levels.containsAll(ServiceStatusLevel.entries - ServiceStatusLevel.Unknown))
        val kinds = snapshot.lines.flatMap { line -> line.disruptions.map { it.kind } }.toSet()
        assertEquals(DisruptionKind.entries.toSet(), kinds)
    }

    @Test
    fun everySectionLiesAlongItsLineInTheLinesOrder() {
        for (line in snapshot.lines) {
            val stationIds = rail.line(line.lineId)?.stationIds.orEmpty()
            for (disruption in line.disruptions) {
                val section = disruption.section ?: continue
                val from = stationIds.indexOf(section.fromStationId)
                val to = stationIds.indexOf(section.toStationId)
                assertTrue(from >= 0 && to >= 0)
                val stretch = stationIds.subList(minOf(from, to), maxOf(from, to) + 1)
                // Skipped stops need not be adjacent; a stretch with no service is whole
                if (disruption.kind == DisruptionKind.SkippedStops) assertEquals(section.stationIds, stretch.filter { it in section.stationIds })
                else assertEquals(stretch, section.stationIds)
            }
        }
    }

    @Test
    fun anAnnouncedDisruptionCarriesWhatTheCardShows() {
        val announced = snapshot.lines.flatMap { it.disruptions }.filter { it.source == DisruptionSource.Announcement }
        assertTrue(announced.size >= 2)
        val works = announced.first { it.kind == DisruptionKind.Suspension }
        assertTrue(works.reason!!.en.contains("works"))
        assertEquals(listOf(TransportMode.Shuttle, TransportMode.Bus), works.alternatives!!.map { it.mode })
        assertTrue(works.link!!.startsWith("https://www.rail.co.il"))
        assertEquals(DisruptionValidity("2026-09-11T06:30:00", "2026-09-13T18:30:00"), works.validity)
        assertEquals(snapshot.generatedAt, snapshot.announcements?.updatedAt)
    }

    @Test
    fun aLinesLevelIsItsWorstDisruptionsAndTheCountsFollowTheTrains() {
        for (line in snapshot.lines) {
            if (!line.level.isDisrupted) {
                assertEquals(emptyList<Disruption>(), line.disruptions)
                continue
            }
            assertEquals(line.level, line.disruptions[0].level)
            line.disruptions.zipWithNext().forEach { (a, b) -> assertTrue(compareServiceStatusLevels(a.level, b.level) >= 0) }
            val trains = line.disruptions.flatMap { it.trains }
            assertEquals(trains.count { it.status == AffectedTrainStatus.Delayed }, line.trains.delayed)
            assertEquals(trains.count { it.status == AffectedTrainStatus.Cancelled }, line.trains.cancelled)
            assertTrue(line.trains.active >= trains.size)
            // Extra trains never make a line's level; they sit last, as good service
            line.disruptions.filter { it.kind == DisruptionKind.ExtraTrains }.forEach { assertEquals(ServiceStatusLevel.GoodService, it.level) }
        }
        assertEquals(ServiceStatusLevel.Suspended, snapshot.network.level)
        assertEquals(snapshot.lines.size, snapshot.network.counts.values.sum())
    }

    @Test
    fun timesAreNaiveWallClockStringsAroundNowAndTheFeedReadsAsLive() {
        val train = snapshot.lines.first { it.lineId == "1" }.disruptions[1].trains[0]
        assertEquals("2026-09-11T17:35:00", train.departureTime)
        assertEquals("2026-09-11T20:05:00", train.arrivalTime)
        assertEquals("2026-09-11", snapshot.serviceDate)
        assertTrue(snapshot.realtime.available)
    }

    @Test
    fun theCatalogueReadsEitherNameField() {
        val json = """{"lines":[{"id":"9","badge":"9","names":{"he":"לוד","en":"Lod"},"stationIds":["5000"]}],"servicePatterns":{"weekday":{"lines":["9"]},"someday":{}}}"""
        val catalog = RailLines.parse(json)
        assertEquals("Lod", catalog.line("9")?.name?.en)
        assertEquals(listOf("9"), catalog.pattern(DayType.Weekday).lines)
        assertEquals(emptyList<String>(), catalog.pattern(DayType.Night).lines)
    }
}
