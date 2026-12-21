package com.betterrail.ui.routelist

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Star
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.stations.StationsRepository
import com.betterrail.ui.components.FilterActiveAmber
import com.betterrail.ui.components.HeaderGlyph
import com.betterrail.ui.components.RouteHeader
import com.betterrail.ui.components.ThemeBackground
import com.betterrail.ui.components.ThemeBackgroundFade
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.navigation.RouteListKey
import com.betterrail.ui.planner.PlannerViewModel
import com.betterrail.ui.ride.RideViewModel
import com.betterrail.ui.theme.BetterRailTheme

/** The planner owns the layer only while it is on screen, including its outgoing slide. */
internal class PreparedRouteList {
    private var recorded: Pair<RouteListKey, GraphicsLayer>? = null

    @Composable
    fun Prepare(
        stations: StationsRepository,
        planner: PlannerViewModel = hiltViewModel(),
        ride: RideViewModel = hiltViewModel(),
    ) {
        // Never start measuring rows while a predictive back gesture is revealing the planner.
        // Pausing collection keeps the last frame available during a forward slide.
        val preview by planner.preview.collectAsStateWithLifecycle(
            initialValue = null, minActiveState = Lifecycle.State.RESUMED,
        )
        val (search, ui) = preview ?: return
        val active = ride.ride.collectAsStateWithLifecycle().value.route
        val language = currentLanguage()
        val colors = BetterRailTheme.colors
        key(search, ui.settings.hideSlowTrains, ui.settings.maxChanges) {
            val layer = rememberGraphicsLayer()
            DisposableEffect(layer) {
                onDispose { if (recorded?.second === layer) recorded = null }
            }
            Column(
                Modifier.fillMaxSize()
                    .clearAndSetSemantics {}
                    .focusProperties { onEnter = { cancelFocusChange() } }.focusGroup()
                    .drawWithContent {
                        layer.record { this@drawWithContent.drawContent() }
                        recorded = search to layer
                    }.background(colors.background),
            ) {
                RouteHeader(stations[search.originId], stations[search.destinationId], language, onBack = {}) {
                    IconButton(onClick = {}) {
                        Icon(
                            if (ui.isFavorite) Icons.Filled.Star else ImageVector.vectorResource(R.drawable.ic_shortcut_star),
                            null, tint = if (ui.isFavorite) colors.yellow.copy(alpha = 0.75f) else HeaderGlyph,
                        )
                    }
                    IconButton(onClick = {}) {
                        Icon(Icons.Filled.MoreVert, null, tint = if (ui.settings.activeFilterCount > 0) FilterActiveAmber else HeaderGlyph)
                    }
                }
                Box(Modifier.fillMaxSize()) {
                    ThemeBackground(fade = ThemeBackgroundFade.None)
                    RouteList(ui, search, language, active, stations, {}, {}, {})
                }
            }
            // Both are behind PlannerScreen. Block hits on the recorded list in any planner gaps.
            Box(Modifier.fillMaxSize().pointerInput(Unit) {})
        }
    }

    @Composable
    fun Show(search: RouteListKey?, content: @Composable () -> Unit) {
        val layer = remember(search) { recorded?.takeIf { it.first == search }?.second }
        if (layer == null) content()
        else Canvas(Modifier.fillMaxSize().pointerInput(Unit) {}) { drawLayer(layer) }
    }
}
