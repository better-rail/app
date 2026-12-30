package com.betterrail.ui.status

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BottomSheetScaffold
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetScaffoldState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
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
import com.betterrail.ui.map.MapCredit
import com.betterrail.ui.map.MapInsets
import com.betterrail.ui.navigation.LineStatusKey
import com.betterrail.ui.navigation.LineTrainKey
import com.betterrail.ui.navigation.ServiceUpdateKey
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import kotlinx.coroutines.delay

/** The page is on the sheet over the status map, which shows its line: it needs no map or window insets of its own */
internal val LocalStatusOverMap = staticCompositionLocalOf { false }

private const val STATUS_SHEET_PEEK_FRACTION = 0.52f
private const val WARMUP_DELAY_MS = 450L

/** Marks a page of the service status, with the line it is about, and the train on it, or the announced change */
internal fun statusOverMap(lineId: String? = null, trainNumber: Int? = null, updateId: String? = null): Map<String, Any> =
    listOfNotNull(PAGE to true, lineId?.let { LINE to it }, trainNumber?.let { TRAIN to it }, updateId?.let { UPDATE to it }).toMap()

/** Marks a station's card, which is on the sheet too when it is opened from one of those pages */
internal fun stationOverMap(stationId: String): Map<String, Any> = mapOf(STATION to stationId)

/** What a page on the sheet leaves free at its top for the drag handle; a station's photo runs under it */
internal val StatusSheetHandleRoom = 14.dp

private const val PAGE = "betterrail.statusOverMap"
private const val LINE = "betterrail.statusLine"
private const val TRAIN = "betterrail.statusTrain"
private const val UPDATE = "betterrail.statusUpdate"
private const val STATION = "betterrail.statusStation"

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
        val page = (if (STATION in entry.metadata) entries.getOrNull(entries.size - 2) else entry)?.takeIf { PAGE in it.metadata } ?: return null
        return StatusOverMapScene(entry, page, entries.dropLast(1), sheet, transition)
    }
}

private class StatusOverMapScene(
    private val entry: NavEntry<NavKey>,
    private val page: NavEntry<NavKey>,
    override val previousEntries: List<NavEntry<NavKey>>,
    private val sheet: StatusSheetState,
    private val transition: StatusPageTransition,
) : Scene<NavKey> {
    override val key: Any = PAGE
    override val entries = listOf(entry)
    override val content: @Composable () -> Unit = {
        StatusOverMap(
            sheet, page.metadata[LINE] as? String, page.metadata[TRAIN] as? Int, entry.metadata[STATION] as? String,
            entry.metadata[UPDATE] as? String, depth = previousEntries.size,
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

/** The sheet lowers for a station or an announced change and returns to its old height on Back, unless a map tap chose a line. */
internal class StatusSheetState(
    private var beforeStation: Triple<String?, Int?, Boolean>? = null,
    /** How many pages were under the change's, and whether the sheet was drawn up over them */
    private var beforeUpdate: Pair<Int, Boolean>? = null,
) {
    fun openStation(lineId: String?, trainNumber: Int?, expanded: Boolean): Boolean {
        // Replacing a station or rotating the phone keeps the original height.
        if (beforeStation != null) return false
        beforeStation = Triple(lineId, trainNumber, expanded)
        return expanded
    }

    fun lineSelectedOnMap() {
        beforeStation = null
        beforeUpdate = null
    }

    /** Whether the sheet has to come down for the map to show the change whose page opened on [depth] others. */
    fun openUpdate(depth: Int, expanded: Boolean): Boolean {
        // Back from a line opened from it, or the phone rotated
        if (beforeUpdate != null) return false
        beforeUpdate = depth to expanded
        return expanded
    }

    /** Whether the sheet goes back up, on a page with [depth] others under it: not on one opened from the change's. */
    fun closeUpdate(depth: Int): Boolean {
        val before = beforeUpdate?.takeIf { depth < it.first } ?: return false
        beforeUpdate = null
        return before.second
    }

    fun closeStation(lineId: String?, trainNumber: Int?): Boolean? {
        val before = beforeStation ?: return null
        beforeStation = null
        return before.third.takeIf { before.first == lineId && before.second == trainNumber }
    }

    companion object {
        val saver = Saver<StatusSheetState, Pair<Triple<String?, Int?, Boolean>?, Pair<Int, Boolean>?>>(
            save = { it.beforeStation to it.beforeUpdate },
            restore = { StatusSheetState(it.first, it.second) },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun StatusOverMap(
    state: StatusSheetState, lineId: String?, trainNumber: Int?, stationId: String?, updateId: String?, depth: Int, page: @Composable () -> Unit,
) {
    val scaffold = rememberBottomSheetScaffoldState()
    LaunchedEffect(stationId, updateId, depth) {
        val sheet = scaffold.bottomSheetState
        val expanded = sheet.targetValue == SheetValue.Expanded
        // Opened from a station's card, a change leaves that waiting under it
        if (updateId != null) {
            if (state.openUpdate(depth, expanded)) sheet.partialExpand()
            return@LaunchedEffect
        }
        val goesUp = state.closeUpdate(depth)
        if (stationId != null) {
            if (state.openStation(lineId, trainNumber, expanded)) sheet.partialExpand() else if (goesUp) sheet.expand()
        } else {
            val before = state.closeStation(lineId, trainNumber)
            if (goesUp || before == true) sheet.expand() else if (before == false) sheet.partialExpand()
        }
    }
    val density = LocalDensity.current
    val statusBar = WindowInsets.statusBars.getTop(density)
    val scheme = MaterialTheme.colorScheme
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val peek = maxHeight * STATUS_SHEET_PEEK_FRACTION
        // Drawn up, the sheet stops under the status bar
        val sheetHeight = maxHeight - with(density) { statusBar.toDp() } - 8.dp
        BottomSheetScaffold(
            scaffoldState = scaffold,
            sheetPeekHeight = peek,
            sheetMaxWidth = maxWidth,
            sheetShape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
            sheetContainerColor = scheme.surface,
            sheetTonalElevation = 0.dp,
            sheetShadowElevation = 6.dp,
            containerColor = Color.Transparent,
            sheetDragHandle = {
                Box(Modifier.padding(top = 10.dp).size(width = 32.dp, height = 4.dp).background(scheme.outlineVariant, CircleShape))
            },
            sheetContent = {
                // Up under the handle, which the pages leave room for
                Box(Modifier.fillMaxWidth().height(sheetHeight - StatusSheetHandleRoom).wrapContentHeight(Alignment.Bottom, unbounded = true).height(sheetHeight)) {
                    CompositionLocalProvider(LocalStatusOverMap provides true, content = page)
                }
            },
        ) {
            Box(Modifier.fillMaxSize()) {
                MapCredit(Modifier.align(Alignment.BottomStart).padding(start = 8.dp, bottom = peek + 8.dp))
            }
        }
    }
}

/**
 * Phone-only host for the status map behind NavDisplay: warms once behind the planner after launch settles, stays alive
 * while Notifications is pushed over Service Status, and stops MapLibre whenever it is completely hidden.
 */
@Composable
internal fun PhoneStatusMap(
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
    val insets = with(density) {
        MapInsets(
            top = WindowInsets.statusBars.getTop(density),
            bottom = (windowHeight * STATUS_SHEET_PEEK_FRACTION).toInt() + 20.dp.roundToPx(),
        )
    }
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
    var last by remember { mutableStateOf<ServiceUpdate?>(null) }
    LaunchedEffect(found) { if (found != null) last = found }
    val open = found ?: last?.takeIf { it.id == updateId }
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
internal fun isLineOnMap(): Boolean = LocalStatusOverMap.current || LocalMapLayout.current != null
