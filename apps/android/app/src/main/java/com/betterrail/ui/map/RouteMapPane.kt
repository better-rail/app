package com.betterrail.ui.map

import android.content.Context
import android.graphics.Color as AndroidColor
import android.provider.Settings
import android.view.Gravity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.viewinterop.AndroidView
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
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
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapLibreMapOptions
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonSource
import java.time.LocalDateTime
import kotlin.math.cos
import kotlin.math.max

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
    val context = LocalContext.current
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

    val controller = remember { RouteMapController(context) }
    DisposableEffect(Unit) { onDispose { controller.destroy() } }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event -> controller.onLifecycle(event) }
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            controller.onLifecycle(Lifecycle.Event.ON_STOP)
        }
    }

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

/** Owns the MapLibre view: its style, the route's layers and the camera. */
private class RouteMapController(private val context: Context) {
    val view: MapView
    private var map: MapLibreMap? = null
    private var style: Style? = null
    private var look: MapLook? = null
    private var journey: RouteMapJourney? = null
    private var position: RidePosition? = null
    private var reached: Set<Int> = emptySet()
    private var insets = MapInsets()
    /** A finger moved the map since it was last framed: it stays where it was moved to */
    private var movedByUser = false
    private var started = false
    private var resumed = false
    private var usesFallbackStyle = false
    /** The first framing puts the map in place; later ones glide to theirs */
    private var hasFramed = false
    private val reframe = Runnable { if (!movedByUser) frame(animated = true) }

    init {
        MapLibre.getInstance(context)
        // Opens over Israel, not the whole world, until the first framing
        val start = CameraPosition.Builder().target(LatLng(31.95, 34.95)).zoom(6.5).build()
        view = MapView(context, MapLibreMapOptions.createFromAttributes(context).camera(start))
        view.onCreate(null)
        view.addOnDidFailLoadingMapListener {
            // No network and nothing cached: a plain backdrop still shows the route's line and stops
            if (style == null && !usesFallbackStyle) {
                usesFallbackStyle = true
                loadStyle()
            }
        }
        // Turned or resized: what the map was put to show is framed again in the room it has now, once the layout
        // has settled
        view.addOnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            if (right - left != oldRight - oldLeft || bottom - top != oldBottom - oldTop) scheduleReframe()
        }
        view.getMapAsync { map ->
            this.map = map
            map.uiSettings.apply {
                isLogoEnabled = false
                // The credit is drawn over the map, beside the card, where it stays in view
                isAttributionEnabled = false
                isTiltGesturesEnabled = false
                compassGravity = Gravity.TOP or Gravity.END
            }
            map.setMinZoomPreference(5.5)
            map.setMaxZoomPreference(17.0)
            map.addOnCameraMoveStartedListener { reason ->
                if (reason == MapLibreMap.OnCameraMoveStartedListener.REASON_API_GESTURE) movedByUser = true
            }
            applyInsets()
            frame(animated = false)
            loadStyle()
        }
    }

    fun onLifecycle(event: Lifecycle.Event) {
        when (event) {
            Lifecycle.Event.ON_START -> if (!started) {
                started = true
                view.onStart()
                // Back from the background, perhaps online again: the plain backdrop gives way to the map
                if (usesFallbackStyle) {
                    usesFallbackStyle = false
                    loadStyle()
                }
            }
            Lifecycle.Event.ON_RESUME -> if (!resumed) {
                resumed = true
                view.onResume()
            }
            Lifecycle.Event.ON_PAUSE -> if (resumed) {
                resumed = false
                view.onPause()
            }
            Lifecycle.Event.ON_STOP -> {
                onLifecycle(Lifecycle.Event.ON_PAUSE)
                if (started) {
                    started = false
                    view.onStop()
                }
            }
            else -> Unit
        }
    }

    fun destroy() {
        view.removeCallbacks(reframe)
        onLifecycle(Lifecycle.Event.ON_STOP)
        style = null
        map = null
        view.onDestroy()
    }

    fun setLook(look: MapLook) {
        val previous = this.look
        this.look = look
        if (map == null) return
        // Another map for dark mode, and its names in another language; the route's colors alone are only repainted
        if (previous?.isDark != look.isDark || previous.language != look.language) {
            // The map, not the plain backdrop, unless it still can't load
            usesFallbackStyle = false
            loadStyle()
        } else {
            style?.let(::paint)
        }
    }

    fun setInsets(insets: MapInsets) {
        if (insets == this.insets) return
        this.insets = insets
        applyInsets()
        scheduleReframe()
    }

    fun setJourney(journey: RouteMapJourney?) {
        if (journey === this.journey) return
        val changed = journey?.key != this.journey?.key
        this.journey = journey
        position = null
        reached = emptySet()
        draw()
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
        draw()
    }

    private fun applyInsets() {
        val density = context.resources.displayMetrics.density
        val margin = (12 * density).toInt()
        // Under the strip's buttons, at the same edge
        map?.uiSettings?.setCompassMargins(insets.left + margin, insets.top + (56 * density).toInt(), insets.right + margin, 0)
    }

    private fun scheduleReframe() {
        view.removeCallbacks(reframe)
        view.postDelayed(reframe, REFRAME_SETTLE_MS)
    }

    private fun loadStyle() {
        val map = map ?: return
        val requested = look ?: return
        style = null
        val builder = if (usesFallbackStyle) {
            Style.Builder().fromJson(fallbackStyle(requested.isDark))
        } else {
            Style.Builder().fromUri(if (requested.isDark) DARK_STYLE else LIGHT_STYLE)
        }
        map.setStyle(builder) { loaded ->
            // A newer look asked for another style while this one loaded
            val current = this.look
            if (current == null || current.isDark != requested.isDark || current.language != requested.language) return@setStyle
            style = loaded
            prepare(loaded, current)
            draw()
        }
    }

    /** The base map without its points of interest and with its names in the app's language, and the route's layers over it */
    private fun prepare(style: Style, look: MapLook) {
        val name = localizedName(look.language)
        for (layer in style.layers) {
            if (layer !is SymbolLayer) continue
            // Shops and sights crowd a map that is about one train line; stations stay
            // and so do road numbers, and the names of countries on a map that never leaves one
            val isClutter = (layer.sourceLayer == "poi" && layer.id != "poi_transit") || CLUTTER.any { it in layer.id }
            if (isClutter) layer.setProperties(PropertyFactory.visibility(Property.NONE))
            val field = layer.textField
            val text = if (field.isExpression) field.expression?.toString() else field.value?.toString()
            if (text != null && "name" in text) layer.setProperties(PropertyFactory.textField(name))
        }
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
        paint(style)
    }

    /** The route's colors, which follow the app's theme */
    private fun paint(style: Style) {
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
    private fun draw() {
        val style = style ?: return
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

    /** The route, or all of the rail network when there is none, clear of what covers the map */
    private fun frame(animated: Boolean) {
        val map = map ?: return
        if (view.width == 0 || view.height == 0) return
        val bounds = journey?.points?.let(::bounds) ?: ISRAEL
        val density = context.resources.displayMetrics.density
        val edge = (24 * density).toInt()
        val padding = intArrayOf(insets.left + edge, insets.top + edge, insets.right + edge, insets.bottom + edge)
        // Covered nearly whole: there is no room to frame anything in
        if (view.width - padding[0] - padding[2] < 2 * edge || view.height - padding[1] - padding[3] < 2 * edge) return
        val camera = map.getCameraForLatLngBounds(bounds, padding, 0.0, 0.0) ?: return
        val update = CameraUpdateFactory.newCameraPosition(camera)
        val still = Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        if (animated && hasFramed && !still) map.animateCamera(update, FRAME_MS) else map.moveCamera(update)
        hasFramed = true
    }

    private companion object {
        const val LIGHT_STYLE = "https://tiles.openfreemap.org/styles/liberty"
        const val DARK_STYLE = "https://tiles.openfreemap.org/styles/dark"
        const val SOURCE_AHEAD = "route-ahead"
        const val SOURCE_BEHIND = "route-behind"
        const val SOURCE_STOPS = "route-stops"
        const val LAYER_AHEAD = "route-ahead"
        const val LAYER_BEHIND = "route-behind"
        const val LAYER_STOPS = "route-stops"
        const val LAYER_NAMES = "route-names"
        const val EMPTY = """{"type":"FeatureCollection","features":[]}"""
        val CLUTTER = listOf("shield", "country", "state")
        const val FRAME_MS = 600
        const val REFRAME_SETTLE_MS = 150L

        /** The rail network, Nahariya to Dimona */
        val ISRAEL: LatLngBounds = LatLngBounds.from(33.1, 35.55, 30.8, 34.35)

        fun fallbackStyle(isDark: Boolean) =
            """{"version":8,"sources":{},"layers":[{"id":"background","type":"background","paint":{"background-color":"${if (isDark) "#1c1c1e" else "#e9e7e2"}"}}]}"""

        /** A place's name in the app's language where the map has it, else as it is written there */
        fun localizedName(language: AppLanguage): Expression = when (language) {
            AppLanguage.English -> Expression.coalesce(Expression.get("name:en"), Expression.get("name:latin"), Expression.get("name"))
            else -> Expression.coalesce(Expression.get("name:${language.code}"), Expression.get("name"))
        }

        fun lines(lines: List<List<TrackCoordinate>>): String {
            val json = StringBuilder("""{"type":"Feature","properties":{},"geometry":{"type":"MultiLineString","coordinates":[""")
            lines.forEachIndexed { index, line ->
                if (index > 0) json.append(',')
                line.joinTo(json, ",", prefix = "[", postfix = "]") { "[${it.longitude},${it.latitude}]" }
            }
            return json.append("]}}").toString()
        }

        /** Around the route with a fifth of its size to spare; a trip between neighbouring stations still shows a few kilometers */
        fun bounds(points: List<TrackCoordinate>): LatLngBounds? {
            if (points.isEmpty()) return null
            val south = points.minOf { it.latitude }
            val north = points.maxOf { it.latitude }
            val west = points.minOf { it.longitude }
            val east = points.maxOf { it.longitude }
            val metersPerLatitude = 111_320.0
            val metersPerLongitude = metersPerLatitude * cos(Math.toRadians((south + north) / 2))
            val room = max(max((north - south) * metersPerLatitude, (east - west) * metersPerLongitude), 4_000.0) * 0.2
            return LatLngBounds.from(
                north + room / metersPerLatitude, east + room / metersPerLongitude,
                south - room / metersPerLatitude, west - room / metersPerLongitude,
            )
        }
    }
}
