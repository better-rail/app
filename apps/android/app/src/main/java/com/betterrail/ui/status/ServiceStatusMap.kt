package com.betterrail.ui.status

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.BitmapFactory
import android.graphics.Color as AndroidColor
import android.view.View
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.graphics.createBitmap
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.ServiceUpdate
import com.betterrail.data.status.StatusMapLine
import com.betterrail.data.status.linesAt
import com.betterrail.data.status.openBadgeOf
import com.betterrail.data.status.stationOpenState
import com.betterrail.data.tracks.TrackCoordinate
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.map.MapInsets
import com.betterrail.ui.map.MapLibreController
import com.betterrail.ui.map.rememberMapController
import com.betterrail.ui.theme.BetterRailTheme
import java.io.File
import kotlin.math.cos
import kotlin.math.pow
import kotlinx.serialization.json.JsonPrimitive
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngQuad
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory
import org.maplibre.android.style.layers.RasterLayer
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.layers.TransitionOptions
import org.maplibre.android.style.sources.GeoJsonOptions
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.android.style.sources.ImageSource

/** The lines in front, and the rest of the network behind them. */
class StatusMapPicture(
    val lineIds: List<String>,
    /** The one train of the line in front that is drawn, for a train's page */
    val trainNumber: Int?,
    val lines: List<StatusMapLine>,
    val network: List<StatusMapLine>,
    /** The station the map is on, rather than on all of the lines */
    val station: StatusMapLine.End? = null,
    /** The announced change whose lines are in front, as they run while it lasts */
    val updateId: String? = null,
    /** What that change closes, which the map is on rather than on all of the lines */
    val closed: List<TrackCoordinate> = emptyList(),
) {
    fun at(station: StatusMapLine.End?) = StatusMapPicture(lineIds, trainNumber, lines, network, station, updateId, closed)
}

private val BLOCK_TOUCHES = View.OnTouchListener { _, _ -> true }

/**
 * The rider's lines in their colours over the rest of the network in grey, or every line when [lineIds] is empty (iOS
 * ServiceStatusMap.swift). It glides to other lines when they change, and to the station with [stationId] while its card is open.
 * With an [update], [lineIds] are its lines: cut where it cuts them, with the stations it closes.
 */
@Composable
internal fun ServiceStatusMap(
    lineIds: List<String>,
    trainNumber: Int?,
    update: ServiceUpdate?,
    stationId: String?,
    viewModel: ServiceStatusViewModel,
    insets: MapInsets,
    onTap: (List<String>) -> Unit,
    modifier: Modifier = Modifier,
    fadesIn: Boolean = false,
    interactive: Boolean = true,
    shown: Boolean = true,
    onIdle: () -> Unit = {},
) {
    val controller = rememberMapController(::ServiceStatusMapController)
    val isDark = BetterRailTheme.colors.isDark
    val language = currentLanguage()
    val live = shown && interactive
    val pictures = remember(viewModel, lineIds, trainNumber, live, update) {
        viewModel.mapPicture(lineIds, trainNumber, live, update)
    }
    val picture by pictures.collectAsStateWithLifecycle(initialValue = viewModel.cachedMapPicture(lineIds, trainNumber, update))
    LaunchedEffect(isDark, language) { controller.setLook(isDark, language, viewModel.stations) }
    LaunchedEffect(insets) { controller.setInsets(insets) }
    val tapped by rememberUpdatedState(onTap)
    LaunchedEffect(controller) { controller.onTap = { tapped(it) } }
    var wasShown by remember { mutableStateOf(shown) }
    LaunchedEffect(shown) {
        if (shown && !wasShown) controller.prepareForShow(lineIds, trainNumber, update?.id, stationId)
        wasShown = shown
    }
    val station = remember(stationId) { stationId?.let(viewModel::stationOnMap) }
    val stationPictures = remember(stationId) { viewModel.stationPictures.current() }
    val entrances = rememberEntranceMarks(stationId?.takeIf { StationModel.of(it, stationPictures)?.halls?.isNotEmpty() == true }, language, viewModel)
    LaunchedEffect(entrances) { controller.setEntrances(entrances) }
    LaunchedEffect(picture, station, lineIds, update?.id) {
        // A line opened from the station: the map goes from the one right to the other, once that is laid out
        picture?.takeIf { it.lineIds == lineIds && it.updateId == update?.id }?.let { controller.setPicture(it.at(station), stationPictures) }
    }
    // Over another map it comes in once there is a map to see, not as a blank
    var isLoaded by remember { mutableStateOf(controller.isStyleLoaded) }
    val idle by rememberUpdatedState(onIdle)
    LaunchedEffect(controller) {
        controller.onLoaded = { isLoaded = true }
        controller.onFullyRendered = {
            if (controller.isStyleLoaded && controller.hasDrawnPicture) idle()
        }
    }
    val alpha by animateFloatAsState(if (isLoaded || !fadesIn) 1f else 0f, tween(300), label = "Status map")
    // The lines are listed in the page, as text; the map only pictures them
    AndroidView(
        factory = {
            controller.view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            controller.view
        },
        update = { it.setOnTouchListener(if (interactive) null else BLOCK_TOUCHES) },
        modifier = modifier.graphicsLayer { this.alpha = alpha }.clearAndSetSemantics { },
    )
}

/** The entrances of a station, as they are now */
@Composable
private fun rememberEntranceMarks(stationId: String?, language: AppLanguage, viewModel: ServiceStatusViewModel): List<EntranceMark> {
    val id = stationId ?: return emptyList()
    val (entrances, clock) = remember(viewModel, id, language) { viewModel.entrances(id, language.code) }
        .collectAsStateWithLifecycle(initialValue = null).value ?: return emptyList()
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    val texts = rememberStatusTexts(viewModel.stations, rail)
    return entrances.mapNotNull {
        val entrance = it.forDisplay(id, texts::string)
        val at = entrance.location ?: return@mapNotNull null
        val state = stationOpenState(listOf(entrance), clock)
        val badge = openBadgeOf(state, clock)
        EntranceMark(entrance.id, TrackCoordinate(at.lat, at.lon), badge, entrance.name, badge?.let { openBadgeText(it, texts.openStateDetail(state, clock.day)) })
    }
}

private class ServiceStatusMapController(context: Context) : MapLibreController(context, overlaid = true) {
    private var picture: StatusMapPicture? = null
    /** The picture before the lines in front or the station last changed, while what is no longer there fades out */
    private var before: StatusMapPicture? = null
    /** The lines and the ends that weren't in it, which fade in */
    private var entering = emptySet<String>()
    private var enteringEnds = emptySet<String>()
    private var fade = 1f
    private var fading: ValueAnimator? = null
    private var isDark = false
    /** The downloaded pictures of the stations' buildings, by name */
    private var stationPictures = emptyMap<String, File>()
    /** Of the station the map is on */
    private val model get() = StationModel.of(picture?.station?.stationId, stationPictures)
    /** The one that is its station's mark, as the map was last drawn */
    private var standing: StationModel? = null
    /** Of the station the map is on, when its halls are on it */
    private var entrances = emptyList<EntranceMark>()
    /** What the halls and the entrances on the map were last drawn from */
    private var drawnHalls: Pair<StationModel?, List<EntranceMark>>? = null
    private var stationName: (String) -> String = { it }
    private var snapNext = false

    /** Whether a non-null picture has been uploaded to the loaded style */
    var hasDrawnPicture: Boolean = false
        private set

    /** The lines under a finger, the nearest first */
    var onTap: (List<String>) -> Unit = {}

    override val framedPoints get() = picture?.station?.let { model?.surroundings ?: around(it.coordinate) }
        ?: picture?.closed?.takeIf { it.isNotEmpty() }?.let { places -> places.singleOrNull()?.let { around(it) } ?: places }
        ?: picture?.lines?.flatMap { it.whole }?.takeIf { it.isNotEmpty() }

    override val leastSpan get() = if (model != null) 0.0 else super.leastSpan

    override val viewpoint get() = model?.viewpoint

    /** Re-opens freshly framed without gliding from a previous session's pan or line */
    fun prepareForShow(lineIds: List<String>, trainNumber: Int?, updateId: String?, stationId: String?) {
        fading?.cancel()
        before = null
        fade = 1f
        movedByUser = false
        val current = picture
        snapNext = current == null || current.lineIds != lineIds || current.trainNumber != trainNumber || current.updateId != updateId ||
            current.station?.stationId != stationId
        resetFraming()
        frame(animated = false)
    }

    fun setLook(isDark: Boolean, language: AppLanguage, stations: StationsRepository) {
        this.isDark = isDark
        stationName = { id -> stations[id]?.let { it.shortName(language) ?: it.name(language) } ?: id }
        setBase(isDark, language)
    }

    fun setEntrances(entrances: List<EntranceMark>) {
        if (entrances == this.entrances) return
        this.entrances = entrances
        style?.let(::drawHalls)
    }

    fun setPicture(picture: StatusMapPicture, stationPictures: Map<String, File>) {
        this.stationPictures = stationPictures
        val last = this.picture
        val changesStation = picture.station?.stationId != last?.station?.stationId
        // Also when the same one comes to close something else
        val changesUpdate = picture.updateId != last?.updateId || picture.closed != last?.closed.orEmpty()
        val changed = picture.lineIds != last?.lineIds || picture.trainNumber != last?.trainNumber || changesUpdate || changesStation
        this.picture = picture
        val snap = snapNext
        snapNext = false
        val fades = !snap && last != null && (last.lineSet != picture.lineSet || changesUpdate || changesStation)
        if (last != null && fades) {
            before = last
            entering = picture.lineSet - last.lineSet
            enteringEnds = picture.endSet - last.endSet
            fade = 0f
        } else if (snap) {
            before = null
            entering = emptySet()
            enteringEnds = emptySet()
            fade = 1f
        }
        redraw()
        if (fades) startFade()
        if (changed) {
            // Other lines, a change or a station are gone to whatever the map was moved to before
            movedByUser = false
            frame(animated = !snap && last != null)
        }
    }

    private val StatusMapPicture.lineSet get() = lines.mapTo(HashSet()) { it.lineId }

    /** The stations ringed and named, the ones a train passes too; every line's would crowd the map */
    private val StatusMapPicture.endSet: Set<String> get() {
        val ends = if (lineIds.isEmpty()) emptyList() else lines.flatMap { line -> (line.ends + line.passed).map { it.stationId } }
        return (ends + listOfNotNull(station?.stationId)).toSet()
    }

    private fun startFade() {
        fading?.cancel()
        // Without animations on the device it ends at once
        fading = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = FADE_MS
            addUpdateListener {
                fade = it.animatedValue as Float
                if (fade == 1f) before = null
                val style = style ?: return@addUpdateListener
                paintFade(style)
                // Unseen names would still keep others from their places
                if (fade == 1f) for (source in SOURCES) style.getSourceAs<GeoJsonSource>(source + LEAVING)?.setGeoJson(EMPTY)
            }
            start()
        }
    }

    private fun paintFade(style: Style) {
        for ((group, opacity) in listOf(LEAVING to 1 - fade, ENTERING to fade)) {
            for (line in listOf(CLOSED, RUNNING)) style.getLayer(line + group)?.setProperties(PropertyFactory.lineOpacity(opacity))
            style.getLayer(ENDS + group)?.setProperties(PropertyFactory.circleOpacity(opacity), PropertyFactory.circleStrokeOpacity(opacity))
            style.getLayer(NAMES + group)?.setProperties(PropertyFactory.textOpacity(opacity))
        }
    }

    override fun onReady(map: MapLibreMap) {
        map.uiSettings.isCompassEnabled = false
        map.uiSettings.isRotateGesturesEnabled = false
        // Up to a station's doors
        map.setMaxZoomPreference(18.5)
        // The lanes keep their width on screen, so the ends move on the ground with the zoom
        map.addOnCameraIdleListener { style?.let(::drawEnds) }
        map.addOnCameraMoveListener { if (standingModel() != standing) style?.let(::drawEnds) }
        map.addOnMapClickListener { point ->
            val picture = picture ?: return@addOnMapClickListener false
            val metersPerDp = metersPerDp(point.latitude, map.cameraPosition.zoom)
            val lines = linesAt(
                TrackCoordinate(point.latitude, point.longitude), picture.lines + picture.network,
                reach = 24 * metersPerDp, lanes = 10 * metersPerDp,
            )
            onTap(lines)
            lines.isNotEmpty()
        }
    }

    /** Not where no train stops, which the ring tells, and without the style's fonts, for its name, there is none */
    private fun standingModel(): StationModel? {
        val picture = picture ?: return null
        val model = model?.takeIf { !usesFallbackStyle } ?: return null
        val zoom = map?.cameraPosition?.zoom ?: return null
        fun List<StatusMapLine.End>.here() = filter { it.stationId == model.stationId }
        val stops = picture.lines.flatMap { it.stations.here() }
        return model.takeIf {
            it.stands(metersPerDp(it.center.latitude, zoom)) && picture.lines.none { line -> line.passed.here().isNotEmpty() } &&
                (stops.isEmpty() || stops.any { stop -> stop.isRunning })
        }
    }

    override fun addLayers(style: Style) {
        hasDrawnPicture = false
        drawnHalls = null
        // All in one frame: loaded each in its own time, a line would be gone on its way from one group to another
        for (source in listOf(NETWORK) + GROUPS.flatMap { group -> SOURCES.map { it + group } }) {
            style.addSource(GeoJsonSource(source, EMPTY, GeoJsonOptions().withSynchronousUpdate(true)))
        }
        fun line(id: String) = LineLayer(id, id).withProperties(
            PropertyFactory.lineCap(Property.LINE_CAP_ROUND),
            PropertyFactory.lineJoin(Property.LINE_JOIN_ROUND),
        ).apply { lineOpacityTransition = AT_ONCE }
        style.addLayer(line(NETWORK).withProperties(PropertyFactory.lineWidth(1f)))
        // The grey is all along a line, also where it runs: under the colours of every other
        for (group in GROUPS) style.addLayer(line(CLOSED + group))
        for (group in GROUPS) {
            style.addLayer(line(RUNNING + group).withProperties(PropertyFactory.lineColor(Expression.toColor(Expression.get("color")))))
        }
        for (model in StationModel.all) {
            if (model.picture(isDark) == null) continue
            style.addSource(ImageSource(MODELS + model.stationId, quad(model.corners), createBitmap(1, 1)))
            style.addLayer(raster(MODELS + model.stationId))
        }
        // The sides of buildings less in the dark than MapLibre has them, for the station's to stand out
        style.light?.setIntensity(0.25f)
        for ((index, hall) in StationModel.all.flatMap { it.halls }.withIndex()) {
            style.addSource(ImageSource(HALLS + index, quad(hall.corners), createBitmap(1, 1)))
            style.addLayer(raster(HALLS + index))
        }
        for (group in GROUPS) {
            style.addLayer(
                CircleLayer(ENDS + group, ENDS + group).withProperties(
                    PropertyFactory.circleRadius(ifPassed(2.8f, 3.5f, focused = 5.5f)),
                    PropertyFactory.circleStrokeWidth(ifPassed(2.5f, 3f, focused = 4.5f)),
                    PropertyFactory.circleStrokeColor(Expression.toColor(Expression.get("color"))),
                    // Under the ends they are close to
                    PropertyFactory.circleSortKey(ifPassed(0f, 1f)),
                ).apply {
                    circleOpacityTransition = AT_ONCE
                    circleStrokeOpacityTransition = AT_ONCE
                },
            )
        }
        // Without the style's fonts there are no names
        if (usesFallbackStyle) return
        for (group in GROUPS) {
            style.addLayer(
                SymbolLayer(NAMES + group, ENDS + group).withProperties(
                    PropertyFactory.textField(Expression.get("name")),
                    PropertyFactory.textFont(arrayOf("Noto Sans Bold")),
                    PropertyFactory.textSize(ifPassed(12f, 14f)),
                    PropertyFactory.textVariableAnchor(
                        arrayOf(Property.TEXT_ANCHOR_LEFT, Property.TEXT_ANCHOR_RIGHT, Property.TEXT_ANCHOR_TOP, Property.TEXT_ANCHOR_BOTTOM),
                    ),
                    PropertyFactory.textRadialOffset(0.9f),
                    PropertyFactory.textJustify(Property.TEXT_JUSTIFY_AUTO),
                    PropertyFactory.textHaloWidth(1.6f),
                ).apply { textOpacityTransition = AT_ONCE },
            )
        }
        style.addSource(GeoJsonSource(MODELS, EMPTY, GeoJsonOptions().withSynchronousUpdate(true)))
        style.addLayer(
            SymbolLayer(MODELS, MODELS).withProperties(
                PropertyFactory.textField(Expression.get("name")),
                PropertyFactory.textFont(arrayOf("Noto Sans Bold")),
                PropertyFactory.textSize(14f),
                PropertyFactory.textAnchor(Property.TEXT_ANCHOR_TOP),
                PropertyFactory.textOffset(arrayOf(0f, 0.2f)),
                PropertyFactory.textHaloWidth(1.6f),
                PropertyFactory.textAllowOverlap(true),
            ),
        )
        style.addSource(GeoJsonSource(ENTRANCES, EMPTY, GeoJsonOptions().withSynchronousUpdate(true)))
        for (part in listOf("label", "door")) {
            style.addLayer(
                SymbolLayer(ENTRANCES + part, ENTRANCES).withProperties(
                    PropertyFactory.iconImage(Expression.get(part)),
                    PropertyFactory.iconAllowOverlap(true),
                    PropertyFactory.iconIgnorePlacement(true),
                ),
            )
        }
        style.getLayer(ENTRANCES + "label")?.setProperties(
            PropertyFactory.iconAnchor(Expression.get("anchor")),
            PropertyFactory.iconOffset(Expression.get("offset")),
        )
    }

    override fun paint(style: Style) {
        style.getLayer(NETWORK)?.setProperties(PropertyFactory.lineColor(grey(0.38f, 0.74f)))
        for (group in GROUPS) {
            style.getLayer(CLOSED + group)?.setProperties(PropertyFactory.lineColor(closed))
            style.getLayer(ENDS + group)?.setProperties(PropertyFactory.circleColor(grey(0.14f, 1f)))
        }
        for (names in GROUPS.map { NAMES + it } + MODELS) {
            style.getLayer(names)?.setProperties(
                PropertyFactory.textColor(
                    Expression.switchCase(
                        Expression.toBool(Expression.get("passed")), Expression.color(grey(0.72f, 0.38f)),
                        Expression.color(if (isDark) AndroidColor.WHITE else AndroidColor.rgb(26, 26, 26)),
                    ),
                ),
                PropertyFactory.textHaloColor(if (isDark) AndroidColor.argb(200, 0, 0, 0) else AndroidColor.argb(235, 255, 255, 255)),
            )
        }
    }

    override fun draw(style: Style) {
        val picture = picture ?: return
        paintFade(style)
        style.getSourceAs<GeoJsonSource>(NETWORK)?.setGeoJson(
            collection(picture.network.map { """{"type":"Feature","properties":{},"geometry":${geometry(it.whole)}}""" }),
        )
        // On their old lanes, before the picture they were in is gone
        before?.let { before -> drawLines(style, LEAVING, before.lines.filter { it.lineId !in picture.lineSet }, before.lines.size) }
        val (new, staying) = picture.lines.partition { it.lineId in entering }
        drawLines(style, ENTERING, new, picture.lines.size)
        drawLines(style, STAYING, staying, picture.lines.size)
        drawEnds(style)
        hasDrawnPicture = true
    }

    /** Some of the [count] lines of a picture */
    private fun drawLines(style: Style, group: String, lines: List<StatusMapLine>, count: Int) {
        // East of the track is to the left of a line on its way south
        val offset = byZoom { Expression.product(Expression.toNumber(Expression.get("lane")), Expression.literal(-pitch(it, count))) }
        for ((layer, thinner) in listOf(CLOSED to 0.4f, RUNNING to 0f)) {
            style.getLayer(layer + group)?.setProperties(
                PropertyFactory.lineOffset(offset),
                PropertyFactory.lineWidth(byZoom { Expression.literal(width(it, count) - thinner) }),
            )
        }
        fun feature(line: StatusMapLine, points: List<TrackCoordinate>) =
            """{"type":"Feature","properties":{"color":"${line.color}","lane":${line.lane}},"geometry":${geometry(points)}}"""
        style.getSourceAs<GeoJsonSource>(CLOSED + group)?.setGeoJson(collection(lines.map { feature(it, it.whole) }))
        style.getSourceAs<GeoJsonSource>(RUNNING + group)?.setGeoJson(
            collection(lines.flatMap { line -> line.running.map { feature(line, it) } }),
        )
    }

    private fun drawEnds(style: Style) {
        val picture = picture ?: return
        standing = standingModel()
        drawHalls(style)
        // Under the buildings; an entrance's label tells enough
        style.getSourceAs<GeoJsonSource>(MODELS)?.setGeoJson(
            collection(listOfNotNull(standing?.takeIf { entrances.isEmpty() }).map {
                """{"type":"Feature","properties":{"name":${JsonPrimitive(stationName(it.stationId))},"passed":false},"geometry":{"type":"Point","coordinates":[${it.center.longitude},${it.corners.last().latitude}]}}"""
            }),
        )
        before?.let { drawEnds(style, LEAVING, it, it.endSet - picture.endSet) }
        drawEnds(style, ENTERING, picture, picture.endSet intersect enteringEnds)
        drawEnds(style, STAYING, picture, picture.endSet - enteringEnds)
    }

    /** The buildings of the station the map is on, each hall lit or grey as its entrance is open or closed, and its entrances */
    private fun drawHalls(style: Style) {
        if (drawnHalls == standing to entrances) return
        drawnHalls = standing to entrances
        fun show(id: String, picture: String?) {
            picture?.let(stationPictures::get)?.let { BitmapFactory.decodeFile(it.path) }?.let { style.getSourceAs<ImageSource>(id)?.setImage(it) }
            style.getLayer(id)?.setProperties(PropertyFactory.rasterOpacity(if (picture != null) 1f else 0f))
        }
        for (model in StationModel.all) show(MODELS + model.stationId, if (model == standing) model.picture(isDark) else null)
        val halls = standing?.halls.orEmpty()
        val marks = entrances.takeIf { halls.isNotEmpty() }.orEmpty()
        for ((index, hall) in StationModel.all.flatMap { it.halls }.withIndex()) {
            show(HALLS + index, if (hall in halls) hall.picture(isOpen = !hall.isClosed(marks), isDark) else null)
        }
        val pictures = EntranceMarks(context, isDark)
        style.getSourceAs<GeoJsonSource>(ENTRANCES)?.setGeoJson(
            collection(marks.mapIndexed { index, mark ->
                val door = "entrance-door-${mark.badge}"
                style.addImage(door, pictures.door(mark.badge))
                style.addImage("entrance-label-$index", pictures.label(mark))
                val own = standing?.door(mark)
                val (side, at) = (own?.label ?: LabelSide.Above) to (own?.at ?: mark.at)
                """{"type":"Feature","properties":{"door":"$door","label":"entrance-label-$index","anchor":"${side.anchor}","offset":${side.offset}},"geometry":{"type":"Point","coordinates":[${at.longitude},${at.latitude}]}}"""
            }),
        )
    }

    /** The ends and the passed stations at [marked] on their lanes, one for a station where several lines end */
    private fun drawEnds(style: Style, group: String, picture: StatusMapPicture, marked: Set<String>) {
        val stations = marked - setOfNotNull(standing?.stationId)
        val zoom = map?.cameraPosition?.zoom ?: return
        fun mark(id: String, at: TrackCoordinate, color: String, lane: Double, passed: Boolean): String {
            // MapLibre's tiles are 512 dp; a degree of longitude is as many dp wide everywhere on its projection
            val longitude = at.longitude + lane * pitch(zoom.toFloat(), picture.lines.size) * 360 / (512 * 2.0.pow(zoom))
            return """{"type":"Feature","properties":{"name":${JsonPrimitive(stationName(id))},"color":"$color","passed":$passed,"focused":${id == picture.station?.stationId}},"geometry":{"type":"Point","coordinates":[$longitude,${at.latitude}]}}"""
        }
        val station = picture.station?.takeIf { it.stationId in stations }
        // The station the map is on is marked as an end is, unless the train passes it
        val focus = picture.lines.mapNotNull { line ->
            line.stations.firstOrNull { it.stationId == station?.stationId && line.passed.none { passed -> passed.stationId == it.stationId } }?.let { line to it }
        }
        val lineEnds = picture.lines.flatMap { line -> line.ends.filter { it.stationId != station?.stationId }.map { line to it } }
        val ends = (focus + lineEnds).groupBy { it.second.stationId }.filterKeys { it in stations }.map { (id, here) ->
            val lane = here.map { it.first.lane }.average()
            val at = here.first().second.coordinate
            val running = here.filter { it.second.isRunning }
            val color = when (running.size) {
                0 -> hex(closed)
                1 -> running.single().first.color
                else -> shared
            }
            mark(id, at, color, lane, passed = false)
        }
        // The stations a train runs through without calling: smaller, and in grey
        val passed = picture.lines.flatMap { line -> line.passed.filter { it.stationId in stations }.map { mark(it.stationId, it.coordinate, hex(closed), line.lane, passed = true) } }
        // On none of the lines in front
        val alone = station?.takeIf { here -> picture.lines.none { line -> line.stations.any { it.stationId == here.stationId } } }
            ?.let { mark(it.stationId, it.coordinate, shared, 0.0, passed = false) }
        // The ends' names go first where there is no room for all. Not by a sort key: MapLibre would fade in every name after
        // the first key's, so in a fade the passed stations' would be gone at once.
        style.getSourceAs<GeoJsonSource>(ENDS + group)?.setGeoJson(collection(listOfNotNull(alone) + ends + passed))
    }

    /** Of a station of several lines */
    private val shared get() = if (isDark) "#FFFFFF" else "#1A1A1A"

    private val closed get() = grey(0.45f, 0.68f)

    private fun grey(dark: Float, light: Float): Int = (if (isDark) dark else light).let { AndroidColor.rgb(it, it, it) }

    private fun hex(color: Int) = "#%06X".format(color and 0xFFFFFF)

    private companion object {
        const val NETWORK = "status-network"
        const val CLOSED = "status-closed"
        const val RUNNING = "status-running"
        const val ENDS = "status-ends"
        const val NAMES = "status-names"
        const val MODELS = "status-models"
        const val HALLS = "status-halls"
        const val ENTRANCES = "status-entrances"
        val SOURCES = listOf(CLOSED, RUNNING, ENDS)

        /** Each layer but the network is there three times, for a change of lines to fade: from the bottom up */
        const val LEAVING = "-leaving"
        const val ENTERING = "-entering"
        const val STAYING = ""
        val GROUPS = listOf(LEAVING, ENTERING, STAYING)
        const val FADE_MS = 350L

        /** The fade is stepped here, not by MapLibre's own transitions */
        val AT_ONCE = TransitionOptions(0, 0)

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

        /** For the mark of a station the train runs through, or of an end, or larger for the [focused] one, to show on a line drawn broad up close */
        fun ifPassed(passed: Float, end: Float, focused: Float? = null): Expression {
            val mark = Expression.switchCase(Expression.toBool(Expression.get("passed")), Expression.literal(passed), Expression.literal(end))
            return focused?.let { Expression.switchCase(Expression.toBool(Expression.get("focused")), Expression.literal(it), mark) } ?: mark
        }

        /** A station's surroundings, as much of them as iOS shows: some of the way to the next ones */
        fun around(place: TrackCoordinate): List<TrackCoordinate> {
            val latitude = 1_600 / 111_320.0
            val longitude = latitude / cos(Math.toRadians(place.latitude))
            return listOf(-1, 1).map { TrackCoordinate(place.latitude + it * latitude, place.longitude + it * longitude) }
        }

        fun byZoom(value: (Float) -> Expression): Expression = Expression.interpolate(
            Expression.linear(), Expression.zoom(), *WIDTHS.map { (zoom, _) -> Expression.stop(zoom, value(zoom)) }.toTypedArray(),
        )

        fun quad(corners: List<TrackCoordinate>): LatLngQuad {
            val (topLeft, topRight, bottomRight, bottomLeft) = corners.map { LatLng(it.latitude, it.longitude) }
            return LatLngQuad(topLeft, topRight, bottomRight, bottomLeft)
        }

        /** A picture on the ground, which fades in and out */
        fun raster(id: String) = RasterLayer(id, id)
            .withProperties(PropertyFactory.rasterOpacity(0f), PropertyFactory.rasterFadeDuration(0f))
            .apply { rasterOpacityTransition = TransitionOptions(300, 0) }

        /** MapLibre's tiles are 512 dp, the whole world at zoom 0 */
        fun metersPerDp(latitude: Double, zoom: Double) = 40_075_016.686 * cos(Math.toRadians(latitude)) / (512 * 2.0.pow(zoom))

        fun geometry(points: List<TrackCoordinate>) =
            points.joinToString(",", """{"type":"LineString","coordinates":[""", "]}") { "[${it.longitude},${it.latitude}]" }

        fun collection(features: List<String>) = features.joinToString(",", """{"type":"FeatureCollection","features":[""", "]}")
    }
}
