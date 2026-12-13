package com.betterrail.ui.status

import com.betterrail.data.status.LabelSide
import com.betterrail.data.status.LinePath
import com.betterrail.data.status.LineStatus
import com.betterrail.data.status.LineStretch
import com.betterrail.data.status.MapBox
import com.betterrail.data.status.MapConstants
import com.betterrail.data.status.MapPoint
import com.betterrail.data.status.PathCommand
import com.betterrail.data.status.PlacedLabel
import com.betterrail.data.status.RailMapModel
import com.betterrail.data.status.StationMark
import com.betterrail.data.status.DisruptionKind
import com.betterrail.data.status.linePathBetween
import com.betterrail.data.status.lineStretch
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong

// The network map's view and drawing logic that needs no canvas (RN components/rail-map/rail-map.tsx): which part of
// the map a view frames, what a disruption flags on it, and where the exit arrows go. Map units for the drawing; dp
// for the view, as RN's points.

/** Blank margin around the drawing, in map units. */
internal object MapPad {
    const val LEFT = 1.0
    const val RIGHT = 1.0
    const val TOP = 2.0
    const val BOTTOM = 3.0
}

internal const val MIN_ZOOM = 0.9
internal const val MAX_ZOOM = 6.0

/** How close (in map units) a tap must be to a line to select it. */
internal const val TAP_TOLERANCE = 2.5

/** How close (in map units) a tap must be to a station's marker; markers sit on lines, so they come first. */
internal const val STATION_TAP_TOLERANCE = 1.8

/** How far in the map zooms on a station, relative to the whole width fitting the view. */
private const val STATION_ZOOM = 3.0

/** The most a disruption's stretch is zoomed in on, relative to the whole width fitting the view. */
private const val SECTION_ZOOM = 2.0

/** Room around a disruption's stretch, in map units: the names on either side. */
private const val SECTION_MARGIN_X = 22.0
private const val SECTION_MARGIN_Y = 0.0

/** The stations shown past each end of a disruption's stretch, to place it on the line. */
internal const val SECTION_CONTEXT_STATIONS = 1

/** The halo around a selected station: `pad` is the room past the marker. */
internal object SelectedStationHalo {
    const val PAD = 1.1
    const val RIM = 0.24
    const val GLOW = 1.4
}

/**
 * The lanes' west-to-east order (packages/rail-lines map-layout.ts `LANE_RANK`): lines are drawn in it, so a line
 * crossing its neighbours is drawn over the ones it leaves behind. Not in rail-lines.json.
 */
private val LANE_RANK = mapOf(
    "9" to -3.0, "6" to -2.0, "5" to -1.0, "25" to -1.0, "2" to 0.0, "4" to 0.5, "3X" to 1.0, "3" to 2.0, "1" to 3.0,
    "7" to 4.0, "10" to 7.0, "11" to 8.0, "12" to 8.0, "8" to 9.0,
)

/** A view of the map: map units → dp, then moved. */
data class MapViewport(val scale: Double, val translateX: Double, val translateY: Double) {
    fun toMap(x: Double, y: Double) = MapPoint((x - translateX) / scale, (y - translateY) / scale)
}

/** The view's size and the edges other UI covers, in dp. */
data class MapFrame(val width: Double, val height: Double, val insetTop: Double = 0.0, val insetBottom: Double = 0.0) {
    /** What the insets leave uncovered, never less than a quarter of the view should they be excessive. */
    val visibleHeight: Double get() = max(height - insetTop - insetBottom, height / 4)
}

private fun RailMapModel.fitWidth(width: Double) = width / (bounds.width + MapPad.LEFT + MapPad.RIGHT)

private class Extent(points: List<MapPoint>) {
    val minX = points.minOf { it.x }
    val maxX = points.maxOf { it.x }
    val minY = points.minOf { it.y }
    val maxY = points.maxOf { it.y }
}

/** The view that shows the whole map width from below the top inset, or the line's extent between the insets. */
fun initialViewport(model: RailMapModel, frame: MapFrame, focus: LinePath? = null): MapViewport {
    val fitWidth = model.fitWidth(frame.width)
    if (focus == null || focus.vertices.isEmpty() || frame.height == 0.0) {
        return MapViewport(fitWidth, MapPad.LEFT * fitWidth, MapPad.TOP * fitWidth + frame.insetTop)
    }
    val e = Extent(focus.vertices)
    // Room for the names on either side of the line
    val margin = 26.0
    val width = e.maxX - e.minX + margin * 2
    val height = e.maxY - e.minY + margin
    val scale = min(max(min(frame.width / width, frame.visibleHeight / height), fitWidth * MIN_ZOOM), fitWidth * MAX_ZOOM)
    return centred(frame, (e.minX + e.maxX) / 2, (e.minY + e.maxY) / 2, scale)
}

/**
 * The view framing a stretch of a line, as a picture of a disruption: the stretch and the names beside it fill the
 * view, zoomed in only so far that the names stay a readable size.
 */
fun sectionViewport(model: RailMapModel, frame: MapFrame, stretch: List<MapPoint>): MapViewport {
    val fitWidth = model.fitWidth(frame.width)
    val e = Extent(stretch)
    val width = e.maxX - e.minX + SECTION_MARGIN_X * 2
    val height = e.maxY - e.minY + SECTION_MARGIN_Y * 2
    val fit = min(frame.width / width, frame.visibleHeight / height)
    val scale = min(max(fit, fitWidth * MIN_ZOOM), fitWidth * SECTION_ZOOM)
    return centred(frame, (e.minX + e.maxX) / 2, (e.minY + e.maxY) / 2, scale)
}

/** The view zoomed in on a point, centred in the part of the view the insets leave uncovered. */
fun pointViewport(model: RailMapModel, frame: MapFrame, point: MapPoint): MapViewport {
    val fitWidth = model.fitWidth(frame.width)
    val scale = min(max(fitWidth * STATION_ZOOM, fitWidth * MIN_ZOOM), fitWidth * MAX_ZOOM)
    return centred(frame, point.x, point.y, scale)
}

private fun centred(frame: MapFrame, x: Double, y: Double, scale: Double) =
    MapViewport(scale, frame.width / 2 - x * scale, frame.insetTop + frame.visibleHeight / 2 - y * scale)

/** The zoom range: from a little under the whole width fitting the view to six times that. */
fun zoomRange(model: RailMapModel, width: Double): ClosedFloatingPointRange<Double> {
    val fitWidth = model.fitWidth(width)
    return fitWidth * MIN_ZOOM..fitWidth * MAX_ZOOM
}

data class TranslationBounds(val minX: Double, val maxX: Double, val minY: Double, val maxY: Double) {
    fun clampX(x: Double) = min(max(x, minX), maxX)
    fun clampY(y: Double) = min(max(y, minY), maxY)
}

/** How far the drawing may be moved at [scale]: it stays in the uncovered part of the view, with half of it as overscroll at most. */
fun translationBounds(model: RailMapModel, frame: MapFrame, scale: Double): TranslationBounds {
    val w = (model.bounds.width + MapPad.LEFT + MapPad.RIGHT + MapPad.LEFT) * scale
    val h = (model.bounds.height + MapPad.TOP + MapPad.BOTTOM) * scale
    val visibleTop = frame.insetTop
    val visibleBottom = frame.height - frame.insetBottom
    val visibleMid = (visibleTop + visibleBottom) / 2
    return TranslationBounds(
        minX = min(frame.width - w, frame.width / 2),
        maxX = max(MapPad.LEFT * scale, frame.width / 2),
        minY = min(visibleBottom - h, visibleMid),
        maxY = max(visibleTop, visibleMid),
    )
}

/** The stretch a disruption map frames: [section] on the line, a station further at each end; null when it isn't on the line. */
fun focusStretch(line: LinePath?, fromStationId: String?, toStationId: String?, c: MapConstants): LineStretch? {
    if (line == null || fromStationId == null || toStationId == null) return null
    return lineStretch(line, fromStationId, toStationId, SECTION_CONTEXT_STATIONS, c.endStationRoom)?.takeIf { it.vertices.isNotEmpty() }
}

/**
 * How tall a picture of a disruption's stretch should be at [width] dp to show it at the zoom it is framed at, within
 * [minHeight] and [maxHeight]; [insets] is the room kept above and below it (RN `railMapSectionHeight`).
 */
fun railMapSectionHeight(
    model: RailMapModel,
    c: MapConstants,
    lineId: String,
    fromStationId: String,
    toStationId: String,
    width: Double,
    minHeight: Double,
    maxHeight: Double,
    insets: Double = 0.0,
): Double {
    val stretch = focusStretch(model.line(lineId), fromStationId, toStationId, c)
    if (stretch == null || width == 0.0) return minHeight
    val e = Extent(stretch.framed)
    val fitWidth = model.fitWidth(width)
    val scale = min(width / (e.maxX - e.minX + SECTION_MARGIN_X * 2), fitWidth * SECTION_ZOOM)
    val height = (e.maxY - e.minY + SECTION_MARGIN_Y * 2) * scale + insets
    // JavaScript's Math.round: halves up
    return Math.floor(height.coerceIn(minHeight, maxHeight) + 0.5)
}

/** A disrupted stretch of a line. */
data class DisruptedSection(
    val key: String,
    val lineId: String,
    val color: String,
    val path: List<PathCommand>,
    /** Whether the line fades along the stretch: trains don't run it. Skipped stops only get badges */
    val fade: Boolean,
    /** The stations the disruption concerns */
    val stationIds: List<String>,
)

fun collectDisruptedSections(model: RailMapModel, lines: List<LineStatus>?, c: MapConstants): List<DisruptedSection> {
    if (lines == null) return emptyList()
    val sections = mutableListOf<DisruptedSection>()
    for (lineStatus in lines) {
        val line = model.line(lineStatus.lineId) ?: continue
        for (disruption in lineStatus.disruptions) {
            val section = disruption.section ?: continue
            val path = linePathBetween(line, section.fromStationId, section.toStationId, c.cornerRadius) ?: continue
            sections += DisruptedSection(
                key = "${line.lineId}:${disruption.id}",
                lineId = line.lineId,
                color = line.color,
                path = path,
                fade = disruption.kind != DisruptionKind.SkippedStops,
                stationIds = section.stationIds,
            )
        }
    }
    return sections
}

/** A disruption badge: a capsule from [from] to [to] (a disc when they meet) with a "!" on [mid]. */
data class MapBadge(val key: String, val from: MapPoint, val to: MapPoint) {
    val mid: MapPoint get() = MapPoint((from.x + to.x) / 2, (from.y + to.y) / 2)
}

/**
 * On an affected line, the badge takes the marker's place on that lane; neighbouring affected lanes share one badge
 * capsule (lines dimmed by a selection get none).
 */
fun disruptionBadges(model: RailMapModel, disrupted: List<DisruptedSection>, selectedLineId: String?): List<MapBadge> {
    val affected = LinkedHashMap<String, MutableSet<String>>()
    for (section in disrupted) {
        if (selectedLineId != null && section.lineId != selectedLineId) continue
        for (id in section.stationIds) affected.getOrPut(id) { mutableSetOf() } += section.lineId
    }
    val out = mutableListOf<MapBadge>()
    for (mark in model.marks) {
        val lines = affected[mark.stationId] ?: continue
        val run = mutableListOf<MapPoint>()
        fun flush() {
            if (run.isNotEmpty()) out += MapBadge("${mark.stationId}:${out.size}", run.first(), run.last())
            run.clear()
        }
        for (lane in mark.lanes) {
            if (!lane.calls || lane.lineId !in lines) {
                if (lane.calls) flush()
                continue
            }
            val last = run.lastOrNull()
            if (last == null || last.x != lane.point.x || last.y != lane.point.y) run += lane.point
        }
        flush()
    }
    return out
}

/** West to east, so a line crossing its neighbours is drawn over the ones it leaves behind; the selected line on top. */
fun orderedLines(model: RailMapModel, selectedLineId: String?): List<LinePath> =
    model.lines.sortedWith(compareBy<LinePath> { it.lineId == selectedLineId }.thenBy { LANE_RANK[it.lineId] ?: 0.0 })

/** Whether the station is on the selected line (all are, with none selected). */
fun isOnSelectedLine(mark: StationMark, selectedLineId: String?): Boolean =
    selectedLineId == null || mark.lanes.any { it.calls && it.lineId == selectedLineId }

/** The selected station's halo: centred on its marker, reaching a little past it. */
fun selectedStationHalo(model: RailMapModel, stationId: String?): Pair<MapPoint, Double>? {
    val mark = model.mark(stationId) ?: return null
    val radius = hypot(mark.box.right - mark.box.left, mark.box.bottom - mark.box.top) / 2
    return mark.centre to radius + SelectedStationHalo.PAD
}

// --- names -----------------------------------------------------------------------------------------

/** The pitch between the lines of a wrapped name: tighter than the font's natural line box. */
fun linePitch(size: Double, c: MapConstants): Double = size * c.labelLineHeight

/** The height a name of [lines] lines fills, each line's box [lineHeight] tall, set at the tight pitch. */
fun blockHeight(lineHeight: Double, lines: Int, size: Double, c: MapConstants): Double = lineHeight + (lines - 1) * linePitch(size, c)

private val TWO_PART = Regex("\\s[-–]\\s")
private val TWO_PART_SEPARATOR = Regex("\\s+[-–]\\s+")

/**
 * A two-part name ("Petah Tikva - Segula") that doesn't fit on one line ([wraps]) is set as two lines without the
 * dash, as the Tube map wraps its names.
 */
fun wrappedName(text: String, wraps: (String) -> Boolean): String =
    if (!TWO_PART.containsMatchIn(text)) text else if (wraps(text)) text.replace(TWO_PART_SEPARATOR, "\n") else text

/** How far above the marker's centre the letters still read on device once centred on their ink, in font sizes. */
private const val LETTERS_OPTICAL_SHIFT = 0.1

/** A placed name's lines, laid out: [lineTops] for each line, [x] and [width] the box they align in, [ink] for taps. */
data class LabelLayout(val stationId: String, val side: LabelSide, val x: Double, val width: Double, val lineTops: List<Double>, val ink: MapBox)

/**
 * Where a placed name's lines go (RN `buildLabel`): [lineWidths] are its lines' widths, [lineHeight] one line's box,
 * [baseline] the first line's baseline in its box, and [inkMiddle] the middle of its letters' ink relative to the
 * baseline (negative: above it). Beside a marker the letters, not the line box, are centred on it.
 */
fun layoutLabel(label: PlacedLabel, lineWidths: List<Double>, lineHeight: Double, baseline: Double, inkMiddle: Double, size: Double, c: MapConstants): LabelLayout {
    val lines = max(1, lineWidths.size)
    val pitch = linePitch(size, c)
    val height = blockHeight(lineHeight, lines, size, c)
    val x = when (label.side) {
        LabelSide.Left -> label.anchor.x - label.maxWidth
        LabelSide.Right -> label.anchor.x
        else -> label.anchor.x - label.maxWidth / 2
    }
    val lettersMiddle = baseline + (lines - 1) * pitch / 2 + inkMiddle - LETTERS_OPTICAL_SHIFT * size
    val top = when (label.side) {
        LabelSide.Above -> label.anchor.y - height
        LabelSide.Below -> label.anchor.y
        else -> label.anchor.y - lettersMiddle
    }
    val inkWidth = min(lineWidths.maxOrNull() ?: 0.0, label.maxWidth)
    val inkLeft = when (label.side) {
        LabelSide.Left -> x + label.maxWidth - inkWidth
        LabelSide.Right -> x
        else -> x + (label.maxWidth - inkWidth) / 2
    }
    return LabelLayout(
        stationId = label.stationId,
        side = label.side,
        x = x,
        width = label.maxWidth,
        lineTops = List(lines) { top + it * pitch },
        ink = MapBox(inkLeft, top, inkLeft + inkWidth, top + height),
    )
}

/** The station whose name is under [p], with a little slack around the letters. */
fun labelAt(labels: List<LabelLayout>, p: MapPoint): String? {
    val slack = 0.6
    return labels.firstOrNull { p.x >= it.ink.left - slack && p.x <= it.ink.right + slack && p.y >= it.ink.top - slack && p.y <= it.ink.bottom + slack }?.stationId
}

/** The aeroplane's centre beside the airport's name, [height] its glyph's height. */
fun planeCentre(label: LabelLayout, height: Double): MapPoint {
    val x = if (label.side == LabelSide.Left) label.ink.left - height * 0.7 else label.ink.right + height * 0.7
    return MapPoint(x, (label.ink.top + label.ink.bottom) / 2)
}

/**
 * In a still picture of a stretch, a city's name whose corner of the frame is cut off is lifted into the part of the
 * frame in view, so the frame still says which city it is: the name's new top, or [top] as it was.
 */
fun liftedCityCaptionTop(frame: MapBox, top: Double, height: Double, view: MapViewport, viewHeight: Double, pad: Double): Double {
    val visibleTop = -view.translateY / view.scale
    val visibleBottom = (viewHeight - view.translateY) / view.scale
    if (frame.bottom <= visibleTop || frame.top >= visibleBottom) return top
    if (top + height <= visibleBottom - pad / 2) return top
    return max(frame.top + pad, visibleBottom - pad - height)
}

// --- exit arrows -----------------------------------------------------------------------------------

/** Between the line and its exit arrow, in dp. */
private const val EXIT_GAP = 4.0

/** An exit's arrowhead, in dp: its tip's distance from the view's edge, its length and its width. */
internal object ExitArrow {
    const val TIP = 3.0
    const val LENGTH = 8.0
    const val WIDTH = 11.0
}

/** An exit's name, in dp: its line height, set level with the arrowhead, and a rough width per letter. */
internal object ExitRow {
    const val HEIGHT = 16.0
    const val OFFSET = ExitArrow.TIP + ExitArrow.LENGTH / 2 - 8
    const val LETTER = 7.5
}

enum class ExitEdge { Top, Bottom }

/**
 * Where the line goes on past a framed stretch: an arrowhead on the line at [x] on the [edge], and its name, with the
 * edge of the name nearest the line at [at], the name running away from the line on [side] (dp, left to right).
 */
data class MapExit(val edge: ExitEdge, val x: Double, val at: Double, val side: LabelSide, val label: String)

/** The arrowhead's outline (tip, one barb, notch, the other barb), pointing out of the view. */
fun exitArrowhead(x: Double, edge: ExitEdge, height: Double): List<MapPoint> {
    val out = if (edge == ExitEdge.Top) -1 else 1
    val tipY = if (edge == ExitEdge.Top) ExitArrow.TIP else height - ExitArrow.TIP
    val baseY = tipY - out * ExitArrow.LENGTH
    val half = ExitArrow.WIDTH / 2
    // A shallow notch in the base, so it reads as an arrowhead rather than a triangle
    val notchY = baseY + out * ExitArrow.LENGTH * 0.3
    return listOf(MapPoint(x, tipY), MapPoint(x + half, baseY), MapPoint(x, notchY), MapPoint(x - half, baseY))
}

/** The bit of the line between an arrowhead's tip and the view's edge, [width] across, to paint out. */
fun exitStub(x: Double, edge: ExitEdge, height: Double, width: Double): MapBox {
    val top = if (edge == ExitEdge.Top) 0.0 else height - ExitArrow.TIP - 1
    val bottom = if (edge == ExitEdge.Top) ExitArrow.TIP + 1 else height
    return MapBox(x - width / 2, top, x + width / 2, bottom)
}

/** Where, in dp across the view, the line leaves it through the top or bottom edge, walking out from [from]. */
private fun edgeCrossing(vertices: List<MapPoint>, from: Int, step: Int, view: MapViewport, edgeY: Double): Double? {
    fun toPx(v: MapPoint) = MapPoint(v.x * view.scale + view.translateX, v.y * view.scale + view.translateY)
    var i = from
    while (i + step >= 0 && i + step < vertices.size) {
        val a = toPx(vertices[i])
        val b = toPx(vertices[i + step])
        if ((a.y - edgeY) * (b.y - edgeY) <= 0 && a.y != b.y) return a.x + ((edgeY - a.y) / (b.y - a.y)) * (b.x - a.x)
        i += step
    }
    return null
}

/**
 * An arrow at the top and bottom of the view for each end of the stretch the line goes on past: beside the line where
 * it leaves the view, moved out past whatever else is at its height (names, station markers, the lanes beside it), on
 * the side where it stays closest to the line, within the view. [labelInks] are the placed names' ink boxes.
 */
fun stretchExits(
    model: RailMapModel,
    c: MapConstants,
    line: LinePath,
    stretch: LineStretch,
    view: MapViewport,
    frame: MapFrame,
    labelInks: List<MapBox>,
    label: (beyond: List<String>, framed: List<String>) -> String?,
): List<MapExit> {
    if (stretch.vertices.isEmpty()) return emptyList()
    val firstOnTop = stretch.vertices.first().y <= stretch.vertices.last().y
    class End(val stationId: String, val beyond: List<String>, val step: Int, val edge: ExitEdge)
    val ends = listOf(
        End(stretch.stationIds.first(), stretch.before, -1, if (firstOnTop) ExitEdge.Top else ExitEdge.Bottom),
        End(stretch.stationIds.last(), stretch.after, 1, if (firstOnTop) ExitEdge.Bottom else ExitEdge.Top),
    )
    fun toRect(box: MapBox) = MapBox(
        box.left * view.scale + view.translateX,
        box.top * view.scale + view.translateY,
        box.right * view.scale + view.translateX,
        box.bottom * view.scale + view.translateY,
    )
    // Everything an arrow's row must keep off: the names, the station markers, and each lane's segments
    val casing = c.lineCasing / 2 * view.scale
    val obstacles = labelInks.map(::toRect) + model.marks.map { toRect(it.box) } + model.lines.flatMap { l ->
        (1 until l.vertices.size).map { i ->
            val a = l.vertices[i - 1]
            val b = l.vertices[i]
            val rect = toRect(MapBox(min(a.x, b.x), min(a.y, b.y), max(a.x, b.x), max(a.y, b.y)))
            rect.copy(left = rect.left - casing, right = rect.right + casing)
        }
    }
    return ends.mapNotNull { end ->
        val name = if (end.beyond.isNotEmpty()) label(end.beyond, stretch.stationIds) else null
        val index = line.stationIndex[end.stationId]
        if (name == null || index == null) return@mapNotNull null
        val x = edgeCrossing(line.vertices, index, end.step, view, if (end.edge == ExitEdge.Top) 0.0 else frame.height) ?: return@mapNotNull null
        val width = name.length * ExitRow.LETTER
        val top = if (end.edge == ExitEdge.Top) ExitRow.OFFSET else frame.height - ExitRow.OFFSET - ExitRow.HEIGHT
        val inRow = obstacles.filter { it.top < top + ExitRow.HEIGHT && it.bottom > top }
        // From beside the line outward, stepping past each thing in the way, until the row is clear
        fun place(side: LabelSide): Double? {
            val clear = ExitArrow.WIDTH / 2 + EXIT_GAP
            var at = if (side == LabelSide.Right) x + clear else x - clear
            var moved = true
            while (moved) {
                moved = false
                val left = if (side == LabelSide.Right) at else at - width
                val right = left + width
                for (o in inRow) {
                    if (o.left < right && o.right > left) {
                        at = if (side == LabelSide.Right) o.right + EXIT_GAP else o.left - EXIT_GAP
                        moved = true
                        break
                    }
                }
            }
            val fitsView = if (side == LabelSide.Right) at + width <= frame.width else at - width >= 0
            return if (fitsView) at else null
        }
        val right = place(LabelSide.Right)
        val left = place(LabelSide.Left)
        if (right == null && left == null) return@mapNotNull null
        val side = if (left == null || (right != null && right - x <= x - left)) LabelSide.Right else LabelSide.Left
        MapExit(end.edge, x, if (side == LabelSide.Right) right!! else left!!, side, name)
    }
}

/** A "!" for a badge disc of radius [r] centred on [p]: the bar (left, top, width, height, corner radius) and the dot. */
data class Exclamation(val bar: MapBox, val barRadius: Double, val dot: MapPoint, val dotRadius: Double)

fun exclamation(p: MapPoint, r: Double): Exclamation {
    val s = r / 1.4
    return Exclamation(
        bar = MapBox(p.x - 0.24 * s, p.y - 0.95 * s, p.x + 0.24 * s, p.y + 0.2 * s),
        barRadius = 0.24 * s,
        dot = MapPoint(p.x, p.y + 0.62 * s),
        dotRadius = 0.27 * s,
    )
}

/** Mixes a hex colour towards the map's background: the pale rendering of a suspended stretch (map-theme.ts `paleColor`). */
fun paleColor(hex: String, background: String, amount: Double = 0.6): String {
    fun channels(h: String): List<Int> {
        val clean = h.removePrefix("#")
        val full = if (clean.length == 3) clean.map { "$it$it" }.joinToString("") else clean
        return listOf(0, 2, 4).map { full.substring(it, it + 2).toInt(16) }
    }
    val a = channels(hex)
    val b = channels(background)
    // JavaScript's Math.round: halves up
    return "#" + a.indices.joinToString("") { i -> (a[i] + (b[i] - a[i]) * amount + 0.5).let { Math.floor(it).roundToLong() }.toString(16).padStart(2, '0') }
}
