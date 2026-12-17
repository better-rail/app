package com.betterrail.ui.routelist

import com.betterrail.data.routes.RouteListItem
import java.time.LocalDate
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

data class HourIndexEntry(val hour: Int, val index: Int)

const val HOUR_INDEX_MAX_FONT_SCALE = 1.3f

/**
 * The first route of each hour on [date], or on the list's first day without one. Days before [from] (the evening
 * before a search after midnight) are never indexed: the searched day is. A route that follows the run of another
 * station's trains it rides (`inListOrder`) can leave in an earlier hour than the run's last train: an hour is listed
 * once, at its first route.
 */
fun buildHourIndexEntries(data: List<RouteListItem>, date: LocalDate?, from: LocalDate? = null): List<HourIndexEntry> {
    val entries = mutableListOf<HourIndexEntry>()
    var current = (data.firstOrNull() as? RouteListItem.DateHeader)?.date
    val target = date?.takeUnless { from != null && it < from }
        ?: if (from == null) current else data.firstNotNullOfOrNull { (it as? RouteListItem.DateHeader)?.date?.takeIf { d -> d >= from } }
    data.forEachIndexed { index, item ->
        when (item) {
            is RouteListItem.DateHeader -> current = item.date
            is RouteListItem.AlternativeHeader -> Unit
            is RouteListItem.Route -> if (current == target) {
                val hour = item.route.trains[0].departureTime.hour
                if (entries.lastOrNull()?.let { hour > it.hour } != false) entries += HourIndexEntry(hour, index)
            }
        }
    }
    return entries
}

/** A list's scroll range, estimated from the average height of the rows on screen. */
data class ScrollGeometry(val rowCount: Int, val averageRow: Float, val range: Float) {
    /** How far down the list is, 0 to 1, for the row at the top and how far it's scrolled past. */
    fun fraction(firstIndex: Int, firstOffset: Int): Float = ((firstIndex * averageRow + firstOffset) / range).coerceIn(0f, 1f)

    /** The row and offset into it that put the list at [fraction] of its range. */
    fun position(fraction: Float): Pair<Int, Int> {
        val target = fraction.coerceIn(0f, 1f) * range
        val index = floor(target / averageRow).toInt().coerceIn(0, max(rowCount - 1, 0))
        return index to (target - index * averageRow).roundToInt().coerceAtLeast(0)
    }

    companion object {
        fun of(rowCount: Int, averageRow: Float, viewport: Int, padding: Int): ScrollGeometry? {
            if (rowCount <= 0 || averageRow <= 0f) return null
            return ScrollGeometry(rowCount, averageRow, max(1f, rowCount * averageRow + padding - viewport))
        }
    }
}

enum class RowKind { Route, DateHeader, Other }

data class VisibleRow(val index: Int, val offset: Int, val size: Int, val kind: RowKind)

/**
 * The first route at least half visible (RN itemVisiblePercentThreshold 50), or -1.
 * A pinned date header overlaps the rows under it, so the part it covers doesn't count.
 */
fun topRouteIndex(rows: List<VisibleRow>, viewportStart: Int, viewportEnd: Int): Int {
    var best = -1
    for (row in rows) {
        if (row.kind != RowKind.Route || row.size <= 0 || (best >= 0 && row.index >= best)) continue
        val top = max(row.offset, viewportStart)
        val bottom = min(row.offset + row.size, viewportEnd)
        var visible = bottom - top
        if (visible <= 0) continue
        for (header in rows) {
            if (header.kind != RowKind.DateHeader) continue
            val covered = min(bottom, header.offset + header.size) - max(top, header.offset)
            if (covered > 0) visible -= covered
        }
        if (visible * 2 >= row.size) best = row.index
    }
    return best
}
