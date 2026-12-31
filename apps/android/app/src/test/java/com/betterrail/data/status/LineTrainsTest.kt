package com.betterrail.data.status

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// The line page's one list of trains, and what each of them has to tell (iOS LineTrainsTests.swift)
class LineTrainsTest {
    // Herzliya – Be'er Sheva: Herzliya (3500), Ra'anana West, Ra'anana South, Hod HaSharon, Kfar Sava (8700),
    // Rosh HaAyin North (8800), …, Bnei Brak (4100), …, Be'er Sheva Center (7320)
    private val line6 = TestRailLines.line("6")

    private fun train(number: Int, status: AffectedTrainStatus, time: String, delay: Int = 0, from: String = "3500", to: String = "7320") =
        AffectedTrain(
            trainNumber = number, status = status, originStationId = from, destinationStationId = to,
            departureTime = "2026-09-13T$time:00", arrivalTime = "2026-09-13T23:00:00", delayMinutes = delay,
        )

    private fun disruption(id: String, kind: DisruptionKind, trains: List<AffectedTrain>, partly: Boolean = false) =
        Disruption(id = id, kind = kind, level = ServiceStatusLevel.SevereDelays, trains = trains, partlyCancelled = partly)

    private fun status(vararg disruptions: Disruption) =
        LineStatus(lineId = "6", level = ServiceStatusLevel.SevereDelays, disruptions = disruptions.toList())

    @Test
    fun `trains of every disruption make one list in the order they leave`() {
        val lateStart = train(665, AffectedTrainStatus.SkippingStops, "18:05", delay = 8)
            .copy(actualOriginStationId = "8800", actualDepartureTime = "2026-09-13T18:34:00")
        val list = status(
            disruption("partly", DisruptionKind.SkippedStops, listOf(lateStart, train(662, AffectedTrainStatus.Curtailed, "16:12")), partly = true),
            disruption("cancelled", DisruptionKind.Cancellations, listOf(train(663, AffectedTrainStatus.Cancelled, "17:05"))),
            disruption(
                "delays", DisruptionKind.Delays,
                listOf(train(667, AffectedTrainStatus.Delayed, "19:05", delay = 9), train(664, AffectedTrainStatus.Delayed, "17:12", delay = 12)),
            ),
            disruption("extra", DisruptionKind.ExtraTrains, listOf(train(8001, AffectedTrainStatus.Added, "18:20"))),
        ).trainList()
        // 665 goes by when it really sets out, after the 18:20
        assertEquals(listOf(662, 663, 664, 8001, 665, 667), list.entries.map { it.train.trainNumber })
        assertEquals(
            listOf(TrainKind.PartlyCancelled, TrainKind.Cancelled, TrainKind.Delayed, TrainKind.Added, TrainKind.PartlyCancelled, TrainKind.Delayed),
            list.entries.map { it.kind },
        )
        assertEquals(TrainKind.entries, list.kinds)
        assertEquals(2, list.count(TrainKind.Delayed))
        assertEquals(listOf(662, 665), list.entries(TrainKind.PartlyCancelled).map { it.train.trainNumber })
        assertEquals(6, list.entries(null).size)
        assertEquals("8800", list.entries.first { it.train.trainNumber == 665 }.lateOrigin)
    }

    @Test
    fun `a train goes by its own status and is listed once`() {
        val curtailed = train(121, AffectedTrainStatus.Curtailed, "14:46", delay = 20).copy(actualDestinationStationId = "4100")
        val list = status(
            // A cancelled train filed among the delays is still a cancelled train
            disruption(
                "delays", DisruptionKind.Delays,
                listOf(train(116, AffectedTrainStatus.Cancelled, "10:13"), train(121, AffectedTrainStatus.Delayed, "14:46", delay = 20)),
            ),
            disruption("curtailment", DisruptionKind.Curtailment, listOf(curtailed)),
        ).trainList()
        assertEquals(listOf(TrainKind.Cancelled, TrainKind.PartlyCancelled), list.entries.map { it.kind })
        // The one that changes its route is the one kept
        assertEquals("4100", list.entries.last().earlyDestination)
        assertNull(list.entries.last().lateOrigin)
    }

    @Test
    fun `a disruption with more to tell than its trains has a notice`() {
        val section = DisruptionSection("3500", "8800", listOf("3500", "8800"))
        val plain = disruption("d", DisruptionKind.Delays, listOf(train(1, AffectedTrainStatus.Delayed, "10:00", delay = 9)))
        assertFalse(plain.hasNotice)
        assertTrue(plain.copy(section = section).hasNotice)
        // A partly cancelled train's stretch is told on the train itself
        assertFalse(plain.copy(section = section, partlyCancelled = true).hasNotice)
        // So are the stations trains skip, but for an announcement of them
        val skipped = plain.copy(section = section, kind = DisruptionKind.SkippedStops)
        assertFalse(skipped.hasNotice)
        assertTrue(skipped.copy(trains = emptyList()).hasNotice)
        assertTrue(skipped.copy(source = DisruptionSource.Announcement).hasNotice)
        assertTrue(plain.copy(reason = LocalizedText(he = "הפגנה")).hasNotice)
        assertTrue(plain.copy(validity = DisruptionValidity("2026-09-13T04:00:00", "2026-09-14T04:00:00")).hasNotice)
        assertFalse(plain.copy(validity = DisruptionValidity("2026-09-13T04:00:00")).hasNotice)
        assertTrue(plain.copy(alternatives = listOf(TravelAlternative())).hasNotice)
        assertFalse(plain.copy(alternatives = emptyList()).hasNotice)
        assertTrue(plain.copy(link = "https://www.rail.co.il").hasNotice)
    }

    @Test
    fun `a long row of stations goes by its two ends`() {
        assertEquals("3500" to "8700", line6.stationRun(listOf("3500", "2940", "2960", "9200", "8700")))
        assertEquals("8700" to "2960", line6.stationRun(listOf("8700", "9200", "2960")))
        // Two stations, ones apart on the line, or ones the line doesn't have, are named
        assertNull(line6.stationRun(listOf("3500", "2940")))
        assertNull(line6.stationRun(listOf("3500", "2960", "8700")))
        assertNull(line6.stationRun(listOf("3500", "2940", "1600")))
    }

    @Test
    fun `stations apart on the line are separate rows`() {
        assertEquals(
            listOf(listOf("3500", "2940", "2960"), listOf("8700", "8800")),
            line6.stationRows(listOf("3500", "2940", "2960", "8700", "8800")),
        )
        assertEquals(listOf(listOf("8800", "8700"), listOf("3500")), line6.stationRows(listOf("8800", "8700", "3500")))
        assertEquals(listOf(listOf("3500"), listOf("no-such-station")), line6.stationRows(listOf("3500", "no-such-station")))
        assertTrue(line6.stationRows(emptyList()).isEmpty())
    }

    @Test
    fun `a train that starts late still skips stations on its way`() {
        fun skipped(train: AffectedTrain) = LineTrainEntry(train, TrainKind.PartlyCancelled).skippedOnTheWay(line6)
        val lateStart = train(665, AffectedTrainStatus.SkippingStops, "18:05")
            .copy(actualOriginStationId = "2940", skippedStationIds = listOf("3500", "8700", "8800"))
        // Herzliya, before where it starts, goes without saying
        assertEquals(listOf("8700", "8800"), skipped(lateStart))
        assertEquals(emptyList<String>(), skipped(lateStart.copy(notRunning = TrainStretch("3500", "2940"))))
        val endsEarly = train(662, AffectedTrainStatus.Curtailed, "16:12", from = "7320", to = "3500")
            .copy(actualDestinationStationId = "8700", skippedStationIds = listOf("4100", "9200", "2960", "2940", "3500"))
        assertEquals(listOf("4100"), skipped(endsEarly))
        assertEquals(listOf("3500"), skipped(train(1, AffectedTrainStatus.SkippingStops, "18:05").copy(skippedStationIds = listOf("3500"))))
    }

    @Test
    fun `a train with a changed route knows the stations it misses`() {
        fun missed(train: AffectedTrain, kind: TrainKind = TrainKind.PartlyCancelled) = LineTrainEntry(train, kind).missedSection(line6)
        // In the line's order, whichever way the train runs it
        val skipping = train(662, AffectedTrainStatus.SkippingStops, "16:12", from = "7320", to = "3500")
            .copy(skippedStationIds = listOf("8800", "8700", "2940", "no-such-station"))
        assertEquals(DisruptionSection("2940", "8800", listOf("2940", "8700", "8800")), missed(skipping))
        // One said only to end early misses what comes after, either way
        val north = train(664, AffectedTrainStatus.Curtailed, "17:12", from = "7320", to = "3500").copy(actualDestinationStationId = "2960")
        assertEquals(listOf("3500", "2940"), missed(north)?.stationIds)
        val south = train(661, AffectedTrainStatus.Curtailed, "16:05", to = "2960").copy(actualDestinationStationId = "3500")
        assertEquals(listOf("2940", "2960"), missed(south)?.stationIds)
        assertNull(missed(train(1, AffectedTrainStatus.Delayed, "10:00", delay = 9), TrainKind.Delayed))
        assertNull(missed(train(2, AffectedTrainStatus.Cancelled, "10:00"), TrainKind.Cancelled))
    }

    @Test
    fun `displayEntries group by severity keeping departure order`() {
        val list = status(
            disruption("delays", DisruptionKind.Delays, listOf(train(233, AffectedTrainStatus.Delayed, "08:37", delay = 24), train(235, AffectedTrainStatus.Delayed, "09:07", delay = 11))),
            disruption("partly", DisruptionKind.SkippedStops, listOf(train(236, AffectedTrainStatus.SkippingStops, "08:39"), train(238, AffectedTrainStatus.SkippingStops, "09:24")), partly = true),
            disruption("cancelled", DisruptionKind.Cancellations, listOf(train(240, AffectedTrainStatus.Cancelled, "09:57"))),
            disruption("extra", DisruptionKind.ExtraTrains, listOf(train(8001, AffectedTrainStatus.Added, "08:50"))),
        ).trainList()
        assertEquals(listOf(240, 236, 238, 233, 235, 8001), list.displayEntries.map { it.train.trainNumber })
    }

    @Test
    fun `a trains stops reflect late start early end skipped and replacement`() {
        // Late starter from 3500 to 7320 starting at 2960 and skipping 8700 on the way
        val late = train(665, AffectedTrainStatus.SkippingStops, "18:05", delay = 8, from = "3500", to = "7320").copy(
            actualOriginStationId = "2960",
            actualDepartureTime = "2026-09-13T18:15:00",
            skippedStationIds = listOf("3500", "2940", "8700"),
        )
        val stops = LineTrainEntry(late, TrainKind.PartlyCancelled).stops(line6, TestRailLines.catalog)
        assertEquals("3500", stops.first().stationId)
        assertFalse(stops.first().calls)
        assertFalse(stops.first().railBelowRuns)
        assertEquals("2026-09-13T18:05:00", stops.first().time)
        val start = stops.first { it.stationId == "2960" }
        assertTrue(start.calls && start.isEndpoint && !start.railAboveRuns && start.railBelowRuns)
        assertEquals("2026-09-13T18:15:00", start.time)
        val skippedMid = stops.first { it.stationId == "8700" }
        assertFalse(skippedMid.calls)
        assertTrue(skippedMid.railAboveRuns && skippedMid.railBelowRuns)
        // The map marks the one it runs through, not the ones before it sets out
        assertEquals(listOf("8700"), LineTrainEntry(late, TrainKind.PartlyCancelled).passedStops(line6, TestRailLines.catalog))

        // Early terminator with a replacement train
        val replaced = train(660, AffectedTrainStatus.Curtailed, "16:02", from = "3500", to = "7320").copy(
            actualDestinationStationId = "2960",
            replacement = ReplacementTrain(8660, "9200", "7320", "2026-09-13T16:25:00"),
        )
        val entry = LineTrainEntry(replaced, TrainKind.PartlyCancelled)
        val segments = entry.runningSegments(line6)
        assertEquals(2, segments.size)
        assertEquals("3500" to "2960", segments[0].first() to segments[0].last())
        assertEquals("9200" to "7320", segments[1].first() to segments[1].last())
        val replacedStops = entry.stops(line6, TestRailLines.catalog)
        val cut = replacedStops.first { it.stationId == "2960" }
        val resume = replacedStops.first { it.stationId == "9200" }
        assertTrue(cut.calls && cut.isEndpoint && cut.railAboveRuns && !cut.railBelowRuns)
        assertTrue(resume.calls && resume.isEndpoint && !resume.railAboveRuns && resume.railBelowRuns && resume.isReplacementStart)
        assertEquals("2026-09-13T16:25:00", resume.time)
    }

    @Test
    fun `a trains stops leave out the stations its line runs through`() {
        // By day line 1 runs through Hadera West (3100) and Herzliya (3500)
        val line1 = TestRailLines.line("1")
        val curtailed = train(121, AffectedTrainStatus.Curtailed, "14:46", from = "1600", to = "400")
            .copy(actualDestinationStationId = "2300", skippedStationIds = listOf("3500", "3700"))
        val ids = LineTrainEntry(curtailed, TrainKind.PartlyCancelled).stops(line1, TestRailLines.catalog).map { it.stationId }
        assertFalse("3100" in ids)
        // This one was due in Herzliya
        assertTrue("3500" in ids && "3700" in ids)
    }

    @Test
    fun `a trains stops leave out the stations it was not due at on the part it no longer runs`() {
        // Train 799 calls at Hadera West, Netanya, Herzliya and the university, but not at Bet Yehoshu'a (3400)
        val line7 = TestRailLines.line("7")
        val late = train(799, AffectedTrainStatus.SkippingStops, "08:31", from = "3100", to = "680").copy(
            actualOriginStationId = "3700",
            actualDepartureTime = "2026-09-13T09:05:00",
            skippedStationIds = listOf("3100", "3300", "3500", "3600"),
        )
        val stops = LineTrainEntry(late, TrainKind.PartlyCancelled).stops(line7, TestRailLines.catalog)
        assertEquals(listOf("3100", "3300", "3500", "3600", "3700"), stops.take(5).map { it.stationId })
        assertEquals(listOf(false, false, false, false, true), stops.take(5).map { it.calls })
        // Without word of the stations it misses, all of them stay
        val unknown = LineTrainEntry(late.copy(skippedStationIds = null), TrainKind.PartlyCancelled)
        assertTrue(unknown.stops(line7, TestRailLines.catalog).any { it.stationId == "3400" })
    }

    @Test
    fun `a trains stretches around passed stations are not its calling segments`() {
        val line2 = TestRailLines.line("2")
        fun entry(skipped: List<String>) = LineTrainEntry(
            train(268, AffectedTrainStatus.SkippingStops, "16:57", delay = 7, from = "5200", to = "2800").copy(skippedStationIds = skipped),
            TrainKind.PartlyCancelled,
        )
        val found = entry(listOf("5150", "4800", "3500", "3400", "2820")).callingSegments(line2, TestRailLines.catalog)
        assertEquals(listOf("5200" to "5000", "4900" to "3600", "3310" to "3100", "2800" to "2800"), found.map { it.first() to it.last() })
        // A stop between two passed stations stands alone
        assertTrue(listOf("3310") in entry(listOf("3400", "3300")).callingSegments(line2, TestRailLines.catalog))
        val whole = entry(emptyList())
        assertEquals(listOf(whole.route(line2)), whole.callingSegments(line2, TestRailLines.catalog))
    }

    @Test
    fun `a train replaced from its first station shows the replacements time`() {
        val replaced = train(121, AffectedTrainStatus.Cancelled, "14:46")
            .copy(replacement = ReplacementTrain(8121, "3500", "7320", "2026-09-13T15:02:00"))
        val stops = LineTrainEntry(replaced, TrainKind.PartlyCancelled).stops(line6, TestRailLines.catalog)
        assertEquals("2026-09-13T15:02:00", stops.first().time)
        assertTrue(stops.last().calls)
        assertNull(stops.last().time)
    }

    @Test
    fun `a line splits running segments around closed stretches`() {
        val healthy = LineStatus(lineId = "6", level = ServiceStatusLevel.GoodService)
        assertEquals(listOf(line6.stationIds), healthy.runningSegments(line6))

        val suspended = LineStatus(lineId = "6", level = ServiceStatusLevel.Suspended)
        assertTrue(suspended.runningSegments(line6).isEmpty())

        val closure = Disruption(
            id = "works",
            kind = DisruptionKind.Suspension,
            level = ServiceStatusLevel.PartSuspended,
            section = DisruptionSection("9800", "5900", listOf("9800", "9000", "5800", "5900")),
        )
        val segments = LineStatus(lineId = "6", level = ServiceStatusLevel.PartSuspended, disruptions = listOf(closure)).runningSegments(line6)
        assertEquals(2, segments.size)
        // Trains turn back at the two ends of the stretch, so they are still served
        assertEquals(line6.stationIds.first() to "9800", segments[0].first() to segments[0].last())
        assertEquals("5900" to line6.stationIds.last(), segments[1].first() to segments[1].last())
    }

    @Test
    fun `a line runs to the ends of what is announced and up to what the live feed leaves out`() {
        val ids = line6.stationIds
        fun ends(stationIds: List<String>, kind: DisruptionKind, from: String = stationIds.first()): List<Pair<String, String>> {
            val closure = Disruption(
                id = "c",
                kind = kind,
                level = ServiceStatusLevel.PartSuspended,
                section = DisruptionSection(from, stationIds.last(), stationIds),
            )
            return LineStatus(lineId = "6", level = ServiceStatusLevel.PartSuspended, disruptions = listOf(closure))
                .runningSegments(line6).map { it.first() to it.last() }
        }
        // Two neighbours: both have trains, and none between them
        assertEquals(listOf(ids[0] to ids[3], ids[4] to ids.last()), ends(listOf(ids[3], ids[4]), DisruptionKind.Suspension))
        // Nobody turns back at the line's own end
        assertEquals(listOf(ids[2] to ids.last()), ends(ids.take(3), DisruptionKind.Suspension))
        assertEquals(listOf(ids[0] to ids[2], ids[5] to ids.last()), ends(listOf(ids[3], ids[4]), DisruptionKind.Cancellations))
        assertEquals(listOf(ids[0] to ids[4]), ends(ids.drop(5), DisruptionKind.Curtailment))
        // A single station left out goes with the last one served
        assertEquals(listOf(ids[0] to ids[ids.lastIndex - 1]), ends(listOf(ids.last()), DisruptionKind.Curtailment, from = ids[ids.lastIndex - 1]))
    }
}
