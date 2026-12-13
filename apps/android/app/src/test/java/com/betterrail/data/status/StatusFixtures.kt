package com.betterrail.data.status

import java.io.File
import java.time.LocalDateTime

/**
 * The catalogue the tests run against. TODO(rail-lines.json): read `src/main/assets/rail-lines.json` once the
 * generator ships it; until then a copy of the RN catalogue in the file's shape.
 */
object TestRailLines {
    val catalog: RailLines by lazy { RailLines.parse(File("src/test/resources/rail-lines.json").readText()) }

    fun line(id: String): RailLine = catalog.line(id) ?: error("no line $id")
}

/** Israel's wall clock for the tests (a Sunday afternoon). */
val NOW: LocalDateTime = LocalDateTime.of(2026, 9, 13, 13, 0)

/** A naive wall-clock time some minutes from [NOW]. */
fun inMinutes(minutes: Int): String = NOW.plusMinutes(minutes.toLong()).withNano(0).toString().let { if (it.length == 16) "$it:00" else it }
