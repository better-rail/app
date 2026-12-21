package com.betterrail.ui.components

import androidx.compose.animation.EnterExitState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.navigation3.ui.LocalNavAnimatedContentScope
import com.betterrail.ui.theme.BetterRailTheme

enum class RouteHeaderPinRole { RouteList, RouteDetails }

internal data class HeaderKey(val role: RouteHeaderPinRole, val origin: String, val destination: String) {
    fun pairsWith(other: HeaderKey) =
        role != other.role && origin == other.origin && destination == other.destination
}

internal class PinnedHeaderState {
    val headers = mutableStateListOf<Pair<HeaderKey, GraphicsLayer>>()
}

internal val LocalPinnedHeaderState = compositionLocalOf<PinnedHeaderState?> { null }

/** Register only expanded headers. The list is the stationary reference for the details pane. */
@Composable
internal fun Modifier.pinRouteHeader(key: HeaderKey?): Modifier {
    val state = LocalPinnedHeaderState.current ?: return this
    if (key == null) return this
    val layer = rememberGraphicsLayer()
    val transition = LocalNavAnimatedContentScope.current.transition
    if (key.role == RouteHeaderPinRole.RouteList ||
        transition.currentState != EnterExitState.Visible || transition.targetState != EnterExitState.Visible
    ) {
        DisposableEffect(state, key, layer) {
            val header = key to layer
            state.headers.add(header)
            onDispose { state.headers.remove(header) }
        }
    }
    return drawWithContent {
        layer.record { this@drawWithContent.drawContent() }
        drawLayer(layer)
    }.background(BetterRailTheme.colors.background)
}

/**
 * Draw the real header over the slide, with no extra touch targets or TalkBack nodes.
 * Use the details controls so a cancelled swipe never flashes the list's favorite star.
 */
@Composable
internal fun PinnedRouteHeaderOverlay(state: PinnedHeaderState) {
    Canvas(Modifier.fillMaxSize()) {
        if (state.headers.size != 2) return@Canvas
        val (first, a) = state.headers[0]
        val (second, b) = state.headers[1]
        if (first.pairsWith(second) && a.size == b.size) {
            drawLayer(if (first.role == RouteHeaderPinRole.RouteDetails) a else b)
        }
    }
}
