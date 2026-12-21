package com.betterrail.ui.navigation

import androidx.compose.animation.EnterExitState
import androidx.compose.animation.core.animateFloat
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.zIndex
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.rememberLifecycleOwner
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.ui.LocalNavAnimatedContentScope
import com.betterrail.ui.screenFadeIn
import com.betterrail.ui.screenFadeOut

internal val listMetadata = mapOf("betterrail.routePane" to "list")

/**
 * NavDisplay places and animates the destination. The planner's list stays measured in one
 * composition so the same cards receive input throughout the slide. Moving the LazyColumn
 * between scenes would recompose every row on the first frame of predictive back.
 */
internal class RouteListPlacement {
    private var plannerVisible by mutableStateOf(false)
    private val mounted = mutableStateListOf<Destination>()

    // Keep outgoing and incoming lists independent when swapping stations.
    internal class Destination(val entry: NavEntry<NavKey>) {
        var position by mutableStateOf<Offset?>(null)
        var alpha by mutableStateOf<State<Float>?>(null)
    }

    val pinHeader get() = !plannerVisible && mounted.size == 1

    @Composable
    fun Planner() {
        DisposableEffect(Unit) {
            plannerVisible = true
            onDispose { plannerVisible = false }
        }
    }

    /** The preloaded entry has saved state and a ViewModel, but is never a back destination. */
    fun displayEntries(
        entries: List<NavEntry<NavKey>>,
        list: Destination?,
        preloading: Boolean,
    ): List<NavEntry<NavKey>> = when {
        preloading -> entries.dropLast(1)
        list == null -> entries
        else -> entries.mapIndexed { index, entry ->
            if (index != 1) entry else NavEntry(navEntry = entry) {
                // The list draws outside NavDisplay, so follow the spacer's transition for opacity too.
                val alpha = LocalNavAnimatedContentScope.current.transition.animateFloat(
                    transitionSpec = { if (targetState == EnterExitState.Visible) screenFadeIn else screenFadeOut },
                    label = "Route list opacity",
                ) { if (it == EnterExitState.Visible) 1f else 0f }
                DisposableEffect(list, alpha) {
                    list.alpha = alpha
                    mounted.add(list)
                    onDispose {
                        mounted.remove(list)
                        list.position = null
                        list.alpha = null
                    }
                }
                // The parent moves during the transition even when this node isn't placed again.
                Spacer(Modifier.fillMaxSize().onGloballyPositioned { list.position = it.positionInRoot() })
            }
        }
    }

    @Composable
    fun Content(list: Destination?, active: Boolean) {
        // Navigation keeps popped entries composed until their exit has completed.
        val destinations = if (list != null && list !in mounted) mounted + list else mounted
        for (destination in destinations) key(destination.entry.contentKey) {
            val interactive = active && destination === list
            val owner = rememberLifecycleOwner(maxLifecycle = if (interactive) Lifecycle.State.RESUMED else Lifecycle.State.CREATED)
            val hidden = if (interactive) Modifier else Modifier.clearAndSetSemantics {}
                .focusProperties { onEnter = { cancelFocusChange() } }.focusGroup()
            var origin by remember { mutableStateOf(Offset.Zero) }
            CompositionLocalProvider(LocalLifecycleOwner provides owner) {
                // In front of the planner, behind details and sheets (including their scrims).
                Box(Modifier.fillMaxSize().clipToBounds().zIndex(if (plannerVisible) 0f else -1f)
                    .then(hidden).onGloballyPositioned { origin = it.positionInRoot() }) {
                    Box(Modifier.fillMaxSize().graphicsLayer {
                        val target = destination.position
                        alpha = destination.alpha?.value ?: 0f
                        translationX = if (target == null) size.width else target.x - origin.x
                        translationY = if (target == null) 0f else target.y - origin.y
                    }.pointerInput(Unit) {}) {
                        destination.entry.Content()
                        if (!interactive) Box(Modifier.fillMaxSize().pointerInput(Unit) {})
                    }
                }
            }
        }
    }
}

internal fun List<NavEntry<NavKey>>.plannerList() =
    getOrNull(1)?.takeIf { it.metadata == listMetadata }
