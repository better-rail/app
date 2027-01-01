package com.betterrail.ui.map

import android.content.Context
import android.provider.Settings
import android.view.Gravity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.tracks.TrackCoordinate
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapLibreMapOptions
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory
import org.maplibre.android.style.layers.SymbolLayer
import kotlin.math.cos
import kotlin.math.max

/** The controller for as long as it is on screen, following the screen's lifecycle */
@Composable
internal fun <C : MapLibreController> rememberMapController(create: (Context) -> C): C {
    val context = LocalContext.current
    val controller = remember { create(context).also { it.start() } }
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
    return controller
}

/** In degrees, which way a map is looked at and how far from straight above, and what it then shows */
internal class Viewpoint(val bearing: Double, val tilt: Double, val marks: List<TiltedView.Mark>)

/**
 * Owns a MapLibre view: OpenStreetMap in the app's language and theme, the camera, and a plain backdrop without a
 * network. What is drawn over it is the subclass's.
 *
 * [overlaid]: the view is drawn with the screen, so it can slide and fade with it, at some cost.
 */
internal abstract class MapLibreController(protected val context: Context, overlaid: Boolean = false) {
    val view: MapView
    protected var map: MapLibreMap? = null
        private set
    protected var style: Style? = null
        private set
    protected var insets = MapInsets()
        private set
    /** A finger moved the map since it was last framed: it stays where it was moved to */
    protected var movedByUser = false
    protected var usesFallbackStyle = false
        private set
    private var isDark: Boolean? = null
    private var language: AppLanguage? = null
    private var started = false
    private var resumed = false
    /** The first framing puts the map in place; later ones glide to theirs */
    private var hasFramed = false
    private val reframe = Runnable { if (!movedByUser) frame(animated = true) }

    /** What the map shows; the whole rail network when null */
    protected abstract val framedPoints: List<TrackCoordinate>?

    /** In meters: what spans less has the room around it of something this large */
    protected open val leastSpan = 4_000.0

    /** Where it is seen from; straight above, with north up, when null */
    protected open val viewpoint: Viewpoint? = null

    /** Puts the layers over a base map that has just loaded */
    protected abstract fun addLayers(style: Style)

    /** The layers' colors */
    protected abstract fun paint(style: Style)

    /** What is in the layers */
    protected abstract fun draw(style: Style)

    /** Called with the base map up and the layers on it */
    var onLoaded: () -> Unit = {}

    /** Called once MapLibre has rendered a complete frame (style, tiles and overlays) */
    var onFullyRendered: () -> Unit = {}

    /** Whether the current style and layers are already loaded */
    val isStyleLoaded: Boolean get() = style != null

    protected open fun onReady(map: MapLibreMap) = Unit

    protected open fun onInsets() = Unit

    /** Lets the next framing snap into place instead of gliding from a previous session's view */
    protected fun resetFraming() {
        hasFramed = false
    }

    init {
        MapLibre.getInstance(context)
        // Opens over Israel, not the whole world, until the first framing
        val start = CameraPosition.Builder().target(LatLng(31.95, 34.95)).zoom(6.5).build()
        view = MapView(context, MapLibreMapOptions.createFromAttributes(context).camera(start).textureMode(overlaid))
        view.onCreate(null)
    }

    fun start() {
        view.addOnDidFailLoadingMapListener {
            // No network and nothing cached: a plain backdrop still shows the lines and stops
            if (style == null && !usesFallbackStyle) {
                usesFallbackStyle = true
                loadStyle()
            }
        }
        view.addOnDidBecomeIdleListener { onFullyRendered() }
        // Turned or resized: what the map was put to show is framed again in the room it has now, once the layout
        // has settled. On the first layout there is nothing to settle: snap immediately.
        view.addOnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            if (right - left != oldRight - oldLeft || bottom - top != oldBottom - oldTop) {
                if (!hasFramed) frame(animated = false) else scheduleReframe()
            }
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
            onReady(map)
            onInsets()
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

    /** Another map for dark mode, and its names in another language; otherwise the layers are only repainted */
    protected fun setBase(isDark: Boolean, language: AppLanguage) {
        val changed = this.isDark != isDark || this.language != language
        this.isDark = isDark
        this.language = language
        if (map == null) return
        if (changed) {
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
        onInsets()
        if (!hasFramed) frame(animated = false) else scheduleReframe()
    }

    protected fun redraw() {
        style?.let(::draw)
    }

    private fun scheduleReframe() {
        view.removeCallbacks(reframe)
        view.postDelayed(reframe, REFRAME_SETTLE_MS)
    }

    private fun loadStyle() {
        val map = map ?: return
        val isDark = isDark ?: return
        val language = language ?: return
        style = null
        val builder = if (usesFallbackStyle) {
            Style.Builder().fromJson(fallbackStyle(isDark))
        } else {
            Style.Builder().fromUri(if (isDark) DARK_STYLE else LIGHT_STYLE)
        }
        map.setStyle(builder) { loaded ->
            // A newer look asked for another style while this one loaded
            if (this.isDark != isDark || this.language != language) return@setStyle
            style = loaded
            prepare(loaded, language)
            addLayers(loaded)
            paint(loaded)
            draw(loaded)
            onLoaded()
        }
    }

    /** The base map without its points of interest and with its names in the app's language */
    private fun prepare(style: Style, language: AppLanguage) {
        val name = localizedName(language)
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
    }

    /** What the map is about, clear of what covers it */
    protected fun frame(animated: Boolean) {
        val map = map ?: return
        if (view.width == 0 || view.height == 0) return
        val points = framedPoints
        val bounds = points?.let { bounds(it, leastSpan) } ?: ISRAEL
        val density = context.resources.displayMetrics.density
        val edge = (24 * density).toInt()
        val padding = intArrayOf(insets.left + edge, insets.top + edge, insets.right + edge, insets.bottom + edge)
        // Covered nearly whole: there is no room to frame anything in
        if (view.width - padding[0] - padding[2] < 2 * edge || view.height - padding[1] - padding[3] < 2 * edge) return
        val camera = viewpoint?.let { camera(it, density) } ?: map.getCameraForLatLngBounds(bounds, padding, 0.0, 0.0) ?: return
        val update = CameraUpdateFactory.newCameraPosition(camera)
        val still = Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        if (animated && hasFramed && !still) map.animateCamera(update, FRAME_MS) else map.moveCamera(update)
        // Framing the fallback whole-Israel view before lines arrive shouldn't make the first real framing glide
        if (points != null) hasFramed = true
    }

    private fun camera(from: Viewpoint, density: Float): CameraPosition? {
        val room = insets.run { doubleArrayOf(left + 24.0 * density, top + 6.0 * density, right + 24.0 * density, bottom + 6.0 * density) }
        val (width, height) = (view.width - room[0] - room[2]) / density to (view.height - room[1] - room[3]) / density
        fun fitting(marks: List<TiltedView.Mark>) = TiltedView.fitting(marks, width, height, view.height / density.toDouble(), from.bearing, from.tilt)
        // Where there is too little room for the labels, at least for their height, or for what they are of
        val fitted = fitting(from.marks) ?: fitting(from.marks.map { it.copy(left = 0.0, right = 0.0) })
            ?: fitting(from.marks.map { TiltedView.Mark(it.at) }) ?: return null
        return CameraPosition.Builder()
            .target(LatLng(fitted.center.latitude, fitted.center.longitude)).zoom(fitted.zoom).bearing(from.bearing).tilt(from.tilt)
            .padding(room[0], room[1], room[2], room[3])
            .build()
    }

    protected companion object {
        private const val LIGHT_STYLE = "https://tiles.openfreemap.org/styles/liberty"
        private const val DARK_STYLE = "https://tiles.openfreemap.org/styles/dark"
        const val EMPTY = """{"type":"FeatureCollection","features":[]}"""
        private val CLUTTER = listOf("shield", "country", "state")
        const val FRAME_MS = 600
        private const val REFRAME_SETTLE_MS = 150L

        /** The rail network, Nahariya to Dimona */
        private val ISRAEL: LatLngBounds = LatLngBounds.from(33.1, 35.55, 30.8, 34.35)

        private fun fallbackStyle(isDark: Boolean) =
            """{"version":8,"sources":{},"layers":[{"id":"background","type":"background","paint":{"background-color":"${if (isDark) "#1c1c1e" else "#e9e7e2"}"}}]}"""

        /** A place's name in the app's language where the map has it, else as it is written there */
        private fun localizedName(language: AppLanguage): Expression = when (language) {
            AppLanguage.English -> Expression.coalesce(Expression.get("name:en"), Expression.get("name:latin"), Expression.get("name"))
            else -> Expression.coalesce(Expression.get("name:${language.code}"), Expression.get("name"))
        }

        /** Around the route with a fifth of its size to spare, or of [leastSpan]: a trip between neighbouring stations still shows a few kilometers */
        private fun bounds(points: List<TrackCoordinate>, leastSpan: Double): LatLngBounds? {
            if (points.isEmpty()) return null
            val south = points.minOf { it.latitude }
            val north = points.maxOf { it.latitude }
            val west = points.minOf { it.longitude }
            val east = points.maxOf { it.longitude }
            val metersPerLatitude = 111_320.0
            val metersPerLongitude = metersPerLatitude * cos(Math.toRadians((south + north) / 2))
            val room = max(max((north - south) * metersPerLatitude, (east - west) * metersPerLongitude), leastSpan) * 0.2
            return LatLngBounds.from(
                north + room / metersPerLatitude, east + room / metersPerLongitude,
                south - room / metersPerLatitude, west - room / metersPerLongitude,
            )
        }
    }
}
