package com.betterrail.data.status

import java.io.File
import java.time.LocalDateTime

/** The catalogue the tests run against: the app's own, as packages/rail-lines generates it. */
object TestRailLines {
    val catalog: RailLines by lazy { RailLines.parse(File("src/main/assets/rail-lines.json").readText()) }

    fun line(id: String): RailLine = catalog.line(id) ?: error("no line $id")
}

/** Israel's wall clock for the tests (a Sunday afternoon). */
val NOW: LocalDateTime = LocalDateTime.of(2026, 9, 13, 13, 0)

/** A naive wall-clock time some minutes from [NOW]. */
fun inMinutes(minutes: Int): String = NOW.plusMinutes(minutes.toLong()).withNano(0).toString().let { if (it.length == 16) "$it:00" else it }

/**
 * 121 to the airport ending in Haifa Center, and 8121 taking over from Hof HaCarmel: Bat Galim has neither. Without
 * the replacement, nothing runs beyond Haifa Center.
 */
fun partlyCancelled(replaced: Boolean = true): Disruption {
    val missed = if (replaced) listOf("2200") else listOf("2200", "2300", "2800", "3600", "3700", "4600", "4900", "8600")
    return Disruption(
        id = "partly",
        kind = DisruptionKind.SkippedStops,
        level = if (replaced) ServiceStatusLevel.MinorDelays else ServiceStatusLevel.SevereDelays,
        section = DisruptionSection(missed.first(), missed.last(), missed),
        partlyCancelled = true,
        trains = listOf(
            AffectedTrain(
                trainNumber = 121, status = AffectedTrainStatus.Curtailed, originStationId = "1600", destinationStationId = "8600",
                departureTime = "2026-09-13T14:46:00", arrivalTime = "2026-09-13T16:48:00",
                actualDestinationStationId = "2100", skippedStationIds = missed,
            ),
        ),
    )
}
