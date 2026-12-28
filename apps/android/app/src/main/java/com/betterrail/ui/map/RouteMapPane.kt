package com.betterrail.ui.map

import android.content.Context
import android.graphics.Color as AndroidColor
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.viewinterop.AndroidView
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.navigation3.runtime.NavKey
import com.betterrail.data.ride.RidePosition
import com.betterrail.data.ride.isSameRoute
import com.betterrail.data.ride.ridePositionAt
import com.betterrail.data.ride.stationIdsReachedBy
import com.betterrail.data.routes.DateType
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.tracks.RouteMapJourney
import com.betterrail.data.tracks.TrackCoordinate
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.navigation.ActiveRideKey
import com.betterrail.ui.navigation.RouteDetailsKey
import com.betterrail.ui.navigation.RouteListKey
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.RouteLineColors
import kotlinx.coroutines.delay
import kotlinx.serialization.json.JsonPrimitive
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonSource
import java.time.LocalDateTime

/** The parts of the map the card and the bars cover, in pixels: what it shows is framed clear of them */
data class MapInsets(val left: Int = 0, val top: Int = 0, val right: Int = 0, val bottom: Int = 0)

/**
 * The map layout's backdrop: Israel on OpenStreetMap, with the route whose details are open drawn on it, or otherwise
 * the next train of the open list or of the planner's trip. During a ride on that route, the way the train has come is
 * filled in. (iOS: RouteMapPane.swift, on Apple Maps)
 *
 * [top] is the back stack's topmost route screen, which says what to draw.
 */
@Composable
fun RouteMapPane(
    top: NavKey?,
    layout: MapLayoutState,
    insets: MapInsets,
    modifier: Modifier = Modifier,
    viewModel: RouteMapViewModel = hiltViewModel(),
) {
    val colors = BetterRailTheme.colors
    val language = currentLanguage()
    val ride by viewModel.ride.collectAsStateWithLifecycle()
    val planned by viewModel.plannedRoute.collectAsStateWithLifecycle()

    // A list's own search, or the planner's; route details keep the search they were opened from, to come back to
    val search = when (top) {
        is RouteListKey -> runCatching { LocalDateTime.parse(top.time) }.getOrNull()?.let { time ->
            MapSearch(top.originId, top.destinationId, time, DateType.entries.find { it.value == top.dateType } ?: DateType.Departure)
        }
        null -> layout.planned
        else -> null
    }
    LaunchedEffect(top is RouteDetailsKey || top is ActiveRideKey, search) {
        if (top !is RouteDetailsKey && top !is ActiveRideKey) viewModel.show(search)
    }

    val route = when (top) {
        is RouteDetailsKey -> layout.routes[top] ?: remember(top) { viewModel.cachedRoute(top) }
        is ActiveRideKey -> layout.routes[top.details] ?: ride.route
        else -> planned
    }
    val key = route?.let { RouteMapJourney.Key(it, language) }
    // The line of the route before stays until the next one is routed
    var journey by remember { mutableStateOf<RouteMapJourney?>(null) }
    LaunchedEffect(key) {
        if (key == null) journey = null else if (journey?.key != key) journey = viewModel.journey(key)
    }
    // The ride is on the route drawn: its own copy of the route has the latest delays. The same calls as the line was
    // cut at, or the position would count other stretches.
    val ridden = ride.route?.takeIf { rideRoute ->
        route != null && isSameRoute(rideRoute, route) && RouteMapJourney.Key(rideRoute, language).legs == journey?.key?.legs
    }

    val controller = rememberMapController(::RouteMapController)
    val lifecycle = LocalLifecycleOwner.current.lifecycle

    val look = MapLook(
        isDark = colors.isDark,
        language = language,
        line = colors.primary.toArgb(),
        fill = RouteLineColors.inProgressLine(colors.isDark).toArgb(),
    )
    LaunchedEffect(look) { controller.setLook(look) }
    LaunchedEffect(insets) { controller.setInsets(insets) }
    LaunchedEffect(journey) { controller.setJourney(journey) }
    // The split moves with the clock: a second is less than a pixel of track at any zoom the route fits in
    // and stops while the app is in the background, catching up as it comes back
    LaunchedEffect(ridden, journey, lifecycle) {
        if (ridden == null) {
            controller.setRide(null, emptySet())
            return@LaunchedEffect
        }
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                val position = ridePositionAt(ridden, System.currentTimeMillis())
                controller.setRide(position, position?.let { stationIdsReachedBy(ridden, it).toSet() }.orEmpty())
                delay(1_000)
            }
        }
    }

    // The route is in the card, as text; the map only pictures it
    AndroidView(factory = { controller.view }, modifier = modifier.clearAndSetSemantics { })
}

private data class MapLook(val isDark: Boolean, val language: AppLanguage, val line: Int, val fill: Int)

/** The route's layers over the map, and the camera on it */
private class RouteMapController(context: Context) : MapLibreController(context) {
    private var look: MapLook? = null
    private var journey: RouteMapJourney? = null
    private var position: RidePosition? = null
    private var reached: Set<Int> = emptySet()

    override val framedPoints get() = journey?.points

    fun setLook(look: MapLook) {
        this.look = look
        setBase(look.isDark, look.language)
    }

    fun setJourney(journey: RouteMapJourney?) {
        if (journey === this.journey) return
        val changed = journey?.key != this.journey?.key
        this.journey = journey
        position = null
        reached = emptySet()
        redraw()
        if (changed) {
            // A new route is framed whatever the map was moved to before
            movedByUser = false
            frame(animated = true)
        }
    }

    fun setRide(position: RidePosition?, reached: Set<Int>) {
        if (position == this.position && reached == this.reached) return
        this.position = position
        this.reached = reached
        redraw()
    }

    override fun onInsets() {
        val density = context.resources.displayMetrics.density
        val margin = (12 * density).toInt()
        // Under the strip's buttons, at the same edge
        map?.uiSettings?.setCompassMargins(insets.left + margin, insets.top + (56 * density).toInt(), insets.right + margin, 0)
    }

    override fun addLayers(style: Style) {
        style.addSource(GeoJsonSource(SOURCE_AHEAD, EMPTY))
        style.addSource(GeoJsonSource(SOURCE_BEHIND, EMPTY))
        style.addSource(GeoJsonSource(SOURCE_STOPS, EMPTY))
        fun line(id: String, source: String) = LineLayer(id, source).withProperties(
            PropertyFactory.lineWidth(4f),
            PropertyFactory.lineCap(Property.LINE_CAP_ROUND),
            PropertyFactory.lineJoin(Property.LINE_JOIN_ROUND),
        )
        style.addLayer(line(LAYER_AHEAD, SOURCE_AHEAD))
        style.addLayer(line(LAYER_BEHIND, SOURCE_BEHIND))
        val isMajor = Expression.eq(Expression.get("major"), Expression.literal(1))
        style.addLayer(
            CircleLayer(LAYER_STOPS, SOURCE_STOPS).withProperties(
                PropertyFactory.circleRadius(Expression.switchCase(isMajor, Expression.literal(6f), Expression.literal(3.5f))),
                PropertyFactory.circleStrokeColor(AndroidColor.WHITE),
                PropertyFactory.circleStrokeWidth(Expression.switchCase(isMajor, Expression.literal(2.5f), Expression.literal(1.5f))),
            ),
        )
        // The names of the stops the rider boards, changes and gets off at. Without the style's fonts there are none.
        if (!usesFallbackStyle) {
            style.addLayer(
                SymbolLayer(LAYER_NAMES, SOURCE_STOPS).withFilter(isMajor).withProperties(
                    PropertyFactory.textField(Expression.get("name")),
                    PropertyFactory.textFont(arrayOf("Noto Sans Bold")),
                    PropertyFactory.textSize(13f),
                    PropertyFactory.textMaxWidth(9f),
                    // Below the dot, as a map names a place, unless something is in the way there
                    PropertyFactory.textVariableAnchor(
                        arrayOf(Property.TEXT_ANCHOR_TOP, Property.TEXT_ANCHOR_LEFT, Property.TEXT_ANCHOR_RIGHT, Property.TEXT_ANCHOR_BOTTOM),
                    ),
                    PropertyFactory.textRadialOffset(0.9f),
                    PropertyFactory.textJustify(Property.TEXT_JUSTIFY_AUTO),
                    // Always shown, and the map's own names keep out from under them
                    PropertyFactory.textAllowOverlap(true),
                    PropertyFactory.textHaloWidth(1.6f),
                ),
            )
        }
    }

    /** The route's colors, which follow the app's theme */
    override fun paint(style: Style) {
        val look = look ?: return
        style.getLayer(LAYER_AHEAD)?.setProperties(PropertyFactory.lineColor(look.line))
        style.getLayer(LAYER_BEHIND)?.setProperties(PropertyFactory.lineColor(look.fill))
        val isReached = Expression.eq(Expression.get("reached"), Expression.literal(1))
        style.getLayer(LAYER_STOPS)?.setProperties(
            PropertyFactory.circleColor(Expression.switchCase(isReached, Expression.color(look.fill), Expression.color(look.line))),
        )
        // The names are light on a dark edge over a dark map
        style.getLayer(LAYER_NAMES)?.setProperties(
            PropertyFactory.textColor(if (look.isDark) AndroidColor.WHITE else AndroidColor.rgb(38, 38, 38)),
            PropertyFactory.textHaloColor(if (look.isDark) AndroidColor.argb(200, 0, 0, 0) else AndroidColor.argb(235, 255, 255, 255)),
        )
    }

    /** The route's line, in two where a ride is, and its stops */
    override fun draw(style: Style) {
        val journey = journey
        val split = journey?.split(position)
        style.getSourceAs<GeoJsonSource>(SOURCE_AHEAD)?.setGeoJson(lines(split?.ahead.orEmpty()))
        style.getSourceAs<GeoJsonSource>(SOURCE_BEHIND)?.setGeoJson(lines(split?.behind.orEmpty()))
        style.getSourceAs<GeoJsonSource>(SOURCE_STOPS)?.setGeoJson(
            journey?.stops.orEmpty().joinToString(",", prefix = """{"type":"FeatureCollection","features":[""", postfix = "]}") { stop ->
                """{"type":"Feature","properties":{"name":${JsonPrimitive(stop.name)},"major":${if (stop.isMajor) 1 else 0},""" +
                    """"reached":${if (stop.id in reached) 1 else 0}},"geometry":{"type":"Point","coordinates":""" +
                    """[${stop.coordinate.longitude},${stop.coordinate.latitude}]}}"""
            },
        )
    }

    private companion object {
        const val SOURCE_AHEAD = "route-ahead"
        const val SOURCE_BEHIND = "route-behind"
        const val SOURCE_STOPS = "route-stops"
        const val LAYER_AHEAD = "route-ahead"
        const val LAYER_BEHIND = "route-behind"
        const val LAYER_STOPS = "route-stops"
        const val LAYER_NAMES = "route-names"

        fun lines(lines: List<List<TrackCoordinate>>): String {
            val json = StringBuilder("""{"type":"Feature","properties":{},"geometry":{"type":"MultiLineString","coordinates":[""")
            lines.forEachIndexed { index, line ->
                if (index > 0) json.append(',')
                line.joinTo(json, ",", prefix = "[", postfix = "]") { "[${it.longitude},${it.latitude}]" }
            }
            return json.append("]}}").toString()
        }
    }
}
