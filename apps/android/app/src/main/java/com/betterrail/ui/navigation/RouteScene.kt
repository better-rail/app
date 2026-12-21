package com.betterrail.ui.navigation

import androidx.activity.BackEventCompat
import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.LayoutDirection
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.rememberLifecycleOwner
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.scene.Scene
import androidx.navigation3.scene.SceneStrategy
import com.betterrail.ui.backEasing
import com.betterrail.ui.backScrim
import com.betterrail.ui.components.LocalPinnedHeaderState
import com.betterrail.ui.components.PinnedHeaderState
import com.betterrail.ui.components.PinnedRouteHeaderOverlay
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

private const val ROUTE_PANE = "betterrail.routePane"
internal val plannerMetadata = mapOf(ROUTE_PANE to "planner")
internal val listMetadata = mapOf(ROUTE_PANE to "list")
internal val detailsMetadata = mapOf(ROUTE_PANE to "details")

internal fun routeSceneStrategy(preparing: Boolean = false) = SceneStrategy<NavKey> { stack ->
    val top = stack.last()
    val details = top.takeIf { it.metadata[ROUTE_PANE] == "details" }
    val index = stack.lastIndex - if (details == null) 0 else 1
    val list = stack.getOrNull(index)?.takeIf { it.metadata[ROUTE_PANE] == "list" }
    val planner = if (top.metadata[ROUTE_PANE] == "planner") top else
        stack.getOrNull(index - 1)?.takeIf { list != null && it.metadata[ROUTE_PANE] == "planner" }
    if (planner == null && list == null) return@SceneStrategy null
    RouteScene(
        planner, list, details, preparing,
        previousEntries = if (preparing) emptyList() else stack.dropLast(1),
        onBack = onBack,
    )
}

/**
 * The planner, its list and the selected train share one Navigation scene. A prepared list
 * stays in exactly the same composition when opened, including its measured, clickable rows.
 * A second search (e.g. a link above an open list) starts a separate scene.
 */
private data class RouteScene(
    val planner: NavEntry<NavKey>?,
    val list: NavEntry<NavKey>?,
    val details: NavEntry<NavKey>?,
    val preparing: Boolean,
    override val previousEntries: List<NavEntry<NavKey>>,
    val onBack: () -> Unit,
) : Scene<NavKey> {
    override val key = (planner ?: requireNotNull(list)).contentKey
    override val entries = listOfNotNull(planner, list, details)
    override val metadata = if (preparing) plannerMetadata else entries.last().metadata
    override val content: @Composable () -> Unit = {
        val pinned = remember { PinnedHeaderState() }
        val showingList = list != null && !preparing
        val end = if (LocalLayoutDirection.current == LayoutDirection.Rtl) -1f else 1f
        val results = remember(end) { Slide(showingList, end) }
        val trip = remember(end) { Slide(details != null, end) }
        CompositionLocalProvider(LocalPinnedHeaderState provides pinned) {
            Box(Modifier.fillMaxSize().clipToBounds()) {
                if (planner != null) {
                    Pane(planner, covered = showingList || results.mounted, Modifier.graphicsLayer {
                        translationX = -results.direction * size.width * (1f - results.offset.value) / 10f
                    })
                }
                results.Layer(
                    list, visible = showingList, covered = details != null || trip.mounted,
                    duration = 300, onBack = onBack.takeIf { planner != null },
                )
                trip.Layer(details, visible = details != null, covered = false, duration = 240, onBack = onBack)
                PinnedRouteHeaderOverlay(pinned) { trip.offset.value > 0f && trip.offset.value < 1f }
            }
        }
    }
}

/** Progress is read only by draw and layer callbacks. Starting a gesture doesn't compose,
 * measure or move navigation entries, and cancelling leaves the back stack untouched. */
private class Slide(visible: Boolean, private val end: Float) {
    val offset = Animatable(if (visible) 0f else 1f)
    var direction by mutableFloatStateOf(end)
        private set
    // Keep an entry alive during button back, which pops before the slide starts.
    private var outgoing by mutableStateOf<NavEntry<NavKey>?>(null)
    val mounted get() = outgoing != null

    @Composable
    fun Layer(
        entry: NavEntry<NavKey>?,
        visible: Boolean,
        covered: Boolean,
        duration: Int,
        onBack: (() -> Unit)?,
    ) {
        val pane = entry ?: outgoing
        if (visible) SideEffect { outgoing = entry }
        LaunchedEffect(visible) {
            if (visible) {
                if (offset.value != 0f) offset.animateTo(0f, tween(duration))
            } else {
                if (offset.value != 1f) offset.animateTo(1f, tween(210))
                direction = end
                outgoing = null
            }
        }
        if (pane == null) return

        val scope = rememberCoroutineScope()
        val active by rememberUpdatedState(entry?.contentKey.takeIf { visible && !covered && onBack != null })
        PredictiveBackHandler(enabled = active != null) { events ->
            try {
                events.collect { event ->
                    direction = if (event.swipeEdge == BackEventCompat.EDGE_RIGHT) -1f else 1f
                    offset.snapTo(backEasing.transform(event.progress))
                }
                // Keep the list paused until release settles. Reuse the slide's easing so the
                // first frame after release continues at roughly the speed of the swipe.
                if (offset.value > 0f) {
                    val remaining = ((1f - offset.value) * 280).toInt()
                    offset.animateTo(1f, tween(remaining, easing = backEasing))
                }
                if (active == pane.contentKey) onBack?.invoke()
            } catch (cancelled: CancellationException) {
                scope.launch {
                    offset.animateTo(0f, tween(160))
                    direction = end
                }
                throw cancelled
            }
        }
        Canvas(Modifier.fillMaxSize()) { drawRect(backScrim, alpha = 1f - offset.value) }
        Pane(pane, covered || !visible, Modifier.graphicsLayer {
            translationX = direction * size.width * offset.value
        })
    }
}

@Composable
private fun Pane(entry: NavEntry<NavKey>, covered: Boolean, modifier: Modifier) {
    val owner = rememberLifecycleOwner(maxLifecycle = if (covered) Lifecycle.State.CREATED else Lifecycle.State.RESUMED)
    val input = if (covered) Modifier.clearAndSetSemantics {}
        .focusProperties { onEnter = { cancelFocusChange() } }.focusGroup() else Modifier
    CompositionLocalProvider(LocalLifecycleOwner provides owner) {
        Box(modifier.fillMaxSize().then(input).pointerInput(Unit) {}) {
            entry.Content()
            if (covered) Box(Modifier.fillMaxSize().pointerInput(Unit) {})
        }
    }
}
