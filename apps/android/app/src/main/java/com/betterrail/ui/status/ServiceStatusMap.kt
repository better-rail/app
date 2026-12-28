package com.betterrail.ui.status

import android.content.Context
import android.graphics.Color as AndroidColor
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.viewinterop.AndroidView
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.StatusMapLine
import com.betterrail.data.status.linesAt
import com.betterrail.data.tracks.TrackCoordinate
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.map.MapInsets
import com.betterrail.ui.map.MapLibreController
import com.betterrail.ui.map.rememberMapController
import com.betterrail.ui.theme.BetterRailTheme
import kotlin.math.cos
import kotlin.math.pow
import kotlinx.serialization.json.JsonPrimitive
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonSource

/** The lines in front, and the rest of the network behind them. */
class StatusMapPicture(
    val lineIds: List<String>,
    /** The one train of the line in front that is drawn, for a train's page */
    val trainNumber: Int?,
    val lines: List<StatusMapLine>,
    val network: List<StatusMapLine>,
)

/**
 * The rider's lines in their colours over the rest of the network in grey, or every line when [lineIds] is empty (iOS
 * ServiceStatusMap.swift). It glides to other lines when they change.
 */
@Composable
internal fun ServiceStatusMap(lineIds: List<String>, trainNumber: Int?, viewModel: ServiceStatusViewModel, insets: MapInsets, onTap: (List<String>) -> Unit, modifier: Modifier = Modifier, fadesIn: Boolean = false) {
    val controller = rememberMapController(::ServiceStatusMapController)
    val isDark = BetterRailTheme.colors.isDark
    val language = currentLanguage()
    val picture by produceState<StatusMapPicture?>(null, lineIds, trainNumber) { viewModel.mapPicture(lineIds, trainNumber).collect { value = it } }
    LaunchedEffect(isDark, language) { controller.setLook(isDark, language, viewModel.stations) }
    LaunchedEffect(insets) { controller.setInsets(insets) }
    val tapped by rememberUpdatedState(onTap)
    LaunchedEffect(controller) { controller.onTap = { tapped(it) } }
    LaunchedEffect(picture) { picture?.let(controller::setPicture) }
    // Over another map it comes in once there is a map to see, not as a blank
    var isLoaded by remember { mutableStateOf(false) }
    LaunchedEffect(controller) { controller.onLoaded = { isLoaded = true } }
    val alpha by animateFloatAsState(if (isLoaded || !fadesIn) 1f else 0f, tween(300), label = "Status map")
    // The lines are listed in the page, as text; the map only pictures them
    AndroidView(factory = { controller.view }, modifier = modifier.graphicsLayer { this.alpha = alpha }.clearAndSetSemantics { })
}

private class ServiceStatusMapController(context: Context) : MapLibreController(context, overlaid = true) {
    private var picture: StatusMapPicture? = null
    private var isDark = false
    private var stationName: (String) -> String = { it }

    /** The lines under a finger, the nearest first */
    var onTap: (List<String>) -> Unit = {}

    override val framedPoints get() = picture?.lines?.flatMap { it.whole }?.takeIf { it.isNotEmpty() }

    fun setLook(isDark: Boolean, language: AppLanguage, stations: StationsRepository) {
        this.isDark = isDark
        stationName = { id -> stations[id]?.let { it.shortName(language) ?: it.name(language) } ?: id }
        setBase(isDark, language)
    }

    fun setPicture(picture: StatusMapPicture) {
        val changed = picture.lineIds != this.picture?.lineIds || picture.trainNumber != this.picture?.trainNumber
        this.picture = picture
        redraw()
        if (changed) {
            // Other lines are gone to whatever the map was moved to before
            movedByUser = false
            frame(animated = true)
        }
    }

    override fun onReady(map: MapLibreMap) {
        map.uiSettings.isCompassEnabled = false
        map.uiSettings.isRotateGesturesEnabled = false
        // The lanes keep their width on screen, so the ends move on the ground with the zoom
        map.addOnCameraIdleListener { style?.let(::drawEnds) }
        map.addOnMapClickListener { point ->
            val picture = picture ?: return@addOnMapClickListener false
            // MapLibre's tiles are 512 dp, the whole world at zoom 0
            val metersPerDp = 40_075_016.686 * cos(Math.toRadians(point.latitude)) / (512 * 2.0.pow(map.cameraPosition.zoom))
            val lines = linesAt(
                TrackCoordinate(point.latitude, point.longitude), picture.lines + picture.network,
                reach = 24 * metersPerDp, lanes = 10 * metersPerDp,
            )
            onTap(lines)
            lines.isNotEmpty()
        }
    }

    override fun addLayers(style: Style) {
        for (source in listOf(NETWORK, CLOSED, RUNNING, ENDS)) style.addSource(GeoJsonSource(source, EMPTY))
        fun line(id: String) = LineLayer(id, id).withProperties(
            PropertyFactory.lineCap(Property.LINE_CAP_ROUND),
            PropertyFactory.lineJoin(Property.LINE_JOIN_ROUND),
        )
        style.addLayer(line(NETWORK).withProperties(PropertyFactory.lineWidth(1f)))
        style.addLayer(line(CLOSED))
        style.addLayer(line(RUNNING).withProperties(PropertyFactory.lineColor(Expression.toColor(Expression.get("color")))))
        style.addLayer(
            CircleLayer(ENDS, ENDS).withProperties(
                PropertyFactory.circleRadius(ifPassed(2.8f, 3.5f)),
                PropertyFactory.circleStrokeWidth(ifPassed(2.5f, 3f)),
                PropertyFactory.circleStrokeColor(Expression.toColor(Expression.get("color"))),
            ),
        )
        // Without the style's fonts there are no names
        if (usesFallbackStyle) return
        style.addLayer(
            SymbolLayer(NAMES, ENDS).withProperties(
                PropertyFactory.textField(Expression.get("name")),
                PropertyFactory.textFont(arrayOf("Noto Sans Bold")),
                PropertyFactory.textSize(ifPassed(12f, 14f)),
                // The ends' names go first where there is no room for all
                PropertyFactory.symbolSortKey(ifPassed(1f, 0f)),
                PropertyFactory.textVariableAnchor(
                    arrayOf(Property.TEXT_ANCHOR_LEFT, Property.TEXT_ANCHOR_RIGHT, Property.TEXT_ANCHOR_TOP, Property.TEXT_ANCHOR_BOTTOM),
                ),
                PropertyFactory.textRadialOffset(0.9f),
                PropertyFactory.textJustify(Property.TEXT_JUSTIFY_AUTO),
                PropertyFactory.textHaloWidth(1.6f),
            ),
        )
    }

    override fun paint(style: Style) {
        style.getLayer(NETWORK)?.setProperties(PropertyFactory.lineColor(grey(0.38f, 0.74f)))
        style.getLayer(CLOSED)?.setProperties(PropertyFactory.lineColor(closed))
        style.getLayer(ENDS)?.setProperties(PropertyFactory.circleColor(grey(0.14f, 1f)))
        style.getLayer(NAMES)?.setProperties(
            PropertyFactory.textColor(
                Expression.switchCase(
                    Expression.toBool(Expression.get("passed")), Expression.color(grey(0.72f, 0.38f)),
                    Expression.color(if (isDark) AndroidColor.WHITE else AndroidColor.rgb(26, 26, 26)),
                ),
            ),
            PropertyFactory.textHaloColor(if (isDark) AndroidColor.argb(200, 0, 0, 0) else AndroidColor.argb(235, 255, 255, 255)),
        )
    }

    override fun draw(style: Style) {
        val picture = picture ?: return
        val count = picture.lines.size
        // East of the track is to the left of a line on its way south
        val offset = byZoom { Expression.product(Expression.toNumber(Expression.get("lane")), Expression.literal(-pitch(it, count))) }
        for ((layer, thinner) in listOf(CLOSED to 0.4f, RUNNING to 0f)) {
            style.getLayer(layer)?.setProperties(
                PropertyFactory.lineOffset(offset),
                PropertyFactory.lineWidth(byZoom { Expression.literal(width(it, count) - thinner) }),
            )
        }
        fun feature(line: StatusMapLine, points: List<TrackCoordinate>) =
            """{"type":"Feature","properties":{"color":"${line.color}","lane":${line.lane}},"geometry":${geometry(points)}}"""
        style.getSourceAs<GeoJsonSource>(NETWORK)?.setGeoJson(
            collection(picture.network.map { """{"type":"Feature","properties":{},"geometry":${geometry(it.whole)}}""" }),
        )
        style.getSourceAs<GeoJsonSource>(CLOSED)?.setGeoJson(collection(picture.lines.map { feature(it, it.whole) }))
        style.getSourceAs<GeoJsonSource>(RUNNING)?.setGeoJson(
            collection(picture.lines.flatMap { line -> line.running.map { feature(line, it) } }),
        )
        drawEnds(style)
    }

    /** The lines' ends on their lanes, one for a station where several end; every line's would crowd the map */
    private fun drawEnds(style: Style) {
        val picture = picture ?: return
        val zoom = map?.cameraPosition?.zoom ?: return
        fun mark(id: String, at: TrackCoordinate, color: String, lane: Double, passed: Boolean): String {
            // MapLibre's tiles are 512 dp; a degree of longitude is as many dp wide everywhere on its projection
            val longitude = at.longitude + lane * pitch(zoom.toFloat(), picture.lines.size) * 360 / (512 * 2.0.pow(zoom))
            return """{"type":"Feature","properties":{"name":${JsonPrimitive(stationName(id))},"color":"$color","passed":$passed},"geometry":{"type":"Point","coordinates":[$longitude,${at.latitude}]}}"""
        }
        val ends = if (picture.lineIds.isEmpty()) emptyList() else picture.lines.flatMap { line -> line.ends.map { line to it } }.groupBy { it.second.stationId }.map { (id, here) ->
            val lane = here.map { it.first.lane }.average()
            val at = here.first().second.coordinate
            val running = here.filter { it.second.isRunning }
            val color = when (running.size) {
                0 -> hex(closed)
                1 -> running.single().first.color
                else -> if (isDark) "#FFFFFF" else "#1A1A1A"
            }
            mark(id, at, color, lane, passed = false)
        }
        // The stations a train runs through without calling: smaller, in grey, and under the ends they are close to
        val passed = picture.lines.flatMap { line -> line.passed.map { mark(it.stationId, it.coordinate, hex(closed), line.lane, passed = true) } }
        style.getSourceAs<GeoJsonSource>(ENDS)?.setGeoJson(collection(passed + ends))
    }

    private val closed get() = grey(0.45f, 0.68f)

    private fun grey(dark: Float, light: Float): Int = (if (isDark) dark else light).let { AndroidColor.rgb(it, it, it) }

    private fun hex(color: Int) = "#%06X".format(color and 0xFFFFFF)

    private companion object {
        const val NETWORK = "status-network"
        const val CLOSED = "status-closed"
        const val RUNNING = "status-running"
        const val ENDS = "status-ends"
        const val NAMES = "status-names"

        /**
         * A line's width in dp by the map's zoom, as iOS draws them: fine with the country on screen, broader up close.
         * (ServiceMapModel.Stroke, whose steps are at 345, 150 and 5 meters to a point)
         */
        val WIDTHS = listOf(7.6f to 1.6f, 8.8f to 2.4f, 13.7f to 6f)

        fun width(zoom: Float, count: Int): Float {
            val (low, high) = WIDTHS.zipWithNext().firstOrNull { zoom < it.second.first } ?: (WIDTHS.last() to WIDTHS.last())
            val part = if (low == high) 0f else ((zoom - low.first) / (high.first - low.first)).coerceIn(0f, 1f)
            return low.second + (high.second - low.second) * part + if (count > CROWD) 0.4f else if (count == 1) 1.8f else 0.8f
        }

        /** From one line's middle to the next's: a sliver of map between them, unless they are so many that they overlap */
        fun pitch(zoom: Float, count: Int) = width(zoom, count).let { if (count > CROWD) it * 0.8f else it + 0.4f }

        /** With more lines than this, the ribbon through Tel Aviv would be wider than the city */
        const val CROWD = 5

        /** For the mark of a station the train runs through, or of an end */
        fun ifPassed(passed: Float, end: Float): Expression =
            Expression.switchCase(Expression.toBool(Expression.get("passed")), Expression.literal(passed), Expression.literal(end))

        fun byZoom(value: (Float) -> Expression): Expression = Expression.interpolate(
            Expression.linear(), Expression.zoom(), *WIDTHS.map { (zoom, _) -> Expression.stop(zoom, value(zoom)) }.toTypedArray(),
        )

        fun geometry(points: List<TrackCoordinate>) =
            points.joinToString(",", """{"type":"LineString","coordinates":[""", "]}") { "[${it.longitude},${it.latitude}]" }

        fun collection(features: List<String>) = features.joinToString(",", """{"type":"FeatureCollection","features":[""", "]}")
    }
}
