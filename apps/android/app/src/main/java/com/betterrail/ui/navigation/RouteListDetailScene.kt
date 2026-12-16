package com.betterrail.ui.navigation

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsTopHeight
import androidx.compose.ui.graphics.Color
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.unit.dp
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.scene.Scene
import androidx.navigation3.scene.SceneStrategy
import androidx.navigation3.scene.SceneStrategyScope
import com.betterrail.ui.components.LocalSharedTransitionScope
import com.betterrail.ui.theme.BetterRailTheme

/** Whether the window fits the route list and route details side by side: a tablet or an unfolded foldable, not a phone in landscape. */
@Composable
fun isTwoPaneWindow(): Boolean {
    val size = LocalWindowInfo.current.containerSize
    val density = LocalDensity.current
    val width = with(density) { size.width.toDp() }
    val height = with(density) { size.height.toDp() }
    return width >= 600.dp && height >= 480.dp
}

/**
 * On a large window the route list stays on the start side and the route opened from it shows beside it. Anything
 * else, and every phone, keeps the single-pane stack (with its shared header and predictive back).
 */
class RouteListDetailSceneStrategy(private val twoPane: Boolean) : SceneStrategy<NavKey> {
    override fun SceneStrategyScope<NavKey>.calculateScene(entries: List<NavEntry<NavKey>>): Scene<NavKey>? {
        if (!twoPane) return null
        val last = entries.lastOrNull() ?: return null
        return when {
            last.metadata[LIST] == true -> RouteListDetailScene(last, null, entries.dropLast(1))
            last.metadata[DETAIL] == true && entries.size >= 2 && entries[entries.size - 2].metadata[LIST] == true ->
                RouteListDetailScene(entries[entries.size - 2], last, entries.dropLast(1))
            else -> null
        }
    }

    companion object {
        private const val LIST = "routeListDetail.list"
        private const val DETAIL = "routeListDetail.detail"

        fun list() = mapOf(LIST to true)
        fun detail() = mapOf(DETAIL to true)
    }
}

// About the photo header's top under its 75% black gradient
private val EmptyPaneStatusScrim = Color(0xFF2B2B2B)

/** Keyed by the list, so opening or switching a route swaps only the detail pane. */
private class RouteListDetailScene(
    private val list: NavEntry<NavKey>,
    private val detail: NavEntry<NavKey>?,
    override val previousEntries: List<NavEntry<NavKey>>,
) : Scene<NavKey> {
    override val key: Any = list.contentKey
    override val entries: List<NavEntry<NavKey>> = listOfNotNull(list, detail)

    override val content: @Composable () -> Unit = {
        val colors = BetterRailTheme.colors
        // The panes sit side by side, so the phone's shared header between list and details doesn't apply
        CompositionLocalProvider(LocalSharedTransitionScope provides null) {
            Row(Modifier.fillMaxSize()) {
                Box(Modifier.weight(0.42f).fillMaxHeight()) { list.Content() }
                Box(Modifier.width(1.dp).fillMaxHeight().background(colors.separator))
                // Drawn directly: an entry popped from the scene has already lost its view model, so it can't fade out
                Box(Modifier.weight(0.58f).fillMaxHeight().background(colors.background)) {
                    detail?.Content()
                    // The list's photo header sets light status icons for the whole bar; an empty light pane gets a matching dark strip
                    if (detail == null && !colors.isDark) {
                        Box(Modifier.fillMaxWidth().windowInsetsTopHeight(WindowInsets.statusBars).background(EmptyPaneStatusScrim))
                    }
                }
            }
        }
    }

    override fun equals(other: Any?) =
        other is RouteListDetailScene && other.list == list && other.detail == detail && other.previousEntries == previousEntries

    override fun hashCode() = (list.hashCode() * 31 + (detail?.hashCode() ?: 0)) * 31 + previousEntries.hashCode()
}
