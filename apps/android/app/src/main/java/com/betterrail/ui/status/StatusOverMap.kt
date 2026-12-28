package com.betterrail.ui.status

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.ContentTransform
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BottomSheetScaffold
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.rememberBottomSheetScaffoldState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.scene.Scene
import androidx.navigation3.scene.SceneStrategy
import androidx.navigation3.scene.SceneStrategyScope
import com.betterrail.data.status.lineToOpen
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.map.LocalMapLayout
import com.betterrail.ui.map.MapCredit
import com.betterrail.ui.map.MapInsets
import com.betterrail.ui.navigation.LineStatusKey
import com.betterrail.ui.navigation.LineTrainKey
import com.betterrail.ui.rememberHaptics

/** The page is on the sheet over the status map, which shows its line: it needs no map or window insets of its own */
internal val LocalStatusOverMap = staticCompositionLocalOf { false }

/** Marks a page of the service status, with the line it is about, and the train on it */
internal fun statusOverMap(lineId: String? = null, trainNumber: Int? = null): Map<String, Any> =
    listOfNotNull(PAGE to true, lineId?.let { LINE to it }, trainNumber?.let { TRAIN to it }).toMap()

private const val PAGE = "betterrail.statusOverMap"
private const val LINE = "betterrail.statusLine"
private const val TRAIN = "betterrail.statusTrain"

internal typealias StatusPageTransition = AnimatedContentTransitionScope<NavEntry<NavKey>>.(forward: Boolean) -> ContentTransform

/**
 * The list of lines, a line and a train as pages of one sheet over a map, as Google Maps has its places (iOS
 * ServiceStatusOverMap): all of them are the same scene to NavDisplay, so the map stays while the pages change on the
 * sheet, and goes to the line of the page that is open.
 */
internal class StatusOverMapStrategy(private val onOpenLine: (String) -> Unit, private val transition: StatusPageTransition) : SceneStrategy<NavKey> {
    override fun SceneStrategyScope<NavKey>.calculateScene(entries: List<NavEntry<NavKey>>): Scene<NavKey>? {
        val entry = entries.lastOrNull()?.takeIf { PAGE in it.metadata } ?: return null
        return StatusOverMapScene(entry, entries.dropLast(1), onOpenLine, transition)
    }
}

private class StatusOverMapScene(
    private val entry: NavEntry<NavKey>,
    override val previousEntries: List<NavEntry<NavKey>>,
    private val onOpenLine: (String) -> Unit,
    private val transition: StatusPageTransition,
) : Scene<NavKey> {
    override val key: Any = PAGE
    override val entries = listOf(entry)
    override val content: @Composable () -> Unit = {
        StatusOverMap(entry.metadata[LINE] as? String, entry.metadata[TRAIN] as? Int, onOpenLine) {
            AnimatedContent(
                targetState = entry to previousEntries.size,
                contentKey = { it.first.contentKey },
                transitionSpec = {
                    @Suppress("UNCHECKED_CAST")
                    transition(this as AnimatedContentTransitionScope<NavEntry<NavKey>>, targetState.second >= initialState.second)
                },
                label = "Status page",
            ) { (page, _) -> page.Content() }
        }
    }

    override fun equals(other: Any?) = other is StatusOverMapScene && entry == other.entry && previousEntries == other.previousEntries
    override fun hashCode() = entry.hashCode() * 31 + previousEntries.hashCode()
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun StatusOverMap(lineId: String?, trainNumber: Int?, onOpenLine: (String) -> Unit, viewModel: ServiceStatusViewModel = hiltViewModel(), page: @Composable () -> Unit) {
    val map = rememberStatusMap(lineId, trainNumber, onOpenLine, viewModel)
    val density = LocalDensity.current
    val statusBar = WindowInsets.statusBars.getTop(density)
    val scheme = MaterialTheme.colorScheme
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val peek = maxHeight * 0.52f
        // Drawn up, the sheet stops under the status bar
        val sheetHeight = maxHeight - with(density) { statusBar.toDp() } - 8.dp
        BottomSheetScaffold(
            scaffoldState = rememberBottomSheetScaffoldState(),
            sheetPeekHeight = peek,
            sheetMaxWidth = maxWidth,
            sheetShape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
            sheetContainerColor = scheme.surface,
            sheetTonalElevation = 0.dp,
            sheetShadowElevation = 6.dp,
            sheetDragHandle = {
                Box(Modifier.padding(top = 10.dp).size(width = 32.dp, height = 4.dp).background(scheme.outlineVariant, CircleShape))
            },
            sheetContent = {
                Box(Modifier.fillMaxWidth().height(sheetHeight - 14.dp)) {
                    CompositionLocalProvider(LocalStatusOverMap provides true, content = page)
                }
            },
        ) {
            Box(Modifier.fillMaxSize()) {
                ServiceStatusMap(
                    lineIds = map.lineIds,
                    trainNumber = trainNumber,
                    viewModel = viewModel,
                    insets = with(density) { MapInsets(top = statusBar, bottom = (peek + 20.dp).roundToPx()) },
                    onTap = map.onTap,
                    modifier = Modifier.fillMaxSize(),
                )
                MapCredit(Modifier.align(Alignment.BottomStart).padding(start = 8.dp, bottom = peek + 8.dp))
            }
        }
    }
}

/** The lines a page's map has in front, and what a tap on it does */
private class StatusMapState(val lineIds: List<String>, val onTap: (List<String>) -> Unit)

@Composable
private fun rememberStatusMap(lineId: String?, trainNumber: Int?, onOpenLine: (String) -> Unit, viewModel: ServiceStatusViewModel): StatusMapState {
    val rail by viewModel.rail.collectAsStateWithLifecycle()
    val userLineIds by viewModel.userLineIds.collectAsStateWithLifecycle()
    val shown = remember(rail, lineId, userLineIds) { lineId?.let { listOf(rail.lineInForce(it)?.id ?: it) } ?: userLineIds }
    val haptics = rememberHaptics()
    val select = { there: List<String> ->
        // The rider's own lines before the others. A train's line is not open: its page is.
        val open = if (lineId != null && trainNumber == null) shown.singleOrNull() else null
        lineToOpen(there, open, userLineIds + rail.ids)?.let {
            haptics.perform(HapticFeedbackType.ContextClick)
            Analytics.track("service_status_line_pressed", mapOf("lineId" to it, "source" to "map"))
            onOpenLine(it)
        }
        Unit
    }
    return StatusMapState(shown, select)
}

/** The map beside the card of the map layout, while the card has the page of [key]: the list of lines, a line or a train. */
@Composable
internal fun StatusMapBesideCard(key: NavKey, insets: MapInsets, onOpenLine: (String) -> Unit, viewModel: ServiceStatusViewModel = hiltViewModel()) {
    val lineId = (key as? LineStatusKey)?.lineId ?: (key as? LineTrainKey)?.lineId
    val trainNumber = (key as? LineTrainKey)?.trainNumber
    val map = rememberStatusMap(lineId, trainNumber, onOpenLine, viewModel)
    ServiceStatusMap(map.lineIds, trainNumber, viewModel, insets, map.onTap, Modifier.fillMaxSize(), fadesIn = true)
}

/** A map beside or behind the page shows its line, which then needs no map of its own */
@Composable
@ReadOnlyComposable
internal fun isLineOnMap(): Boolean = LocalStatusOverMap.current || LocalMapLayout.current != null
