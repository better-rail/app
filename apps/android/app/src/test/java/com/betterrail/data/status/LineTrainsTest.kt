package com.betterrail.data.status

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// The line page's one list of trains, and the end of the line several of them leave out (iOS LineTrainsTests.swift)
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
        ).trainList(null)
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
        assertNull(list.stretch)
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
        ).trainList(null)
        assertEquals(listOf(TrainKind.Cancelled, TrainKind.PartlyCancelled), list.entries.map { it.kind })
        // The one that changes its route is the one kept
        assertEquals("4100", list.entries.last().earlyDestination)
        assertNull(list.entries.last().lateOrigin)
    }

    private fun partly(number: Int, time: String, from: String, to: String) =
        train(number, AffectedTrainStatus.SkippingStops, time).copy(notRunning = TrainStretch(from, to))

    @Test
    fun `the end of the line several trains leave out is one stretch`() {
        fun stretch(vararg trains: AffectedTrain) =
            status(disruption("partly", DisruptionKind.SkippedStops, trains.toList(), partly = true)).trainList(line6).stretch

        // Two trains that start at Rosh HaAyin North and Bnei Brak leave out the line as far as Bnei Brak
        val north = stretch(partly(661, "16:05", "3500", "8800"), partly(663, "17:05", "4100", "3500"))
        assertEquals(MissedStretch("3500", "4100"), north)

        // The other end of the line
        val south = stretch(partly(661, "16:05", "9700", "7320"), partly(663, "17:05", "7300", "7320"))
        assertEquals(MissedStretch("7320", "9700"), south)

        // One train is no pattern; a stretch in the middle, or two apart, is no end of the line; nor is all of it
        assertNull(stretch(partly(661, "16:05", "3500", "8800")))
        assertNull(stretch(partly(661, "16:05", "8800", "4100"), partly(663, "17:05", "8700", "4100")))
        assertNull(stretch(partly(661, "16:05", "3500", "8800"), partly(663, "17:05", "7300", "7320")))
        assertNull(stretch(partly(661, "16:05", "3500", "7320"), partly(663, "17:05", "3500", "7320")))
        // Stations the line doesn't have tell nothing
        assertNull(stretch(partly(661, "16:05", "3500", "1600"), partly(663, "17:05", "3500", "8800")))
    }

    @Test
    fun `the list's trains go by the way they head along the line`() {
        val south = train(661, AffectedTrainStatus.Delayed, "16:05", delay = 9)
        val north = train(662, AffectedTrainStatus.Cancelled, "16:12", from = "7320", to = "3500")
        // Ends short of the terminus by its timetable, and still heads that way
        val short = train(663, AffectedTrainStatus.Delayed, "17:05", delay = 9, to = "4100")
        // Leaves the line's stations: it goes the way of the trains numbered even like it
        val away = train(664, AffectedTrainStatus.Delayed, "17:12", delay = 9, from = "3500", to = "1600")
        val list = status(disruption("d", DisruptionKind.Delays, listOf(south, north, short, away))).trainList(line6)

        // The way the line's name reads comes first
        val directions = directionsOf(list.entries, line6)
        assertEquals(listOf("7320", "3500"), directions.map { it.towardsStationId })
        assertEquals(listOf(listOf(661, 663), listOf(662, 664)), directions.map { group -> group.entries.map { it.train.trainNumber } })

        // A part of the list keeps the ways the whole of it knows
        assertEquals(listOf("3500"), directionsOf(list.entries.filter { it.train.trainNumber == 664 }, line6, among = list.entries).map { it.towardsStationId })
        // With no line to go by, a train heads where it ends
        assertEquals(listOf("7320", "3500", "4100", "1600"), directionsOf(list.entries, null).map { it.towardsStationId })
    }

    @Test
    fun `a disruption with more to tell than its trains has a notice`() {
        val section = DisruptionSection("3500", "8800", listOf("3500", "8800"))
        val plain = disruption("d", DisruptionKind.Delays, listOf(train(1, AffectedTrainStatus.Delayed, "10:00", delay = 9)))
        assertFalse(plain.hasNotice)
        assertTrue(plain.copy(section = section).hasNotice)
        // A partly cancelled train's stretch is told on the train itself
        assertFalse(plain.copy(section = section, partlyCancelled = true).hasNotice)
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
}
