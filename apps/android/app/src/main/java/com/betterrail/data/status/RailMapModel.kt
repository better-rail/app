package com.betterrail.data.status

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.math.BigDecimal
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.tan

// The Service Status map's model, as packages/catalogue exports it to status-map.json (`maps`, `mapLayout`,
// `mapPalette`), and the runtime parts of RN's rail-map-model.ts the renderer needs: placing the names
// (which needs the real text's size), the bends' arcs, stretches of a line, and the hit tests. Everything is in map
// units; plain Kotlin, so the JVM tests run it.

@Serializable
data class MapPoint(val x: Double, val y: Double)

@Serializable
data class MapBox(val left: Double, val top: Double, val right: Double, val bottom: Double)

@Serializable
data class MapSize(val width: Double, val height: Double)

/** Which side of its marker a station's name goes. */
@Serializable
enum class LabelSide(val key: String) {
    @SerialName("left") Left("left"),
    @SerialName("right") Right("right"),
    @SerialName("above") Above("above"),
    @SerialName("below") Below("below"),
}

@Serializable
enum class MarkerKind {
    /** A calling point */
    @SerialName("stop") Stop,

    /** Trains may pass without stopping: a disc with a grey ring */
    @SerialName("irregular") Irregular,

    /** Trains of the line end here: a dot in the capsule */
    @SerialName("terminal") Terminal,
}

/** One line's lane through a station; [calls] is false where the line only runs through. */
@Serializable
data class StationLane(val lineId: String, val point: MapPoint, val calls: Boolean, val kind: MarkerKind = MarkerKind.Stop)

@Serializable
data class MapCapsule(val from: MapPoint, val to: MapPoint)

@Serializable
data class StationMark(
    val stationId: String,
    /** The station's grid position */
    val node: MapPoint,
    /** The middle of its calling lanes: where the view centres on it */
    val centre: MapPoint,
    /** Every served line through the station, west to east (or south to north) */
    val lanes: List<StationLane>,
    /** White capsules over runs of neighbouring calling lanes (a run of one is a disc) */
    val capsules: List<MapCapsule> = emptyList(),
    /** Lanes trains may pass: a disc of their own, ringed in grey */
    val irregular: List<MapPoint> = emptyList(),
    /** Lanes with a terminal dot */
    val terminals: List<MapPoint> = emptyList(),
    /** A lone line's plain stop: a tick beside the line instead of a capsule */
    val lone: Boolean = false,
    /** The marker's ink, for taps and the selection halo */
    val box: MapBox,
    /** The marker with every lane through the station: what its name keeps clear of */
    val clear: MapBox,
)

/** A station's name before it is placed: which side it should go on if it fits. */
@Serializable
data class StationLabel(val stationId: String, val preferred: LabelSide, val stationNameOnly: Boolean = false)

@Serializable
data class MapAirport(val stationId: String, val height: Double)

/** One line's lane through the network. */
data class LinePath(
    val lineId: String,
    /** "#RRGGBB", from the catalogue */
    val color: String,
    /** The lane's polyline, bends unrounded (for hit tests and cutting stretches out) */
    val vertices: List<MapPoint>,
    /** The lane offset each vertex was drawn at, for rounding a stretch's bends the same way */
    val offsets: List<Double>,
    /** SVG path data of the lane with its bends rounded (the renderer rebuilds it from the vertices; see roundedPath) */
    val d: String,
    /** Index into [vertices] of the line's point at each station it passes */
    val stationIndex: Map<String, Int>,
    /** The lane's place west to east, which the lines are drawn in */
    val rank: Double = 0.0,
)

data class RailMapModel(
    val dayType: DayType,
    val bounds: MapSize,
    val lines: List<LinePath>,
    val marks: List<StationMark>,
    /** The names to place: see placeLabels */
    val labels: List<StationLabel>,
    val airport: MapAirport,
) {
    private val marksById = marks.associateBy { it.stationId }
    private val labelsById = labels.associateBy { it.stationId }

    fun mark(stationId: String?): StationMark? = stationId?.let(marksById::get)

    fun label(stationId: String): StationLabel? = labelsById[stationId]

    fun line(lineId: String?): LinePath? = lines.firstOrNull { it.lineId == lineId }
}

@Serializable
data class MapMargin(val left: Double, val right: Double, val top: Double, val bottom: Double)

@Serializable
data class LabelCosts(
    /** Outside the map, or within the clearance of its edge */
    val outOfBounds: Double,
    /** Within the hard clearance of a line's ink; a graze of the soft margin beyond it costs up to 1 */
    val line: Double,
    /** Over another station's marker */
    val marker: Double,
    /** Over a name already placed */
    val label: Double,
    /** Within the clearance of a city frame's edge */
    val frame: Double,
    /** Per step down the side order */
    val side: Double,
    /** Per map unit slid along the marker, beside it and above or below it */
    val slideBeside: Double,
    val slideStacked: Double,
    /** For the narrower wrap */
    val narrow: Double,
    /** A place scoring under this is taken at once */
    val goodEnough: Double,
)

@Serializable
data class CityCaption(val rtlCharWidth: Double, val latinCharWidth: Double, val lineHeight: Double)

/** `mapLayout.constants`: the map's proportions and the name placement's costs, in map units. */
@Serializable
data class MapConstants(
    @SerialName("CELL") val cell: Double,
    @SerialName("MARGIN") val margin: MapMargin,
    @SerialName("LINE_STROKE") val lineStroke: Double,
    @SerialName("LINE_CASING") val lineCasing: Double,
    @SerialName("LANE_GAP") val laneGap: Double,
    @SerialName("CORNER_RADIUS") val cornerRadius: Double,
    @SerialName("CAPSULE_WIDTH") val capsuleWidth: Double,
    @SerialName("CAPSULE_RING") val capsuleRing: Double,
    @SerialName("BADGE_RADIUS") val badgeRadius: Double,
    @SerialName("TERMINAL_DOT_RADIUS") val terminalDotRadius: Double,
    @SerialName("TICK_LENGTH") val tickLength: Double,
    @SerialName("TICK_WIDTH") val tickWidth: Double,
    @SerialName("LABEL_FONT_SIZE") val labelFontSize: Double,
    @SerialName("LATIN_SCALE") val latinScale: Double,
    @SerialName("LABEL_LINE_HEIGHT") val labelLineHeight: Double,
    @SerialName("LABEL_GAP") val labelGap: Double,
    @SerialName("LABEL_MAX_WIDTH") val labelMaxWidth: Double,
    @SerialName("LABEL_MAX_WIDTH_STACKED") val labelMaxWidthStacked: Double,
    @SerialName("LABEL_NARROW_FACTOR") val labelNarrowFactor: Double,
    @SerialName("LABEL_REACH") val labelReach: Double,
    @SerialName("LABEL_CLEARANCE") val labelClearance: Double,
    @SerialName("LABEL_SOFT_MARGIN") val labelSoftMargin: Double,
    @SerialName("LABEL_LINE_HARD_MARGIN") val labelLineHardMargin: Double,
    /** By side key: how far a name may slide along the marker to find room, nearest first */
    @SerialName("LABEL_SLIDES") val labelSlides: Map<String, List<Double>>,
    @SerialName("LABEL_COSTS") val labelCosts: LabelCosts,
    @SerialName("CITY_FONT_SIZE") val cityFontSize: Double,
    @SerialName("CITY_CAPTION") val cityCaption: CityCaption,
    @SerialName("FRAME_PADDING") val framePadding: Double,
    @SerialName("FRAME_RADIUS") val frameRadius: Double,
    @SerialName("FRAME_STROKE") val frameStroke: Double,
    @SerialName("END_STATION_ROOM") val endStationRoom: Double,
)

/** A frame around a big city's stations, named once. */
@Serializable
data class CityFrame(val id: String, val stations: List<String>, val name: RailLineNames)

/** The map's own light/dark colours ("#RRGGBB"). */
@Serializable
data class RailMapPalette(
    val background: String,
    /** Station names */
    val ink: String,
    /** The ring of a station capsule and the ticks beside lone lines */
    val marker: String,
    val markerFill: String,
    /** Lines, names and markers that are not the selected line's */
    val dimLine: String,
    val dimInk: String,
    /** The frames around the big cities and their names */
    val frame: String,
    val cityInk: String,
    /** Disruption badge ("!" on a disc) */
    val badge: String,
    val badgeInk: String,
    /** The halo around the selected station */
    val selection: String,
)

@Serializable
private data class LineDto(
    val lineId: String,
    val vertices: List<MapPoint>,
    val offsets: List<Double>,
    val d: String,
    val stationIndex: Map<String, Int>,
    val rank: Double = 0.0,
)

@Serializable
private data class MapDto(
    val bounds: MapSize,
    val lines: List<LineDto>,
    val marks: List<StationMark>,
    val labels: List<StationLabel>,
    val airport: MapAirport,
)

@Serializable
private data class MapLayoutDto(
    val constants: MapConstants,
    val cityFrames: List<CityFrame> = emptyList(),
    val mapNameOverrides: Map<String, RailLineNames> = emptyMap(),
)

@Serializable
private data class RailMapFile(
    val lines: List<RailLine> = emptyList(),
    val mapLayout: MapLayoutDto,
    val mapPalette: Map<String, RailMapPalette>,
    /** By day type key */
    val maps: Map<String, MapDto>,
)

/** The map part of rail-lines.json: a model per day type, the layout's constants, the city frames and the colours. */
class RailMapData(
    val constants: MapConstants,
    val cityFrames: List<CityFrame>,
    /** The names the map shortens (the airport), by station id */
    val nameOverrides: Map<String, RailLineNames>,
    val light: RailMapPalette,
    val dark: RailMapPalette,
    private val models: Map<DayType, RailMapModel>,
) {
    /** Each line's lane west to east ([LinePath.rank]), whichever days it runs */
    val ranks: Map<String, Double> = models.values.flatMap { it.lines }.associate { it.lineId to it.rank }

    /** The map for a day's timetable; the weekday map for a day type the file lacks. */
    fun model(dayType: DayType): RailMapModel = models[dayType] ?: models.getValue(DayType.Weekday)

    companion object {
        private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }

        fun parse(text: String): RailMapData {
            val file = json.decodeFromString(RailMapFile.serializer(), text)
            val colors = file.lines.associate { it.id to it.color }
            val models = DayType.entries.mapNotNull { dayType ->
                val map = file.maps[dayType.key] ?: return@mapNotNull null
                dayType to RailMapModel(
                    dayType = dayType,
                    bounds = map.bounds,
                    lines = map.lines.map { LinePath(it.lineId, colors[it.lineId] ?: "#8E8E93", it.vertices, it.offsets, it.d, it.stationIndex, it.rank) },
                    marks = map.marks,
                    labels = map.labels,
                    airport = map.airport,
                )
            }.toMap()
            require(DayType.Weekday in models) { "No weekday map" }
            return RailMapData(
                file.mapLayout.constants,
                file.mapLayout.cityFrames,
                file.mapLayout.mapNameOverrides,
                file.mapPalette.getValue("light"),
                file.mapPalette.getValue("dark"),
                models,
            )
        }
    }
}

// --- text -------------------------------------------------------------------------------------

private val RTL_SCRIPT = Regex("[\\u0590-\\u06FF]")

fun isRtlScript(text: String): Boolean = RTL_SCRIPT.containsMatchIn(text)

/** The size a name is set at, scaled down for Latin/Cyrillic script. */
fun nameFontSize(text: String, c: MapConstants): Double = c.labelFontSize * (if (isRtlScript(text)) 1.0 else c.latinScale)

private val CITY_SEPARATOR = Regex("\\s+[-–]\\s+")

/**
 * The name shown on the map: the app's own name for the station, less the city inside a city frame
 * ("Tel Aviv - HaShalom" → "HaShalom").
 */
fun mapStationName(name: String, stationNameOnly: Boolean): String {
    // A slash may break a line ("North/University"), which needs a zero-width space after it
    var text = name.replace("/", "/\u200B").trim()
    if (stationNameOnly) {
        val parts = text.split(CITY_SEPARATOR)
        if (parts.size > 1) text = parts.drop(1).joinToString(" - ")
    }
    return text
}

// --- geometry -----------------------------------------------------------------------------------

private const val EPS = 1e-6

/** Map units rounded to three decimals, as the path data and rail-lines.json write them. */
fun round3(n: Double): Double = Math.round(n * 1000) / 1000.0

/** A number as JavaScript prints it, for path data identical to the TS reference's. */
internal fun jsNumber(n: Double): String =
    if (n == Math.rint(n) && abs(n) < 1e15) n.toLong().toString() else BigDecimal.valueOf(n).stripTrailingZeros().toPlainString()

private fun fmt(n: Double): String = jsNumber(round3(n))

private operator fun MapPoint.minus(o: MapPoint) = MapPoint(x - o.x, y - o.y)
private operator fun MapPoint.plus(o: MapPoint) = MapPoint(x + o.x, y + o.y)
private operator fun MapPoint.times(k: Double) = MapPoint(x * k, y * k)
private fun cross(a: MapPoint, b: MapPoint) = a.x * b.y - a.y * b.x
private fun len(a: MapPoint) = hypot(a.x, a.y)

/** A command of a lane's path: what the SVG path data says, with the arcs' centres and angles for drawing them. */
sealed interface PathCommand {
    val end: MapPoint

    data class MoveTo(override val end: MapPoint) : PathCommand

    data class LineTo(override val end: MapPoint) : PathCommand

    /**
     * An arc of [radius] from the current point to [end], turning clockwise on screen when [sweep] is 1. [center],
     * [startDegrees] and [sweepDegrees] (clockwise positive, y down) describe the same arc for a canvas.
     */
    data class ArcTo(
        val radius: Double,
        val sweep: Int,
        override val end: MapPoint,
        val center: MapPoint,
        val startDegrees: Double,
        val sweepDegrees: Double,
    ) : PathCommand

    data object Close : PathCommand {
        override val end: MapPoint get() = MapPoint(0.0, 0.0)
    }
}

/** The commands as SVG path data, numbers as the TS reference writes them. */
fun List<PathCommand>.toSvg(): String = joinToString(" ") {
    when (it) {
        is PathCommand.MoveTo -> "M${fmt(it.end.x)} ${fmt(it.end.y)}"
        is PathCommand.LineTo -> "L${fmt(it.end.x)} ${fmt(it.end.y)}"
        is PathCommand.ArcTo -> "A${fmt(it.radius)} ${fmt(it.radius)} 0 0 ${it.sweep} ${fmt(it.end.x)} ${fmt(it.end.y)}"
        PathCommand.Close -> "Z"
    }
}

/** A path through [points] with straight segments (TS `polylineD`). */
fun polylinePath(points: List<MapPoint>): List<PathCommand> =
    points.mapIndexed { i, p -> if (i == 0) PathCommand.MoveTo(p) else PathCommand.LineTo(p) }

/**
 * A path through [points] with every bend an arc (TS `roundedPathD`, the same geometry). The radius on the centre lane
 * is [radius]; a vertex drawn at a lane offset gets a radius shifted by it so parallel lanes bend concentrically.
 * Radii shrink where a neighbouring segment is too short.
 */
fun roundedPath(points: List<MapPoint>, offsets: List<Double>? = null, radius: Double = 3.0, close: Boolean = false): List<PathCommand> {
    val n = points.size
    if (n < 3) return polylinePath(points)
    /** The arc at vertex [i] and where it starts; null where the path runs straight on. */
    fun corner(i: Int): Pair<MapPoint, PathCommand.ArcTo>? {
        val a = points[(i - 1 + n) % n]
        val v = points[i]
        val b = points[(i + 1) % n]
        val din = v - a
        val dout = b - v
        val l1 = len(din)
        val l2 = len(dout)
        if (l1 < EPS || l2 < EPS) return null
        val u1 = din * (1 / l1)
        val u2 = dout * (1 / l2)
        val turn = cross(u1, u2)
        val dot = u1.x * u2.x + u1.y * u2.y
        if (abs(turn) < 1e-4 && dot > 0) return null
        // Deflection angle; the tangent length from the vertex is r·tan(φ/2)
        val phi = atan2(abs(turn), dot)
        val tan = tan(phi / 2)
        val offset = offsets?.getOrNull(i) ?: 0.0
        // A lane on the outside of the bend gets a larger radius: right turns (turn > 0) have the east lanes outside
        var r = max(0.35, radius + offset * (if (turn > 0) 1 else -1))
        val room = min(l1, l2) / 2
        if (r * tan > room) r = room / tan
        val t = r * tan
        val s = v - u1 * t
        val e = v + u2 * t
        // The centre is r in from the arc's start, on the inside of the turn
        val inward = if (turn > 0) MapPoint(-u1.y, u1.x) else MapPoint(u1.y, -u1.x)
        val c = s + inward * r
        val start = Math.toDegrees(atan2(s.y - c.y, s.x - c.x))
        val sweep = Math.toDegrees(phi) * (if (turn > 0) 1 else -1)
        return s to PathCommand.ArcTo(r, if (turn > 0) 1 else 0, e, c, start, sweep)
    }
    val parts = mutableListOf<PathCommand>()
    val first = if (close) 0 else 1
    val last = if (close) n - 1 else n - 2
    if (!close) parts += PathCommand.MoveTo(points[0])
    for (i in first..last) {
        val c = corner(i)
        val move = parts.isEmpty()
        if (c == null) {
            parts += if (move) PathCommand.MoveTo(points[i]) else PathCommand.LineTo(points[i])
            continue
        }
        val (s, arc) = c
        parts += if (move) PathCommand.MoveTo(s) else PathCommand.LineTo(s)
        parts += arc
    }
    parts += if (close) PathCommand.Close else PathCommand.LineTo(points[n - 1])
    return parts
}

/** A lane's whole path, bends rounded as the export's `d` has them. */
fun LinePath.path(c: MapConstants): List<PathCommand> = roundedPath(vertices, offsets, c.cornerRadius)

/**
 * The path of the stretch of [line] between two of its stations, in either order, with the bends rounded the same way
 * as the whole line, so the stretch lies exactly on it; null when either station is not on the line.
 */
fun linePathBetween(line: LinePath, fromStationId: String, toStationId: String, radius: Double = 3.0): List<PathCommand>? {
    val a = line.stationIndex[fromStationId] ?: return null
    val b = line.stationIndex[toStationId] ?: return null
    val start = min(a, b)
    val end = max(a, b) + 1
    return roundedPath(line.vertices.subList(start, end), line.offsets.subList(start, end), radius)
}

/** The vertices of [line] between two of its stations, in either order; empty when either is not on the line. */
fun lineVerticesBetween(line: LinePath, fromStationId: String, toStationId: String): List<MapPoint> {
    val a = line.stationIndex[fromStationId] ?: return emptyList()
    val b = line.stationIndex[toStationId] ?: return emptyList()
    return line.vertices.subList(min(a, b), max(a, b) + 1).toList()
}

/** A stretch of a line widened by some stations at each end, with the stations past either end, walking outward. */
data class LineStretch(
    val vertices: List<MapPoint>,
    /**
     * What a picture of the stretch takes in: its vertices, out to halfway to the next station where the line goes on
     * (so the picture's edge cuts the line between stations), or a little past an end station.
     */
    val framed: List<MapPoint>,
    /** The stations on the widened stretch, in the lane's order */
    val stationIds: List<String>,
    /** Past the stretch's first and last stations, nearest first; empty where the line ends */
    val before: List<String>,
    val after: List<String>,
)

/** The point halfway along [vertices] from index [from] to index [to]. */
private fun halfwayAlong(vertices: List<MapPoint>, from: Int, to: Int): MapPoint {
    val step = if (to > from) 1 else -1
    var total = 0.0
    var i = from
    while (i != to) {
        total += hypot(vertices[i + step].x - vertices[i].x, vertices[i + step].y - vertices[i].y)
        i += step
    }
    var left = total / 2
    i = from
    while (i != to) {
        val a = vertices[i]
        val b = vertices[i + step]
        val d = hypot(b.x - a.x, b.y - a.y)
        if (left <= d) {
            val t = if (d == 0.0) 0.0 else left / d
            return MapPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
        }
        left -= d
        i += step
    }
    return vertices[to]
}

/** The stretch of [line] between two of its stations, [extra] stations further at each end where the line goes on. */
fun lineStretch(line: LinePath, fromStationId: String, toStationId: String, extra: Int = 0, endStationRoom: Double = 3.0): LineStretch? {
    val order = line.stationIndex.entries.sortedBy { it.value }.map { it.key }
    val a = order.indexOf(fromStationId)
    val b = order.indexOf(toStationId)
    if (a == -1 || b == -1) return null
    val first = max(0, min(a, b) - extra)
    val last = min(order.size - 1, max(a, b) + extra)
    val vertices = lineVerticesBetween(line, order[first], order[last])
    val at = { index: Int -> line.stationIndex.getValue(order[index]) }
    // Out from an end station: halfway along the lane to the next one, else a little past it, away from the stretch
    fun beyond(end: Int, next: Int, inward: MapPoint): MapPoint {
        if (next >= 0 && next < order.size) return halfwayAlong(line.vertices, at(end), at(next))
        val p = line.vertices[at(end)]
        return MapPoint(p.x, p.y + if (p.y >= inward.y) endStationRoom else -endStationRoom)
    }
    val framed = if (vertices.isEmpty()) emptyList()
    else listOf(beyond(first, first - 1, vertices.last())) + vertices + beyond(last, last + 1, vertices.first())
    return LineStretch(
        vertices = vertices,
        framed = framed,
        stationIds = order.subList(first, last + 1).toList(),
        before = order.subList(0, first).reversed(),
        after = order.subList(last + 1, order.size).toList(),
    )
}

/** Where the given stations sit on [line] (stations not on the line are skipped). */
fun lineStationPoints(line: LinePath, stationIds: List<String>): List<MapPoint> =
    stationIds.mapNotNull { id -> line.stationIndex[id]?.let { line.vertices[it] } }

private fun segmentDistance(p: MapPoint, a: MapPoint, b: MapPoint): Double {
    val dx = b.x - a.x
    val dy = b.y - a.y
    val lengthSq = dx * dx + dy * dy
    val t = if (lengthSq == 0.0) 0.0 else max(0.0, min(1.0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSq))
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
}

/** The station whose marker is closest to [p] within [tolerance] map units, for tap selection. */
fun nearestStation(model: RailMapModel, p: MapPoint, tolerance: Double): StationMark? {
    var best: StationMark? = null
    var bestDistance = 0.0
    for (mark in model.marks) {
        val calling = mark.lanes.filter { it.calls }
        if (calling.isEmpty()) continue
        val distance = segmentDistance(p, calling.first().point, calling.last().point)
        if (distance <= tolerance && (best == null || distance < bestDistance)) {
            best = mark
            bestDistance = distance
        }
    }
    return best
}

/** Where the station sits on the map: the middle of its marker; null when no line calls there. */
fun stationPoint(model: RailMapModel, stationId: String): MapPoint? = model.mark(stationId)?.centre

/** The line closest to [p] within [tolerance] map units, for tap selection. */
fun nearestLine(model: RailMapModel, p: MapPoint, tolerance: Double): LinePath? {
    var best: LinePath? = null
    var bestDistance = 0.0
    for (line in model.lines) {
        for (i in 0 until line.vertices.size - 1) {
            val distance = segmentDistance(p, line.vertices[i], line.vertices[i + 1])
            if (distance <= tolerance && (best == null || distance < bestDistance)) {
                best = line
                bestDistance = distance
            }
        }
    }
    return best
}

// --- names ----------------------------------------------------------------------------------------

data class TextSize(val width: Double, val height: Double)

/** A station's name, placed: the side it went on, where its text is anchored and the box its ink fills. */
data class PlacedLabel(
    val stationId: String,
    val side: LabelSide,
    /** For left the text ends here, for right it starts here (both centred on y); above and below it is centred on x */
    val anchor: MapPoint,
    /** The width the text was wrapped to */
    val maxWidth: Double,
    val box: MapBox,
    val stationNameOnly: Boolean,
)

/** A city's frame, around its stations' markers and placed names. */
data class CityFrameBox(
    val frame: CityFrame,
    val box: MapBox,
    /** The left edge and baseline of the city's name, inside the frame's bottom-left corner */
    val caption: MapPoint,
)

data class LabelPlacement(val labels: List<PlacedLabel>, val frames: List<CityFrameBox>)

private val OPPOSITE = mapOf(LabelSide.Left to LabelSide.Right, LabelSide.Right to LabelSide.Left, LabelSide.Above to LabelSide.Below, LabelSide.Below to LabelSide.Above)

private fun direction(side: LabelSide): MapPoint = when (side) {
    LabelSide.Left -> MapPoint(-1.0, 0.0)
    LabelSide.Right -> MapPoint(1.0, 0.0)
    LabelSide.Above -> MapPoint(0.0, -1.0)
    LabelSide.Below -> MapPoint(0.0, 1.0)
}

private val LabelSide.beside get() = this == LabelSide.Left || this == LabelSide.Right

/** The tick beside a lone line's stop, reaching out from the line's edge towards the name. */
fun tickFor(mark: StationMark, side: LabelSide, c: MapConstants): Pair<MapPoint, MapPoint> {
    val dir = direction(side)
    val from = mark.lanes[0].point + dir * (c.lineStroke / 2)
    return from to (from + dir * c.tickLength)
}

/** The box a name of [size] fills when anchored at [anchor] on [side]. */
fun labelBox(anchor: MapPoint, side: LabelSide, size: TextSize): MapBox = when (side) {
    LabelSide.Left -> MapBox(anchor.x - size.width, anchor.y - size.height / 2, anchor.x, anchor.y + size.height / 2)
    LabelSide.Right -> MapBox(anchor.x, anchor.y - size.height / 2, anchor.x + size.width, anchor.y + size.height / 2)
    LabelSide.Above -> MapBox(anchor.x - size.width / 2, anchor.y - size.height, anchor.x + size.width / 2, anchor.y)
    LabelSide.Below -> MapBox(anchor.x - size.width / 2, anchor.y, anchor.x + size.width / 2, anchor.y + size.height)
}

private fun grow(b: MapBox, by: Double) = MapBox(b.left - by, b.top - by, b.right + by, b.bottom + by)

private fun boxesOverlap(a: MapBox, b: MapBox) = a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom

private fun orientation(p: MapPoint, q: MapPoint, r: MapPoint): Int {
    val v = (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
    return if (v > 0) 1 else if (v < 0) -1 else 0
}

private fun segmentsCross(a: MapPoint, b: MapPoint, c: MapPoint, d: MapPoint) =
    orientation(a, b, c) != orientation(a, b, d) && orientation(c, d, a) != orientation(c, d, b)

/** Whether the segment comes within [by] of the box. */
private fun segmentHitsBox(a: MapPoint, b: MapPoint, box: MapBox, by: Double): Boolean {
    val r = grow(box, by)
    if (max(a.x, b.x) < r.left || min(a.x, b.x) > r.right || max(a.y, b.y) < r.top || min(a.y, b.y) > r.bottom) return false
    val inside = { p: MapPoint -> p.x >= r.left && p.x <= r.right && p.y >= r.top && p.y <= r.bottom }
    if (inside(a) || inside(b)) return true
    val tl = MapPoint(r.left, r.top)
    val tr = MapPoint(r.right, r.top)
    val bl = MapPoint(r.left, r.bottom)
    val br = MapPoint(r.right, r.bottom)
    return segmentsCross(a, b, tl, tr) || segmentsCross(a, b, tr, br) || segmentsCross(a, b, br, bl) || segmentsCross(a, b, bl, tl)
}

/** How far the segment is from the box's edge (0 when it enters the box). */
private fun segmentBoxDistance(a: MapPoint, b: MapPoint, box: MapBox): Double {
    if (segmentHitsBox(a, b, box, 0.0)) return 0.0
    val corners = listOf(MapPoint(box.left, box.top), MapPoint(box.right, box.top), MapPoint(box.right, box.bottom), MapPoint(box.left, box.bottom))
    var d = corners.minOf { segmentDistance(it, a, b) }
    for (i in 0 until 4) {
        d = minOf(d, segmentDistance(a, corners[i], corners[(i + 1) % 4]), segmentDistance(b, corners[i], corners[(i + 1) % 4]))
    }
    return d
}

/** Where a name on [side] of the marker is anchored, LABEL_GAP clear of it (and of its tick). */
private fun labelAnchor(mark: StationMark, side: LabelSide, c: MapConstants): MapPoint {
    val reach = c.labelGap + if (mark.lone) max(0.0, c.lineStroke / 2 + c.tickLength - c.capsuleWidth / 2) else 0.0
    val clear = mark.clear
    return when (side) {
        LabelSide.Left -> MapPoint(clear.left - reach, mark.centre.y)
        LabelSide.Right -> MapPoint(clear.right + reach, mark.centre.y)
        LabelSide.Above -> MapPoint(mark.centre.x, clear.top - reach)
        LabelSide.Below -> MapPoint(mark.centre.x, clear.bottom + reach)
    }
}

/**
 * Places every station's name so it sits beside its marker without touching a line, another marker, a city frame or
 * another name (TS `placeLabels`). Each name tries its preferred side first, then the opposite side, then the others,
 * sliding a little along the marker and wrapping narrower before giving up; if nothing is clear it takes the least bad
 * spot. The cities' names go first, so their frames are known before the names around them are placed. [measure] gives
 * the size of a station's name wrapped to a width, in map units.
 */
fun placeLabels(model: RailMapModel, c: MapConstants, cityFrames: List<CityFrame>, measure: (stationId: String, maxWidth: Double) -> TextSize): LabelPlacement {
    class Segment(val a: MapPoint, val b: MapPoint, val box: MapBox)
    val segments = model.lines.flatMap { line ->
        (0 until line.vertices.size - 1).map { i ->
            val a = line.vertices[i]
            val b = line.vertices[i + 1]
            Segment(a, b, MapBox(min(a.x, b.x), min(a.y, b.y), max(a.x, b.x), max(a.y, b.y)))
        }
    }
    val costs = c.labelCosts
    val placed = mutableListOf<PlacedLabel>()
    // The placed names' and the markers' boxes grown by the clearance, and the frames' edges, worked out once
    val placedClear = mutableListOf<MapBox>()
    val markClear = model.marks.associate { it.stationId to grow(it.clear, c.labelClearance) }
    val frameEdges = mutableListOf<Pair<MapPoint, MapPoint>>()
    val bounds = MapBox(0.0, 0.0, model.bounds.width, model.bounds.height)
    val inner = grow(bounds, -c.labelClearance)
    // A line's ink is out of bounds; its clearance around it is soft, so a graze costs less than leaving the row
    val hard = c.lineStroke / 2 + c.labelLineHardMargin

    // What a name's candidates are scored against: only what lies within their reach of its station's marker
    class Nearby(val segments: List<Segment>, val marks: List<MapBox>)
    fun nearby(mark: StationMark): Nearby {
        val reach = grow(mark.box, c.labelReach)
        return Nearby(
            segments.filter { boxesOverlap(reach, it.box) },
            model.marks.filter { it.stationId != mark.stationId && boxesOverlap(reach, it.clear) }.map { markClear.getValue(it.stationId) },
        )
    }

    fun cost(box: MapBox, near: Nearby): Double {
        var hits = 0.0
        if (!boxesOverlap(inner, box) || box.left < 0 || box.top < 0 || box.right > bounds.right || box.bottom > bounds.bottom) hits += costs.outOfBounds
        for (s in near.segments) {
            val d = segmentBoxDistance(s.a, s.b, box) - hard
            if (d <= 0) hits += costs.line else if (d < c.labelSoftMargin) hits += 1 - d / c.labelSoftMargin
        }
        for (m in near.marks) if (boxesOverlap(m, box)) hits += costs.marker
        for (l in placedClear) if (boxesOverlap(l, box)) hits += costs.label
        for ((a, b) in frameEdges) if (segmentHitsBox(a, b, box, c.labelClearance)) hits += costs.frame
        return hits
    }

    fun place(request: StationLabel) {
        val mark = model.mark(request.stationId) ?: return
        val near = nearby(mark)
        val sides = mutableListOf(request.preferred, OPPOSITE.getValue(request.preferred))
        for (side in LabelSide.entries) if (side !in sides) sides += side
        var best: PlacedLabel? = null
        var bestScore = 0.0
        sides.forEachIndexed { sideIndex, side ->
            val full = if (side.beside) c.labelMaxWidth else c.labelMaxWidthStacked
            listOf(full, full * c.labelNarrowFactor).forEachIndexed widths@{ widthIndex, maxWidth ->
                val size = measure(request.stationId, maxWidth)
                val base = labelAnchor(mark, side, c)
                for (slide in c.labelSlides[side.key].orEmpty()) {
                    val anchor = if (side.beside) MapPoint(base.x, base.y + slide) else MapPoint(base.x + slide, base.y)
                    val box = labelBox(anchor, side, size)
                    // A name level with its dot comes first: beside a vertical line, sliding costs more than wrapping,
                    // changing side or grazing a line's clearance
                    val slideCost = if (side.beside) costs.slideBeside else costs.slideStacked
                    val score = cost(box, near) + sideIndex * costs.side + abs(slide) * slideCost + widthIndex * costs.narrow
                    if (best == null || score < bestScore) {
                        best = PlacedLabel(request.stationId, side, anchor, maxWidth, box, request.stationNameOnly)
                        bestScore = score
                    }
                    // As in TS, this leaves the slides of this width only; a later candidate never scores lower
                    if (score < costs.goodEnough) return@widths
                }
            }
        }
        best?.let {
            placed += it
            placedClear += grow(it.box, c.labelClearance)
        }
    }

    // The cities' stations first, then their frames, then everything else, the busiest stations first
    val framedIds = cityFrames.flatMap { it.stations }
    for (id in framedIds) model.label(id)?.let(::place)
    val frames = cityFrameBoxes(model, c, cityFrames, placed)
    for (frame in frames) {
        val e = frame.box
        val corners = listOf(MapPoint(e.left, e.top), MapPoint(e.right, e.top), MapPoint(e.right, e.bottom), MapPoint(e.left, e.bottom))
        for (i in 0 until 4) frameEdges += corners[i] to corners[(i + 1) % 4]
    }
    val rest = model.labels.filter { it.stationId !in framedIds }.sortedWith(
        compareByDescending<StationLabel> { model.mark(it.stationId)?.lanes?.size ?: 0 }.thenBy { model.mark(it.stationId)?.node?.y ?: 0.0 },
    )
    for (request in rest) place(request)
    return LabelPlacement(placed, frames)
}

/** The city frames: around their stations' markers and placed names, with room for the city's name at the bottom left. */
private fun cityFrameBoxes(model: RailMapModel, c: MapConstants, cityFrames: List<CityFrame>, placed: List<PlacedLabel>): List<CityFrameBox> =
    cityFrames.mapNotNull { frame ->
        val boxes = mutableListOf<MapBox>()
        for (id in frame.stations) {
            val mark = model.mark(id) ?: continue
            val label = placed.firstOrNull { it.stationId == id } ?: continue
            boxes += mark.box
            boxes += label.box
        }
        if (boxes.isEmpty()) return@mapNotNull null
        // Room on the left for the city's name, roughly measured: the frame is laid out before any text is drawn
        val names = listOf(frame.name.he, frame.name.en, frame.name.ar, frame.name.ru)
        val captionWidth = names.maxOf { n ->
            n.length * c.cityFontSize * (if (isRtlScript(n)) c.cityCaption.rtlCharWidth else c.latinScale * c.cityCaption.latinCharWidth)
        }
        val box = MapBox(
            left = boxes.minOf { it.left } - c.framePadding - captionWidth,
            top = boxes.minOf { it.top } - c.framePadding,
            right = boxes.maxOf { it.right } + c.framePadding,
            bottom = boxes.maxOf { it.bottom } + c.framePadding + c.cityFontSize * c.cityCaption.lineHeight,
        )
        CityFrameBox(frame, box, MapPoint(box.left + c.framePadding, box.bottom - c.framePadding))
    }
