package com.betterrail.ui.routelist

import com.betterrail.data.routes.RouteListItem
import java.time.LocalDate
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

data class HourIndexEntry(val hour: Int, val index: Int)

const val HOUR_INDEX_MAX_FONT_SCALE = 1.3f
const val HOUR_LABEL_SIZE = 11f
const val HOUR_LABEL_LINE_HEIGHT = 17f

// Keeps the first and last labels off the list's edges
private const val VERTICAL_INSET = 16f

/**
 * The first route of each hour on [date], or on the list's first day without one. Days before [from] (the evening
 * before a search after midnight) are never indexed: the searched day is.
 */
fun buildHourIndexEntries(data: List<RouteListItem>, date: LocalDate?, from: LocalDate? = null): List<HourIndexEntry> {
    val entries = mutableListOf<HourIndexEntry>()
    var current = (data.firstOrNull() as? RouteListItem.DateHeader)?.date
    val target = date?.takeUnless { from != null && it < from }
        ?: if (from == null) current else data.firstNotNullOfOrNull { (it as? RouteListItem.DateHeader)?.date?.takeIf { d -> d >= from } }
    data.forEachIndexed { index, item ->
        when (item) {
            is RouteListItem.DateHeader -> current = item.date
            is RouteListItem.Route -> if (current == target) {
                val hour = item.route.trains[0].departureTime.hour
                if (entries.lastOrNull()?.hour != hour) entries += HourIndexEntry(hour, index)
            }
        }
    }
    return entries
}

/** The row under the finger; [y] is measured from the top of the touch area, which starts [slop] above the bar. */
fun hourIndexAt(y: Float, slop: Float, barHeight: Float, count: Int): Int {
    if (barHeight <= 0f || count <= 0) return -1
    return floor((y - slop) / (barHeight / count)).toInt().coerceIn(0, count - 1)
}

/** The bubble's top, centred on row [index] of a bar at [barTop] and kept inside the container (RN trackTouch). */
fun bubbleTop(index: Int, count: Int, barTop: Float, barHeight: Float, bubbleHeight: Float, containerHeight: Float): Float {
    val rowHeight = barHeight / count
    val rowCentre = barTop + index * rowHeight + rowHeight / 2
    return min(max(rowCentre - bubbleHeight / 2, 0f), containerHeight - bubbleHeight)
}

/** Labels follow the system text size up to 1.3×, but shrink so every hour fits in [availableHeight] (dp). */
fun hourLabelScale(fontScale: Float, availableHeight: Float, count: Int): Float {
    val fit = if (availableHeight > 0f && count > 0) (availableHeight - VERTICAL_INSET) / (count * HOUR_LABEL_LINE_HEIGHT) else Float.POSITIVE_INFINITY
    return minOf(fontScale, HOUR_INDEX_MAX_FONT_SCALE, fit)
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
