package com.betterrail.ui.navigation

import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.scene.SceneStrategyScope
import androidx.navigation3.scene.SinglePaneSceneStrategy
import androidx.navigationevent.NavigationEvent
import com.betterrail.ui.backDirection
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

class RouteListPlacementTest {
    private val placement = RouteListPlacement()
    private val planner = NavEntry<NavKey>(PlannerKey) {}
    private val list = NavEntry<NavKey>(RouteListKey("3700", "680", "2026-12-06T10:00", "departure"), metadata = listMetadata) {}
    private val trip = RouteDetailsKey("3700", "680", "2026-12-06T10:05", listOf(101))
    private val details = NavEntry<NavKey>(trip) {}
    private val destination = RouteListPlacement.Destination(list)

    @Test
    fun `preparing the list does not add a back destination`() {
        val entries = listOf(planner, list)
        assertSame(list, entries.plannerList())
        assertEquals(listOf(planner), placement.displayEntries(entries, destination, preloading = true))
    }

    @Test
    fun `Navigation 3 sees each route screen as a distinct destination and pops one at a time`() {
        val visible = placement.displayEntries(listOf(planner, list, details), destination, preloading = false)
        val strategy = SinglePaneSceneStrategy<NavKey>()
        val scope = SceneStrategyScope<NavKey>()
        with(strategy) {
            val selected = scope.calculateScene(visible)
            val search = scope.calculateScene(selected.previousEntries)
            assertEquals(details.contentKey, selected.key)
            assertEquals(list.contentKey, search.key)
            assertEquals(listOf(planner), search.previousEntries)
            assertEquals(listMetadata, search.metadata)
        }
    }

    @Test
    fun `a second search and a station picker keep their own entries`() {
        val other = NavEntry<NavKey>(RouteListKey("680", "3700", "2026-12-06T11:00", "departure"), metadata = listMetadata) {}
        val picker = NavEntry<NavKey>(SelectStationKey(SelectionType.Origin)) {}
        val entries = listOf(planner, list, other, picker)
        assertSame(list, entries.plannerList())
        val visible = placement.displayEntries(entries, destination, preloading = false)
        assertSame(other, visible[2])
        assertSame(picker, visible[3])
    }

    @Test
    fun `standalone details active rides and settings use regular navigation`() {
        for (top in listOf(details, NavEntry<NavKey>(ActiveRideKey(trip)) {}, NavEntry<NavKey>(SettingsKey) {})) {
            val entries = listOf(planner, top)
            assertNull(entries.plannerList())
            assertSame(entries, placement.displayEntries(entries, null, preloading = false))
        }
    }

    @Test
    fun `the physical edge controls the slide and button back follows layout direction`() {
        assertEquals(SlideDirection.Right, backDirection(NavigationEvent.EDGE_LEFT))
        assertEquals(SlideDirection.Left, backDirection(NavigationEvent.EDGE_RIGHT))
        assertEquals(SlideDirection.End, backDirection(NavigationEvent.EDGE_NONE))
    }
}
