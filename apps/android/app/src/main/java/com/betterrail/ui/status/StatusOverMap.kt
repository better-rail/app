package com.betterrail.ui.status

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.rememberLifecycleOwner
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.scene.Scene
import androidx.navigation3.scene.SceneStrategy
import androidx.navigation3.scene.SceneStrategyScope
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.status.ServiceUpdate
import com.betterrail.data.status.lineToOpen
import com.betterrail.data.status.lines
import com.betterrail.data.status.loneStationId
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.map.LocalMapLayout
import com.betterrail.ui.map.MapInsets
import com.betterrail.ui.navigation.LineStatusKey
import com.betterrail.ui.navigation.LineTrainKey
import com.betterrail.ui.navigation.RouteStationsKey
import com.betterrail.ui.navigation.ServiceUpdateKey
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import kotlinx.coroutines.delay

private const val WARMUP_DELAY_MS = 450L

/** Marks a page of the service status */
internal fun statusOverMap(isUpdate: Boolean = false): Map<String, Any> = if (isUpdate) mapOf(PAGE to true, UPDATE to true) else mapOf(PAGE to true)

/** Marks a station's card, which is on the sheet too when it is opened from one of those pages */
internal fun stationOverMap(stationId: String): Map<String, Any> = mapOf(STATION to stationId)

/** Marks the card of a route's stations, which has the map to itself, with no page beneath it */
internal fun routeStationsOverMap(): Map<String, Any> = mapOf(PAGE to true, STATION to true, SWITCH to true)

private const val PAGE = "betterrail.statusOverMap"
private const val UPDATE = "betterrail.statusUpdate"
private const val STATION = "betterrail.statusStation"
private const val SWITCH = "betterrail.statusStationSwitch"

internal typealias StatusPageTransition = AnimatedContentTransitionScope<NavEntry<NavKey>>.(forward: Boolean) -> ContentTransform

/**
 * The list of lines, a line, a train, an announced change and a station as pages of one sheet over a map, as Google Maps has its places (iOS
 * ServiceStatusOverMap): all of them are the same scene to NavDisplay, so the sheet stays while the pages change on it.
 * The map itself lives behind NavDisplay ([PhoneStatusMap]) so it warms once and survives pushing Notifications.
 */
internal class StatusOverMapStrategy(private val sheet: StatusSheetState, private val transition: StatusPageTransition) : SceneStrategy<NavKey> {
    override fun SceneStrategyScope<NavKey>.calculateScene(entries: List<NavEntry<NavKey>>): Scene<NavKey>? {
        val entry = entries.lastOrNull() ?: return null
        // Behind a station's card the map keeps the lines of the page it was opened from
        val page = if (STATION in entry.metadata && PAGE !in entry.metadata) entries.getOrNull(entries.size - 2) else entry
        if (page == null || PAGE !in page.metadata) return null
        return StatusOverMapScene(entry, entries.dropLast(1), sheet, transition)
    }
}

private class StatusOverMapScene(
    private val entry: NavEntry<NavKey>,
    override val previousEntries: List<NavEntry<NavKey>>,
    private val sheet: StatusSheetState,
    private val transition: StatusPageTransition,
) : Scene<NavKey> {
    override val key: Any = PAGE
    override val entries = listOf(entry)
    override val content: @Composable () -> Unit = {
        StatusOverMap(
            sheet, entry.contentKey.toString(), isStation = STATION in entry.metadata, isUpdate = UPDATE in entry.metadata,
            hasSwitch = SWITCH in entry.metadata, depth = previousEntries.size,
        ) {
            AnimatedContent(
                targetState = entry to previousEntries.size,
                contentKey = { it.first.contentKey },
                transitionSpec = {
                    @Suppress("UNCHECKED_CAST")
                    transition(this as AnimatedContentTransitionScope<NavEntry<NavKey>>, targetState.second >= initialState.second)
                },
                label = "Status page",
            ) { (shown, _) ->
                Box(Modifier.fillMaxSize().padding(top = if (STATION in shown.metadata) 0.dp else StatusSheetHandleRoom)) { shown.Content() }
            }
        }
    }

    override fun equals(other: Any?) = other is StatusOverMapScene && entry == other.entry && previousEntries == other.previousEntries
    override fun hashCode() = entry.hashCode() * 31 + previousEntries.hashCode()
}

/**
 * The sheet lowers for a station or an announced change, which it would hide on the map, and returns to its old height on the
 * page that was opened from, however many were opened from it meanwhile, unless a map tap chose a line. Any other page leaves
 * the sheet as the rider has it (iOS StatusSheetHeights), but for the strip it may have been drawn down to, which is too little to read one in.
 */
internal class StatusSheetState(private var before: List<Before> = emptyList()) {
    /** How the sheet was when a station or an announced change opened on [depth] others. */
    internal data class Before(val depth: Int, val expanded: Boolean, val isStation: Boolean)

    /** Whether the sheet is out of the map's way, which then has the room */
    var isStrip by mutableStateOf(false)

    /** Unknown once the app was restored: the page is then the one that was open */
    private var page: String? = null

    /** Where the sheet, now at [stop], has to go as [page] shows, on [depth] others; null when it is to stay. */
    fun show(page: String, depth: Int, isStation: Boolean, isUpdate: Boolean, stop: SheetStop): SheetStop? {
        val isOther = this.page != null && this.page != page
        this.page = page
        return raised(depth, isStation, isUpdate, expanded = stop == SheetStop.Full)?.let { if (it) SheetStop.Full else SheetStop.Half }
            ?: SheetStop.Half.takeIf { isOther && stop == SheetStop.Strip }
    }

    /** Whether the sheet has to be all the way up (true) or half (false); null where neither is called for. */
    private fun raised(depth: Int, isStation: Boolean, isUpdate: Boolean, expanded: Boolean): Boolean? {
        val left = before.filter { it.depth > depth }
        before = before - left.toSet()
        if (isStation || isUpdate) {
            // Not when it is come back to, takes another's place or the phone rotated: the sheet is then as the rider has it
            if (before.none { it.depth == depth }) {
                before = before + Before(depth, expanded, isStation)
                return if (expanded) false else null
            }
        } else {
            before = before.filter { it.depth < depth }
        }
        // A station's card is drawn up to be read, and comes down again with it
        return left.firstOrNull { it.depth == depth + 1 }?.let { if (it.expanded) true else if (it.isStation) false else null }
    }

    fun lineSelectedOnMap() {
        before = emptyList()
    }

    companion object {
        // In words, so that a state saved by another version of the app, in numbers or with fewer of them, is only ignored
        val saver = Saver<StatusSheetState, Any>(
            save = { state -> ArrayList(state.before.map { "${it.depth}:${it.expanded}:${it.isStation}" }) },
            restore = { saved ->
                val entries = (saved as? List<*>).orEmpty().filterIsInstance<String>().map { it.split(":") }
                StatusSheetState(
                    entries.filter { it.size == 3 }.map { (depth, expanded, station) -> Before(depth.toInt(), expanded.toBoolean(), station.toBoolean()) },
                )
            },
        )
    }
}

@Composable
private fun StatusOverMap(
    state: StatusSheetState, key: String, isStation: Boolean, isUpdate: Boolean, hasSwitch: Boolean, depth: Int, page: @Composable () -> Unit,
) {
    StatusSheetOverMap(
        // A station's photo and bar cover the sheet's own
        handle = !isStation,
        foot = statusSheetFoot(hasSwitch),
        onSheet = { sheet ->
            LaunchedEffect(key, depth) { state.show(key, depth, isStation, isUpdate, sheet.stop)?.let { sheet.go(it) } }
            LaunchedEffect(sheet) { snapshotFlow { sheet.stop == SheetStop.Strip }.collect { state.isStrip = it } }
        },
        page = page,
    )
}

/**
 * Phone-only host for the status map behind NavDisplay: warms once behind the planner after launch settles, stays alive
 * while Notifications is pushed over Service Status, and stops MapLibre whenever it is completely hidden.
 */
@Composable
internal fun PhoneStatusMap(
    sheet: StatusSheetState,
    key: NavKey?,
    stationId: String?,
    interactive: Boolean,
    warm: Boolean,
    onOpenLine: (String) -> Unit,
    modifier: Modifier = Modifier,
    viewModel: ServiceStatusViewModel = hiltViewModel(),
) {
    val isShown = key != null
    var mounted by remember { mutableStateOf(isShown) }
    LaunchedEffect(isShown, warm) {
        if (isShown) {
            mounted = true
        } else if (!mounted && warm) {
            delay(WARMUP_DELAY_MS)
            mounted = true
        }
    }
    if (!mounted) return

    // Keep the last destination while fading out on pop back to the planner
    var activeKey by remember { mutableStateOf(key) }
    var activeStationId by remember { mutableStateOf(stationId) }
    if (isShown) {
        activeKey = key
        activeStationId = stationId
    }
    val isDark = BetterRailTheme.colors.isDark
    val language = currentLanguage()
    var warmedLook by remember { mutableStateOf<Pair<Boolean, AppLanguage>?>(null) }
    val needsWarm = warmedLook != (isDark to language)
    // Tiny non-zero alpha during warmup lets TextureView initialize behind the opaque planner without bleeding through
    val targetAlpha = when {
        isShown -> 1f
        needsWarm && warm -> 0.01f
        else -> 0f
    }
    val alpha by animateFloatAsState(
        targetValue = targetAlpha,
        animationSpec = if (isShown || targetAlpha == 0.01f) snap() else tween(200),
        label = "Status map visibility",
    )
    val running = isShown || alpha > 0f || (needsWarm && warm)
    val lifecycleOwner = rememberLifecycleOwner(maxLifecycle = if (running) Lifecycle.State.RESUMED else Lifecycle.State.CREATED)
    val density = LocalDensity.current
    val windowHeight = LocalWindowInfo.current.containerSize.height
    val foot = statusSheetFoot(hasSwitch = activeKey is RouteStationsKey)
    val covered = statusSheetCover(if (sheet.isStrip) SheetStop.Strip else SheetStop.Half, windowHeight, foot)
    val insets = with(density) { MapInsets(top = WindowInsets.statusBars.getTop(density), bottom = covered + 20.dp.roundToPx()) }
    val lineId = (activeKey as? LineStatusKey)?.lineId ?: (activeKey as? LineTrainKey)?.lineId
    val trainNumber = (activeKey as? LineTrainKey)?.trainNumber
    // Out of sight it lets go of the update, which would otherwise keep the status polled behind the planner
    val updateId = (activeKey as? ServiceUpdateKey)?.updateId.takeIf { running }
    val map = rememberStatusMap(lineId, trainNumber, updateId, activeStationId, onOpenLine, viewModel)
    val mapBackdrop = if (isDark) Color(0xFF1C1C1E) else Color(0xFFE9E7E2)

    CompositionLocalProvider(LocalLifecycleOwner provides lifecycleOwner) {
        Box(modifier.fillMaxSize().graphicsLayer { this.alpha = alpha }.background(mapBackdrop)) {
            ServiceStatusMap(
                lineIds = map.lineIds,
                trainNumber = trainNumber,
                update = map.update,
                stationId = map.stationId,
                viewModel = viewModel,
                insets = insets,
                onTap = map.onTap,
                interactive = interactive,
                shown = isShown,
                onIdle = { warmedLook = isDark to language },
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

/** The lines a page's map has in front, the announced change it shows on them or the station it is on, and what a tap on it does */
private class StatusMapState(val lineIds: List<String>, val update: ServiceUpdate?, val stationId: String?, val onTap: (List<String>) -> Unit)

@Composable
private fun rememberStatusMap(
    lineId: String?, trainNumber: Int?, updateId: String?, stationId: String?, onOpenLine: (String) -> Unit, viewModel: ServiceStatusViewModel,
): StatusMapState {
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    val userLineIds by viewModel.userLineIds.collectAsStateWithLifecycle()
    val updates = remember(viewModel, updateId) { viewModel.updateOnMap(updateId) }
    // From one straight to the next: the last stays in the state until the next is found
    val found = updates.collectAsStateWithLifecycle(initialValue = null).value?.takeIf { updateId != null }
    // As it last was: one that is over or taken down stays while its page does
    LaunchedEffect(found) { if (found != null) viewModel.lastUpdate = found }
    val open = found ?: viewModel.lastUpdate?.takeIf { it.id == updateId }
    val update = open?.takeIf { it.lines(rail).isNotEmpty() }
    val shown = remember(rail, lineId, userLineIds, update) {
        lineId?.let { listOf(rail.lineInForce(it)?.id ?: it) } ?: update?.lines(rail)?.map { it.id } ?: userLineIds
    }
    val haptics = rememberHaptics()
    val select = { there: List<String> ->
        // The rider's own lines before the others. A train's line is not open: its page is. Nor is one under a station's card.
        val open = if (lineId != null && trainNumber == null && stationId == null) shown.singleOrNull() else null
        lineToOpen(there, open, userLineIds + rail.ids)?.let {
            haptics.perform(HapticFeedbackType.ContextClick)
            Analytics.track("service_status_line_pressed", mapOf("lineId" to it, "source" to "map"))
            onOpenLine(it)
        }
        Unit
    }
    return StatusMapState(shown, update, stationId ?: open?.loneStationId(rail), select)
}

/**
 * The map beside the card of the map layout, while the card has the page of [key]: the list of lines, a line, a train
 * or an announced change, or over it a station's.
 */
@Composable
internal fun StatusMapBesideCard(
    key: NavKey, stationId: String?, insets: MapInsets, onOpenLine: (String) -> Unit, viewModel: ServiceStatusViewModel = hiltViewModel(),
) {
    val lineId = (key as? LineStatusKey)?.lineId ?: (key as? LineTrainKey)?.lineId
    val trainNumber = (key as? LineTrainKey)?.trainNumber
    val map = rememberStatusMap(lineId, trainNumber, (key as? ServiceUpdateKey)?.updateId, stationId, onOpenLine, viewModel)
    ServiceStatusMap(map.lineIds, trainNumber, map.update, map.stationId, viewModel, insets, map.onTap, Modifier.fillMaxSize(), fadesIn = true)
}

/** A map beside or behind the page shows its line, which then needs no map of its own */
@Composable
@ReadOnlyComposable
internal fun isLineOnMap(): Boolean = LocalStatusSheet.current != null || LocalMapLayout.current != null
