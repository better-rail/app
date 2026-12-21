package com.betterrail.ui.navigation

import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.compose.animation.EnterExitState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.rememberLifecycleOwner
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.scene.Scene
import androidx.navigation3.scene.SceneStrategy
import androidx.navigation3.ui.LocalNavAnimatedContentScope
import androidx.navigation3.ui.NavDisplay
import com.betterrail.ui.backDirection
import com.betterrail.ui.components.LocalPinnedHeaderState
import com.betterrail.ui.components.PinnedHeaderState
import com.betterrail.ui.components.PinnedRouteHeaderOverlay
import com.betterrail.ui.popScreen
import com.betterrail.ui.pushScreen

private const val ROUTE_PANE = "betterrail.routePane"
internal val plannerMetadata = mapOf(ROUTE_PANE to "planner")
internal val listMetadata = mapOf(ROUTE_PANE to "list")
internal val detailsMetadata = mapOf(ROUTE_PANE to "details")

internal val LocalPlannerPush = compositionLocalOf { false }

private val plannerPush = NavDisplay.transitionSpec { pushScreen(SlideDirection.Start, duration = 300) }

internal fun routeSceneStrategy(fromPlanner: Boolean = false) = SceneStrategy<NavKey> { stack ->
    val count = if (stack.last().metadata[ROUTE_PANE] == "details") 2 else 1
    val listIndex = stack.size - count
    val list = stack.getOrNull(listIndex)
    if (list?.metadata?.get(ROUTE_PANE) == "list") {
        val opening = fromPlanner && count == 1 &&
            stack.getOrNull(listIndex - 1)?.metadata?.get(ROUTE_PANE) == "planner"
        RouteScene(stack.takeLast(count), stack.dropLast(1), onBack, opening)
    } else null
}

/**
 * Keep the list in one composition while details is open. Rebuilding the visible route cards
 * on the first frame of a predictive back gesture otherwise stalls the slide. Both displays
 * use the same back stack, including when a link opens a second search above this one.
 */
private data class RouteScene(
    val routes: List<NavEntry<NavKey>>,
    override val previousEntries: List<NavEntry<NavKey>>,
    val onBack: () -> Unit,
    val fromPlanner: Boolean,
) : Scene<NavKey> {
    override val key = routes.first().contentKey
    override val entries = routes
    override val metadata = if (fromPlanner) routes.last().metadata + plannerPush else routes.last().metadata
    override val content: @Composable () -> Unit = {
        val pinned = remember { PinnedHeaderState() }
        // NavDisplay drives both panes. Only defer work during the initial forward slide,
        // never when a back gesture reveals an already open list.
        val entering = fromPlanner && LocalNavAnimatedContentScope.current.transition.currentState == EnterExitState.PreEnter
        CompositionLocalProvider(LocalPinnedHeaderState provides pinned, LocalPlannerPush provides entering) {
            Box(Modifier.fillMaxSize()) {
                // The back stack changes on release, before the outgoing pane finishes sliding.
                // Resume list updates only once Navigation disposes the last details pane.
                val mountedDetails = remember { mutableIntStateOf(0) }
                RouteListPane(routes.first(), covered = routes.size == 2 || mountedDetails.intValue > 0)

                // The details navigator doesn't participate in the planner push.
                if (entering) return@Box

                // The base pane is transparent. The list below it stays in place, while NavDisplay
                // handles gesture progress, cancellation and completion for the details pane.
                val panes = remember(routes) {
                    routes.mapIndexed { index, entry ->
                        NavEntry(navEntry = entry) {
                            if (index == 0) {
                                Box(Modifier.fillMaxSize())
                            } else {
                                DisposableEffect(Unit) {
                                    mountedDetails.intValue++
                                    onDispose { mountedDetails.intValue-- }
                                }
                                // A tap on empty space must not reach a route underneath.
                                Box(Modifier.fillMaxSize().pointerInput(Unit) {}) { entry.Content() }
                            }
                        }
                    }
                }
                NavDisplay(
                    entries = panes,
                    onBack = onBack,
                    transitionSpec = { pushScreen(SlideDirection.Start) },
                    popTransitionSpec = { popScreen(SlideDirection.End, predictive = false) },
                    // NavDisplay plays only the remaining fraction after a swipe.
                    predictivePopTransitionSpec = { edge ->
                        popScreen(backDirection(edge), predictive = true, duration = 280)
                    },
                )
                PinnedRouteHeaderOverlay(pinned)
            }
        }
    }
}

@Composable
private fun RouteListPane(entry: NavEntry<NavKey>, covered: Boolean) {
    // Pause polling and hide the list from accessibility while details covers it.
    val owner = rememberLifecycleOwner(maxLifecycle = if (covered) Lifecycle.State.CREATED else Lifecycle.State.RESUMED)
    CompositionLocalProvider(LocalLifecycleOwner provides owner) {
        Box(if (covered) Modifier.clearAndSetSemantics {} else Modifier) { entry.Content() }
    }
}
