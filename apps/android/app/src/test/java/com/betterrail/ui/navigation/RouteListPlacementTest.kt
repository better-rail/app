package com.betterrail.ui.navigation

import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigationevent.NavigationEvent
import com.betterrail.ui.backDirection
import org.junit.Assert.assertEquals
import org.junit.Test

class RouteListPlacementTest {
    @Test
    fun `the preloaded list joins the back stack only when opened and keeps its key`() {
        val placement = RouteListPlacement()
        val planner = NavEntry<NavKey>(PlannerKey) {}
        val list = NavEntry<NavKey>(RouteListKey("3700", "680", "2026-12-06T10:00", "departure"), metadata = listMetadata) {}
        val entries = listOf(planner, list)
        val destination = RouteListPlacement.Destination(requireNotNull(entries.plannerList()))

        assertEquals(listOf(planner), placement.displayEntries(entries, destination, preloading = true))
        val opened = placement.displayEntries(entries, destination, preloading = false)
        assertEquals(entries.map { it.contentKey }, opened.map { it.contentKey })
    }

    @Test
    fun `the physical edge controls the slide and button back follows layout direction`() {
        assertEquals(SlideDirection.Right, backDirection(NavigationEvent.EDGE_LEFT))
        assertEquals(SlideDirection.Left, backDirection(NavigationEvent.EDGE_RIGHT))
        assertEquals(SlideDirection.End, backDirection(NavigationEvent.EDGE_NONE))
    }
}
