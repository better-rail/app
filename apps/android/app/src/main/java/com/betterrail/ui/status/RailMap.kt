package com.betterrail.ui.status

import android.content.Context
import android.graphics.Typeface
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.FloatExponentialDecaySpec
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateDecay
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.material3.MaterialTheme
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateCentroidSize
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.createFontFamilyResolver
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.res.ResourcesCompat
import com.betterrail.R
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.Station
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.CityFrameBox
import com.betterrail.data.status.DayType
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.DisruptionSection
import com.betterrail.data.status.LabelPlacement
import com.betterrail.data.status.LabelSide
import com.betterrail.data.status.LinePath
import com.betterrail.data.status.LineStatus
import com.betterrail.data.status.MapConstants
import com.betterrail.data.status.MapPoint
import com.betterrail.data.status.PathCommand
import com.betterrail.data.status.RailLines
import com.betterrail.data.status.RailMapData
import com.betterrail.data.status.RailMapModel
import com.betterrail.data.status.RailMapPalette
import com.betterrail.data.status.TextSize
import com.betterrail.data.status.currentDayType
import com.betterrail.data.status.dayTypeForLine
import com.betterrail.data.status.isRtlScript
import com.betterrail.data.status.mapStationName
import com.betterrail.data.status.nameFontSize
import com.betterrail.data.status.nearestLine
import com.betterrail.data.status.nearestStation
import com.betterrail.data.status.path
import com.betterrail.data.status.placeLabels
import com.betterrail.data.status.stationPoint
import com.betterrail.data.status.tickFor
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.Heebo
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

/** Edges of the map covered by other UI (a translucent header, a sheet): the initial and focused views keep clear of them. */
data class RailMapInsets(val top: Dp = 0.dp, val bottom: Dp = 0.dp)

/** Material's "flight" glyph, 24 × 24, nose up. */
private const val PLANE_D =
    "M21 16v-2l-8-5V3.5c0-.83-.67-1.5-1.5-1.5S10 2.67 10 3.5V9l-8 5v2l8-2.5V19l-2 1.5V22l3.5-1 3.5 1v-1.5L13 19v-5.5l8 2.5z"

/** A tap is a touch let go within this long, without moving past the touch slop. */
private const val TAP_TIMEOUT_MS = 250L

/** How quickly a flung map slows down: Reanimated's `withDecay` deceleration of 0.995 per millisecond. */
private const val FLING_FRICTION = 1.2f

/**
 * The network map (RN components/rail-map/rail-map.tsx `RailMap`), drawn from rail-lines.json's model for the day:
 * the lines on their casings, the city frames, the station markers, disruption badges, the names and, for a picture of
 * a disruption, arrows naming where the line goes on. Pans and pinch-zooms when [interactive].
 */
@Composable
fun RailMap(
    rail: RailLines,
    stations: StationsRepository,
    /** Live status: flags the stations of every disrupted stretch on the map */
    status: List<LineStatus>?,
    /** Whose timetable to draw (which lines run, where they call and end); today's when null */
    dayType: DayType? = null,
    /** Draw this line in colour and everything else in grey, and scroll and zoom the view to it */
    selectedLineId: String? = null,
    /** Called with the tapped line, or null when tapping empty ground */
    onSelectLine: ((String?) -> Unit)? = null,
    /** With [selectedLineId]: frame this stretch of the line, and a station past each end, instead of the whole line */
    focusSection: DisruptionSection? = null,
    /**
     * With [focusSection]: the name for an arrow at the top and bottom of the view, where the line goes on past the
     * frame. Called with the stations past that end, nearest first, and those in the frame; no arrow for null.
     */
    sectionExitLabel: ((beyond: List<String>, framed: List<String>) -> String?)? = null,
    /** Ring this station's marker, and scroll and zoom the view to it */
    selectedStationId: String? = null,
    /** Called with the tapped station: its marker, or its name. Stations win over the lines their markers sit on */
    onSelectStation: ((String) -> Unit)? = null,
    insets: RailMapInsets = RailMapInsets(),
    /** False for a still picture: no panning, zooming or tapping */
    interactive: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val map = rail.map
    val dark = BetterRailTheme.colors.isDark
    if (map == null) {
        Box(modifier)
        return
    }
    val colors = remember(map, dark) { MapColors(if (dark) map.dark else map.light) }
    val today = remember { currentDayType(IsraelTime.now()) }
    val day = dayType ?: today
    val model = remember(map, day) { map.model(day) }
    val c = map.constants
    val language = currentLanguage()
    val context = LocalContext.current.applicationContext
    // The names' places and the city frames: measured with the real text, once per map and language, off the main thread
    val text by produceState(RailMapTexts.cached(map, stations, day, language), map, day, language, stations.stations) {
        value = RailMapTexts.cached(map, stations, day, language) ?: withContext(Dispatchers.Default) { RailMapTexts.prepare(context, map, stations, day, language) }
    }

    val screen = LocalDensity.current
    var size by remember { mutableStateOf(IntSize.Zero) }
    val laidOut = size.width > 0
    val frameFor = { s: IntSize -> MapFrame(s.width / screen.density.toDouble(), s.height / screen.density.toDouble(), insets.top.value.toDouble(), insets.bottom.value.toDouble()) }
    val frame = frameFor(size)

    val focusLine = remember(model, selectedLineId) { model.line(selectedLineId) }
    val focusPoint = remember(model, selectedStationId) { selectedStationId?.let { stationPoint(model, it) } }
    // The stretch to frame, when there is one on the focused line
    val stretch = remember(focusLine, focusSection, c) { focusStretch(focusLine, focusSection?.fromStationId, focusSection?.toStationId, c) }
    val target = { f: MapFrame ->
        when {
            focusPoint != null -> pointViewport(model, f, focusPoint)
            stretch != null -> sectionViewport(model, f, stretch.framed)
            else -> initialViewport(model, f, focusLine)
        }
    }
    val viewport = remember { ViewportState() }
    val scope = rememberCoroutineScope()

    // Glide to the focused line or station when it changes after the first layout, and back to the whole network once it clears
    LaunchedEffect(focusLine, focusPoint, stretch, laidOut, model) {
        if (!laidOut) return@LaunchedEffect
        when {
            focusPoint != null || stretch != null || focusLine != null -> {
                viewport.wasFocused = true
                viewport.animateTo(target(frame), scope)
            }
            viewport.wasFocused -> {
                viewport.wasFocused = false
                viewport.animateTo(initialViewport(model, frame), scope)
            }
        }
    }

    // --- drawing data -------------------------------------------------------------------------------
    val paths = remember(model, c) { model.lines.associate { it.lineId to it.path(c).toComposePath() } }
    val disrupted = remember(model, status, c) { collectDisruptedSections(model, status, c).map { it to it.path.toComposePath() } }
    val badges = remember(model, disrupted, selectedLineId) { disruptionBadges(model, disrupted.map { it.first }, selectedLineId) }
    val ordered = remember(model, selectedLineId) { orderedLines(model, selectedLineId) }
    val halo = remember(model, selectedStationId) { selectedStationHalo(model, selectedStationId) }
    val plane = remember { PathParser().parsePathString(PLANE_D).toPath() }
    val labelSides = remember(text) { text?.placement?.labels?.associate { it.stationId to it.side }.orEmpty() }

    // Arrows where the line goes on past a framed stretch, placed over the ends of the line in the view
    val exitLabel by rememberUpdatedState(sectionExitLabel)
    val exits = remember(model, focusLine, stretch, sectionExitLabel != null, frame, text) {
        val line = focusLine
        if (line == null || stretch == null || exitLabel == null || !laidOut) emptyList()
        else stretchExits(model, c, line, stretch, sectionViewport(model, frame, stretch.framed), frame, text?.labels?.map { it.layout.ink }.orEmpty()) { beyond, framed ->
            exitLabel?.invoke(beyond, framed)
        }
    }
    val exitMeasurer = rememberTextMeasurer()
    // Measured in dp, as the canvas draws them
    val exitTexts = remember(exits, screen.fontScale) {
        exits.map { exitMeasurer.measure(it.label, ExitStyle, maxLines = 1, density = Density(1f, screen.fontScale)) }
    }
    // In a still picture of a stretch, a city's name whose corner of the frame is cut off is lifted into view
    val cityTops = remember(text, interactive, stretch, frame) {
        val cities = text?.cities.orEmpty()
        if (interactive || stretch == null || !laidOut) cities.map { it.top }
        else {
            val view = sectionViewport(model, frame, stretch.framed)
            cities.map { liftedCityCaptionTop(it.frame.box, it.top, it.height, view, frame.height, c.framePadding) }
        }
    }

    // The latest props for the gestures, which aren't rebuilt on every recomposition
    val currentFrame by rememberUpdatedState(frame)
    val selectStation by rememberUpdatedState(onSelectStation)
    val selectLine by rememberUpdatedState(onSelectLine)
    val currentText by rememberUpdatedState(text)
    val tapAt: (MapPoint) -> Unit = { p ->
        val station = selectStation?.let { nearestStation(model, p, STATION_TAP_TOLERANCE)?.stationId ?: labelAt(currentText?.labels?.map { it.layout }.orEmpty(), p) }
        if (station != null) selectStation?.invoke(station) else selectLine?.invoke(nearestLine(model, p, TAP_TOLERANCE)?.lineId)
    }

    Box(
        modifier
            .clipToBounds()
            .background(colors.background)
            .clearAndSetSemantics { }
            .onSizeChanged {
                if (it == size) return@onSizeChanged
                size = it
                // The insets in force when a view is next chosen: a change of insets on its own doesn't move the map
                viewport.snapTo(target(frameFor(it)))
            }
            .then(if (interactive) Modifier.mapGestures(model, viewport, scope, { currentFrame }, tapAt) else Modifier),
    ) {
        if (laidOut) Canvas(Modifier.fillMaxSize()) {
            val view = viewport.view ?: return@Canvas
            // Everything below in dp, as RN's points: the canvas is in pixels
            val dp = density
            withTransform({ scale(dp, dp, Offset.Zero) }) {
                withTransform({
                    translate(view.translateX.toFloat(), view.translateY.toFloat())
                    scale(view.scale.toFloat(), view.scale.toFloat(), Offset.Zero)
                }) {
                    drawMap(model, c, colors, text, cityTops, paths, disrupted, badges, ordered, labelSides, halo, plane, selectedLineId)
                }
                // Where the line goes on past a framed stretch: an arrowhead on it at the view's edge, outlined to stand
                // off the lanes beside it, and its name, laid out left to right whatever the language
                exits.forEachIndexed { i, exit ->
                    val stub = exitStub(exit.x, exit.edge, frame.height, c.lineStroke * view.scale + 1)
                    drawRect(colors.background, Offset(stub.left.toFloat(), stub.top.toFloat()), Size((stub.right - stub.left).toFloat(), (stub.bottom - stub.top).toFloat()))
                    val arrow = polygon(exitArrowhead(exit.x, exit.edge, frame.height))
                    drawPath(arrow, colors.background, style = Stroke(2.5f, join = StrokeJoin.Round))
                    drawPath(arrow, focusLine?.let { parseHex(it.color) } ?: colors.marker)
                    val label = exitTexts.getOrNull(i) ?: return@forEachIndexed
                    val left = if (exit.side == LabelSide.Right) exit.at else exit.at - label.size.width
                    val rowTop = if (exit.edge == ExitEdge.Top) ExitRow.OFFSET else frame.height - ExitRow.OFFSET - ExitRow.HEIGHT
                    drawText(label, colors.cityInk, Offset(left.toFloat(), (rowTop + (ExitRow.HEIGHT - label.size.height) / 2).toFloat()))
                }
            }
        }
    }
}

private val ExitStyle = TextStyle(fontFamily = Heebo, fontWeight = FontWeight.Medium, fontSize = 13.sp, textDirection = TextDirection.Content)

/** The palette as colours. */
@Stable
private class MapColors(p: RailMapPalette) {
    val background = parseHex(p.background)
    val ink = parseHex(p.ink)
    val marker = parseHex(p.marker)
    val markerFill = parseHex(p.markerFill)
    val dimLine = parseHex(p.dimLine)
    val dimInk = parseHex(p.dimInk)
    val frame = parseHex(p.frame)
    val cityInk = parseHex(p.cityInk)
    val badge = parseHex(p.badge)
    val badgeInk = parseHex(p.badgeInk)
    val selection = parseHex(p.selection)
    val backgroundHex = p.background
}

/** Everything in map units, in RN's draw order. */
private fun DrawScope.drawMap(
    model: RailMapModel,
    c: MapConstants,
    colors: MapColors,
    text: MapText?,
    cityTops: List<Double>,
    paths: Map<String, Path>,
    disrupted: List<Pair<DisruptedSection, Path>>,
    badges: List<MapBadge>,
    ordered: List<LinePath>,
    labelSides: Map<String, LabelSide>,
    halo: Pair<MapPoint, Double>?,
    plane: Path,
    selectedLineId: String?,
) {
    val isDimmed = { lineId: String -> selectedLineId != null && lineId != selectedLineId }

    // The frames around the big cities
    text?.placement?.frames?.forEach { f ->
        drawRoundRect(
            colors.frame,
            Offset(f.box.left.toFloat(), f.box.top.toFloat()),
            Size((f.box.right - f.box.left).toFloat(), (f.box.bottom - f.box.top).toFloat()),
            CornerRadius(c.frameRadius.toFloat()),
            style = Stroke(c.frameStroke.toFloat()),
        )
    }

    // Lines on their casings: the casing outlines a line where it crosses another
    for (line in ordered) {
        val path = paths[line.lineId] ?: continue
        drawPath(path, colors.background, style = Stroke(c.lineCasing.toFloat(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        drawPath(path, if (isDimmed(line.lineId)) colors.dimLine else parseHex(line.color), style = Stroke(c.lineStroke.toFloat(), cap = StrokeCap.Round, join = StrokeJoin.Round))
    }

    // Disrupted stretches: the line fades out where trains don't run
    for ((section, path) in disrupted) {
        if (isDimmed(section.lineId) || !section.fade) continue
        drawPath(path, colors.background, style = Stroke((c.lineStroke + 0.2).toFloat(), cap = StrokeCap.Butt))
        drawPath(path, parseHex(paleColor(section.color, colors.backgroundHex)), style = Stroke(c.lineStroke.toFloat(), cap = StrokeCap.Butt))
    }

    // Station markers: a tick beside a lone line, a capsule across the lanes that call, a ringed disc where trains may pass
    for (mark in model.marks) {
        val onLine = isOnSelectedLine(mark, selectedLineId)
        val ink = if (onLine) colors.marker else colors.dimInk
        if (mark.lone) {
            val (from, to) = tickFor(mark, labelSides[mark.stationId] ?: LabelSide.Left, c)
            drawLine(ink, from.offset, to.offset, c.tickWidth.toFloat())
        }
        for (capsule in mark.capsules) {
            capsule(ink, capsule.from, capsule.to, c.capsuleWidth)
            capsule(colors.markerFill, capsule.from, capsule.to, c.capsuleWidth - c.capsuleRing * 2)
        }
        val ringRadius = ((c.capsuleWidth - c.capsuleRing) / 2).toFloat()
        for (p in mark.irregular) {
            drawCircle(colors.markerFill, ringRadius, p.offset)
            drawCircle(if (onLine) colors.dimInk else colors.dimLine, ringRadius, p.offset, style = Stroke(c.capsuleRing.toFloat()))
        }
        for (p in mark.terminals) drawCircle(ink, c.terminalDotRadius.toFloat(), p.offset)
    }

    // The selected station: a soft glow under a translucent disc over its marker, with a crisp rim
    halo?.let { (centre, radius) ->
        val glow = SelectedStationHalo.GLOW
        // RN blurs a disc glow past the halo; a radial fade over the same reach stands in for the blur
        val reach = radius + glow * 3
        drawCircle(
            Brush.radialGradient(
                0f to colors.selection.copy(alpha = 0.22f),
                (max(0.0, radius - glow) / reach).toFloat() to colors.selection.copy(alpha = 0.22f),
                ((radius + glow) / reach).toFloat() to colors.selection.copy(alpha = 0.11f),
                1f to colors.selection.copy(alpha = 0f),
                center = centre.offset,
                radius = reach.toFloat(),
            ),
            reach.toFloat(),
            centre.offset,
        )
        drawCircle(colors.selection.copy(alpha = 0.18f), radius.toFloat(), centre.offset)
        drawCircle(colors.selection, radius.toFloat(), centre.offset, style = Stroke(SelectedStationHalo.RIM.toFloat()))
    }

    // Disruption badges, in place of the markers on the affected lanes
    for (badge in badges) {
        capsule(colors.background, badge.from, badge.to, c.badgeRadius * 2 + 0.44)
        capsule(colors.badge, badge.from, badge.to, c.badgeRadius * 2)
        val mark = exclamation(badge.mid, c.badgeRadius)
        drawRoundRect(
            colors.badgeInk,
            Offset(mark.bar.left.toFloat(), mark.bar.top.toFloat()),
            Size((mark.bar.right - mark.bar.left).toFloat(), (mark.bar.bottom - mark.bar.top).toFloat()),
            CornerRadius(mark.barRadius.toFloat()),
        )
        drawCircle(colors.badgeInk, mark.dotRadius.toFloat(), mark.dot.offset)
    }

    if (text == null) return

    // Station names
    for (label in text.labels) {
        val dim = model.mark(label.layout.stationId)?.let { !isOnSelectedLine(it, selectedLineId) } ?: false
        label.lines.forEachIndexed { i, line ->
            drawScaledText(line.layout, if (dim) colors.dimInk else colors.ink, label.lineLeft(i), label.layout.lineTops[i])
        }
    }

    // The aeroplane beside Ben Gurion Airport
    text.labels.firstOrNull { it.layout.stationId == model.airport.stationId }?.let { label ->
        val centre = planeCentre(label.layout, model.airport.height)
        val s = (model.airport.height / 20).toFloat() // the glyph's ink spans y 2…22 of its 24-unit box
        withTransform({
            translate((centre.x - 12 * s).toFloat(), (centre.y - 12 * s).toFloat())
            scale(s, s, Offset.Zero)
        }) { drawPath(plane, colors.cityInk) }
    }

    // City names in the corner of their frames
    text.cities.forEachIndexed { i, city -> drawScaledText(city.text, colors.cityInk, city.x, cityTops.getOrElse(i) { city.top }) }
}

private val MapPoint.offset get() = Offset(x.toFloat(), y.toFloat())

/** A round-capped stroke from [from] to [to] (a disc where they meet), [width] across. */
private fun DrawScope.capsule(color: Color, from: MapPoint, to: MapPoint, width: Double) {
    if (from == to) drawCircle(color, (width / 2).toFloat(), from.offset)
    else drawLine(color, from.offset, to.offset, width.toFloat(), cap = StrokeCap.Round)
}

/** Text laid out at TEXT_SCALE times its size, drawn back at its size with its box's top-left at ([x], [y]). */
private fun DrawScope.drawScaledText(layout: TextLayoutResult, color: Color, x: Double, y: Double) {
    withTransform({
        translate(x.toFloat(), y.toFloat())
        scale(1 / TEXT_SCALE, 1 / TEXT_SCALE, Offset.Zero)
    }) { drawText(layout, color) }
}

private fun polygon(points: List<MapPoint>) = Path().apply {
    points.forEachIndexed { i, p -> if (i == 0) moveTo(p.x.toFloat(), p.y.toFloat()) else lineTo(p.x.toFloat(), p.y.toFloat()) }
    close()
}

/** The path commands as a canvas path; the arcs by their centres and angles, as the SVG path data has them. */
private fun List<PathCommand>.toComposePath(): Path = Path().apply {
    for (command in this@toComposePath) {
        when (command) {
            is PathCommand.MoveTo -> moveTo(command.end.x.toFloat(), command.end.y.toFloat())
            is PathCommand.LineTo -> lineTo(command.end.x.toFloat(), command.end.y.toFloat())
            is PathCommand.ArcTo -> arcTo(
                Rect(Offset(command.center.x.toFloat(), command.center.y.toFloat()), command.radius.toFloat()),
                command.startDegrees.toFloat(),
                command.sweepDegrees.toFloat(),
                forceMoveTo = false,
            )
            PathCommand.Close -> close()
        }
    }
}

// --- the view ------------------------------------------------------------------------------------------------

/** The map's view, moved by the gestures and by glides to a focus. */
private class ViewportState {
    var view by mutableStateOf<MapViewport?>(null)
    var wasFocused = false
    private var job: Job? = null

    fun stop() {
        job?.cancel()
        job = null
    }

    fun snapTo(target: MapViewport) {
        stop()
        view = target
    }

    fun animateTo(target: MapViewport, scope: CoroutineScope) {
        stop()
        val from = view ?: return snapTo(target)
        job = scope.launch {
            animate(0f, 1f, animationSpec = tween(300, easing = FastOutSlowInEasing)) { t, _ ->
                view = MapViewport(
                    from.scale + (target.scale - from.scale) * t,
                    from.translateX + (target.translateX - from.translateX) * t,
                    from.translateY + (target.translateY - from.translateY) * t,
                )
            }
        }
    }

    /** Pinch by [zoom] around [centroid] and move by [pan] (dp), within the zoom range and the drawing's bounds. */
    fun transform(model: RailMapModel, frame: MapFrame, centroid: Offset, pan: Offset, zoom: Float) {
        val current = view ?: return
        val range = zoomRange(model, frame.width)
        val scale = min(max(current.scale * zoom, range.start), range.endInclusive)
        val ratio = scale / current.scale
        val bounds = translationBounds(model, frame, scale)
        view = MapViewport(
            scale,
            bounds.clampX(centroid.x - (centroid.x - current.translateX) * ratio + pan.x),
            bounds.clampY(centroid.y - (centroid.y - current.translateY) * ratio + pan.y),
        )
    }

    /** Let go, the map glides on a little, slowing down, and stops at the edges. */
    fun fling(model: RailMapModel, frame: MapFrame, velocity: Offset, scope: CoroutineScope) {
        stop()
        val start = view ?: return
        val bounds = translationBounds(model, frame, start.scale)
        val decay = FloatExponentialDecaySpec(FLING_FRICTION)
        job = scope.launch {
            launch {
                animateDecay(start.translateX.toFloat(), velocity.x, decay) { x, _ -> view = view?.copy(translateX = bounds.clampX(x.toDouble())) }
            }
            launch {
                animateDecay(start.translateY.toFloat(), velocity.y, decay) { y, _ -> view = view?.copy(translateY = bounds.clampY(y.toDouble())) }
            }
        }
    }
}

/** Pan with one or two fingers, pinch to zoom around the fingers, and tap (RN's Race(tap, Simultaneous(pan, pinch))). */
private fun Modifier.mapGestures(model: RailMapModel, viewport: ViewportState, scope: CoroutineScope, frame: () -> MapFrame, onTap: (MapPoint) -> Unit): Modifier =
    pointerInput(model) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            viewport.stop()
            val tracker = VelocityTracker()
            tracker.addPosition(down.uptimeMillis, down.position)
            var zoom = 1f
            var pan = Offset.Zero
            var pastSlop = false
            var multiTouch = false
            while (true) {
                val event = awaitPointerEvent()
                if (event.changes.any { it.isConsumed }) break
                if (event.changes.count { it.pressed } > 1) multiTouch = true
                val zoomChange = event.calculateZoom()
                val panChange = event.calculatePan()
                if (!pastSlop) {
                    zoom *= zoomChange
                    pan += panChange
                    val centroidSize = event.calculateCentroidSize(useCurrent = false)
                    pastSlop = abs(1 - zoom) * centroidSize > viewConfiguration.touchSlop || pan.getDistance() > viewConfiguration.touchSlop
                }
                if (pastSlop) {
                    val centroid = event.calculateCentroid(useCurrent = false)
                    if (centroid != Offset.Unspecified && (zoomChange != 1f || panChange != Offset.Zero)) {
                        viewport.transform(model, frame(), centroid / density, panChange / density, zoomChange)
                    }
                    event.changes.forEach { if (it.positionChanged()) it.consume() }
                }
                event.changes.firstOrNull { it.id == down.id }?.let { tracker.addPosition(it.uptimeMillis, it.position) }
                if (event.changes.none { it.pressed }) {
                    val held = (event.changes.firstOrNull()?.uptimeMillis ?: down.uptimeMillis) - down.uptimeMillis
                    if (!pastSlop && !multiTouch && held <= TAP_TIMEOUT_MS) {
                        viewport.view?.let { onTap(it.toMap(down.position.x / density.toDouble(), down.position.y / density.toDouble())) }
                    } else if (pastSlop && !multiTouch) {
                        val velocity = tracker.calculateVelocity()
                        viewport.fling(model, frame(), Offset(velocity.x / density, velocity.y / density), scope)
                    }
                    break
                }
            }
        }
    }

// --- the names -------------------------------------------------------------------------------------------

/**
 * Names are laid out at this many times their size and drawn scaled back down: Android's text layout rounds line
 * heights to whole pixels, which at the map's sizes (about two units) would be most of a line.
 */
private const val TEXT_SCALE = 100f

/** One line of a name, laid out, and how far its ink starts into its layout. */
internal class NameLine(val layout: TextLayoutResult, val width: Double, val inset: Double)

/** A station's name: one layout per line (set at a tight pitch), and where they go. */
internal class BuiltLabel(val layout: LabelLayout, val lines: List<NameLine>) {
    /** Where line [i]'s layout goes so its text is aligned towards the station (Left and Right absolute, as in RN). */
    fun lineLeft(i: Int): Double {
        val line = lines[i]
        val left = when (layout.side) {
            LabelSide.Left -> layout.x + layout.width - line.width
            LabelSide.Right -> layout.x
            else -> layout.x + (layout.width - line.width) / 2
        }
        return left - line.inset
    }
}

/** A city's name in its frame: its left edge at the frame's caption point, its baseline about there. */
internal class BuiltCityLabel(val frame: CityFrameBox, val text: TextLayoutResult, val x: Double, val top: Double, val height: Double)

internal class MapText(val placement: LabelPlacement, val labels: List<BuiltLabel>, val cities: List<BuiltCityLabel>)

/**
 * The map's names, measured with the app's font and placed once per map, day type and language: placing every station's
 * name is the slow part of a first draw, so it's shared by every map and worked out ahead by [RailMapWarmup]. A newer
 * catalogue's map or station names replace the ones before them.
 */
internal object RailMapTexts {
    /** What the names were set from, by identity: the map, and the station list that has the names */
    private class Source(val map: RailMapData, val stations: List<Station>) {
        val texts = ConcurrentHashMap<Pair<DayType, AppLanguage>, MapText>()

        fun matches(map: RailMapData, stations: List<Station>) = this.map === map && this.stations === stations
    }

    @Volatile private var source: Source? = null
    private val building = Any()

    fun cached(map: RailMapData, stations: StationsRepository, dayType: DayType, language: AppLanguage): MapText? =
        source?.takeIf { it.matches(map, stations.stations) }?.texts?.get(dayType to language)

    /** Slow the first time for a map, day type and language: call it off the main thread. */
    fun prepare(context: Context, map: RailMapData, stations: StationsRepository, dayType: DayType, language: AppLanguage): MapText =
        cached(map, stations, dayType, language) ?: synchronized(building) {
            val list = stations.stations
            val current = source?.takeIf { it.matches(map, list) } ?: Source(map, list).also { source = it }
            current.texts.getOrPut(dayType to language) { NameSetter(context, map, stations, language).build(map.model(dayType)) }
        }
}

/** Measures and lays out the map's names in Heebo Medium, as RN's Skia paragraphs. */
private class NameSetter(context: Context, private val map: RailMapData, private val stations: StationsRepository, private val language: AppLanguage) {
    private val c = map.constants
    private val measurer = TextMeasurer(createFontFamilyResolver(context), LocaleList(language.code), Density(1f), LayoutDirection.Ltr, cacheSize = 0)
    private val inkPaint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
        typeface = runCatching { ResourcesCompat.getFont(context, R.font.heebo_medium) }.getOrNull() ?: Typeface.DEFAULT
    }

    /** The station's name as the app shows it (the airport's shortened), less the city inside a city frame. */
    private fun labelText(stationId: String, stationNameOnly: Boolean): String =
        mapStationName(map.nameOverrides[stationId]?.forLanguage(language) ?: stations[stationId]?.name(language) ?: stationId, stationNameOnly)

    private fun layout(text: String, size: Double, maxWidth: Double, weight: FontWeight = FontWeight.Medium): TextLayoutResult = measurer.measure(
        text,
        TextStyle(
            fontFamily = Heebo,
            fontWeight = weight,
            fontSize = (size * TEXT_SCALE).sp,
            textAlign = TextAlign.Left,
            textDirection = if (isRtlScript(text)) TextDirection.Rtl else TextDirection.Ltr,
        ),
        maxLines = 6,
        constraints = Constraints(maxWidth = ceil(maxWidth * TEXT_SCALE).toInt()),
    )

    private fun TextLayoutResult.lineWidth(i: Int) = (getLineRight(i) - getLineLeft(i)) / TEXT_SCALE.toDouble()

    private fun TextLayoutResult.longestLine() = (0 until lineCount).maxOfOrNull { lineWidth(it) } ?: 0.0

    private fun wrapped(text: String, size: Double, maxWidth: Double) =
        wrappedName(text) { layout(it, size, maxWidth, FontWeight.Normal).lineCount > 1 }

    /** Where the middle of the text's ink is, relative to its baseline (negative: above it), in map units. */
    private fun inkMiddle(text: String, size: Double): Double {
        inkPaint.textSize = (size * TEXT_SCALE).toFloat()
        val bounds = android.graphics.Rect()
        inkPaint.getTextBounds(text, 0, text.length, bounds)
        if (bounds.isEmpty) return -size * 0.3
        return (bounds.top + bounds.bottom) / 2.0 / TEXT_SCALE
    }

    fun build(model: RailMapModel): MapText {
        val probes = HashMap<Pair<String, Double>, TextSize>()
        val placement = placeLabels(model, c, map.cityFrames) { stationId, maxWidth ->
            probes.getOrPut(stationId to maxWidth) {
                val name = labelText(stationId, model.label(stationId)?.stationNameOnly ?: false)
                val size = nameFontSize(name, c)
                val paragraph = layout(wrapped(name, size, maxWidth), size, maxWidth)
                val lines = max(1, paragraph.lineCount)
                TextSize(min(paragraph.longestLine(), maxWidth), blockHeight(paragraph.multiParagraph.height / TEXT_SCALE.toDouble() / lines, lines, size, c))
            }
        }
        val labels = placement.labels.map { label ->
            val name = labelText(label.stationId, label.stationNameOnly)
            val size = nameFontSize(name, c)
            val text = wrapped(name, size, label.maxWidth)
            // The lines the name wraps to at this width, each laid out on its own so their pitch can be tight
            val whole = layout(text, size, label.maxWidth)
            val lineTexts = (0 until whole.lineCount).map { text.substring(whole.getLineStart(it), whole.getLineEnd(it)).trimEnd() }.ifEmpty { listOf(text) }
            val lines = lineTexts.map { line ->
                val one = layout(line, size, label.maxWidth)
                NameLine(one, one.lineWidth(0), one.getLineLeft(0) / TEXT_SCALE.toDouble())
            }
            val first = lines.first().layout
            BuiltLabel(
                layoutLabel(label, lines.map { it.width }, first.multiParagraph.height / TEXT_SCALE.toDouble(), first.firstBaseline / TEXT_SCALE.toDouble(), inkMiddle(lineTexts.first(), size), size, c),
                lines,
            )
        }
        val cities = placement.frames.map { frame ->
            val name = frame.frame.name.forLanguage(language)
            val width = frame.box.right - frame.box.left - 2
            val size = c.cityFontSize * if (isRtlScript(name)) 1.0 else c.latinScale
            val paragraph = layout(name, size, width)
            val height = paragraph.multiParagraph.height / TEXT_SCALE.toDouble()
            BuiltCityLabel(frame, paragraph, frame.caption.x, frame.caption.y - height * 0.82, height)
        }
        return MapText(placement, labels, cities)
    }
}

/**
 * Works out the map's names ahead of time, once the screen calling it has settled, so the first map drawn after it (a
 * disruption's picture, say) needn't before it can draw (RN `useRailMapWarmup`).
 */
@Composable
fun RailMapWarmup(rail: RailLines, stations: StationsRepository, dayType: DayType? = null) {
    val context = LocalContext.current.applicationContext
    val language = currentLanguage()
    LaunchedEffect(rail, stations, language, dayType) {
        withContext(Dispatchers.Default) {
            val map = rail.map ?: return@withContext
            RailMapTexts.prepare(context, map, stations, dayType ?: currentDayType(IsraelTime.now()), language)
        }
    }
}

// --- disruption pictures -----------------------------------------------------------------------------------

/**
 * The height a picture of [section] on [lineId] needs at [width], within [bounds] (RN `railMapSectionHeight`): the
 * stretch's extent at the zoom it is framed at.
 */
fun railMapSectionHeight(rail: RailLines, dayType: DayType, lineId: String, section: DisruptionSection, width: Dp, bounds: ClosedRange<Dp>): Dp {
    val map = rail.map ?: return bounds.start
    val height = railMapSectionHeight(map.model(dayType), map.constants, lineId, section.fromStationId, section.toStationId, width.value.toDouble(), bounds.start.value.toDouble(), bounds.endInclusive.value.toDouble())
    return height.toFloat().dp
}

/** The picture's height bounds: a short stretch still gets its names, a long one stays a picture on a card. */
private val MAP_HEIGHT = 170.dp..560.dp

/** The big cities an arrow off the picture names, by their stations. */
private val CITY_STATIONS = mapOf(
    "3600" to R.string.serviceStatus_cities_telAviv,
    "3700" to R.string.serviceStatus_cities_telAviv,
    "4600" to R.string.serviceStatus_cities_telAviv,
    "4900" to R.string.serviceStatus_cities_telAviv,
    "2100" to R.string.serviceStatus_cities_haifa,
    "2200" to R.string.serviceStatus_cities_haifa,
    "2300" to R.string.serviceStatus_cities_haifa,
    "680" to R.string.serviceStatus_cities_jerusalem,
    "7300" to R.string.serviceStatus_cities_beerSheva,
    "7320" to R.string.serviceStatus_cities_beerSheva,
)

/** End stations of the network an arrow names by their own name: Nahariya, Karmiel, Ashkelon. */
private val END_STATIONS = setOf("1600", "1840", "5900")

/**
 * Where the line goes past the picture: the nearest big city or end station along it, else where the line ends. A
 * city already in the picture is passed over, so a stretch in Haifa points beyond Haifa (RN disruption-map.tsx).
 */
fun disruptionExitLabel(beyond: List<String>, framed: List<String>, cityName: (Int) -> String, stationName: (String) -> String): String? {
    val framedCities = framed.mapNotNull(CITY_STATIONS::get).toSet()
    for (id in beyond) {
        val city = CITY_STATIONS[id]
        if (city != null && city !in framedCities) return cityName(city)
        if (id in END_STATIONS) return stationName(id)
    }
    return beyond.lastOrNull()?.let(stationName)
}

/**
 * Where a disruption is, as a still picture (RN disruption-map.tsx): the network map framed on the stretch it names and
 * a station past each end, as tall as the stretch needs, with the line in its colour and the rest of the network in
 * grey, the stations it concerns badged, and arrows naming where the line goes on. Nothing when the disruption names no
 * stretch, or the line isn't in the catalogue.
 */
@Composable
fun DisruptionMap(lineId: String, disruption: Disruption, rail: RailLines, stations: StationsRepository, texts: StatusTexts) {
    val line = rail.line(lineId) ?: return
    val section = disruption.section ?: return
    val dayType = remember(rail, line.id) { rail.dayTypeForLine(line.id, IsraelTime.now()) }
    val cityName = { id: Int -> texts.string(id) }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(top = 8.dp)) {
        val height = railMapSectionHeight(rail, dayType, line.id, section, maxWidth, MAP_HEIGHT)
        RailMap(
            rail = rail,
            stations = stations,
            // Only this disruption is drawn: the map gets a status with this line, and this alone on it
            status = remember(line.id, disruption) { listOf(LineStatus(lineId = line.id, disruptions = listOf(disruption))) },
            dayType = dayType,
            selectedLineId = line.id,
            focusSection = section,
            sectionExitLabel = { beyond, framed -> disruptionExitLabel(beyond, framed, cityName, texts::stationName) },
            interactive = false,
            modifier = Modifier
                .fillMaxWidth()
                .height(height)
                .clip(StatusInsetShape)
                .border(1.dp, MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f), StatusInsetShape),
        )
    }
}
