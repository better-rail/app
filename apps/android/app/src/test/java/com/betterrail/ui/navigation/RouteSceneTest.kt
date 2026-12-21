package com.betterrail.ui.navigation

import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.scene.SceneStrategyScope
import androidx.navigationevent.NavigationEvent
import com.betterrail.ui.backDirection
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RouteSceneTest {
    private val planner = NavEntry<NavKey>(PlannerKey, metadata = plannerMetadata) {}
    private val list = NavEntry<NavKey>(RouteListKey("3700", "680", "2026-12-06T10:00", "departure"), metadata = listMetadata) {}
    private val trip = RouteDetailsKey("3700", "680", "2026-12-06T10:05", listOf(101))
    private val details = NavEntry<NavKey>(trip, metadata = detailsMetadata) {}

    private fun scene(vararg stack: NavEntry<NavKey>, preparing: Boolean = false) = with(routeSceneStrategy(preparing)) {
        SceneStrategyScope<NavKey>().calculateScene(stack.toList())
    }

    @Test
    fun `preparing the list preserves the planner and adds no back destination`() {
        val home = requireNotNull(scene(planner))
        val prepared = requireNotNull(scene(planner, list, preparing = true))
        val opened = requireNotNull(scene(planner, list))
        assertEquals(home.key, prepared.key)
        assertEquals(home.metadata, prepared.metadata)
        assertTrue(prepared.previousEntries.isEmpty())
        assertEquals(prepared.key, opened.key)
        assertEquals(prepared.entries, opened.entries)
        assertEquals(listOf(planner), opened.previousEntries)
        assertEquals(listMetadata, opened.metadata)
    }

    @Test
    fun `a second search above the list gets its own scene`() {
        val other = NavEntry<NavKey>(RouteListKey("680", "3700", "2026-12-06T11:00", "departure"), metadata = listMetadata) {}
        val second = requireNotNull(scene(planner, list, other))
        assertEquals(other.contentKey, second.key)
        assertEquals(listOf(planner, list), second.previousEntries)
        assertEquals(listOf(other), second.entries)
        assertEquals(listMetadata, second.metadata)
    }

    @Test
    fun `details preserve the list scene and pop one destination at a time`() {
        val search = requireNotNull(scene(planner, list))
        val selected = requireNotNull(scene(planner, list, details))
        assertEquals(search.key, selected.key)
        assertEquals(listOf(planner, list, details), selected.entries)
        assertEquals(listOf(planner, list), selected.previousEntries)
        assertEquals(listOf(planner), search.previousEntries)
    }

    @Test
    fun `standalone details and active ride use regular navigation`() {
        assertNull(scene(planner, details))
        assertNull(scene(planner, list, NavEntry<NavKey>(ActiveRideKey(trip)) {}))
        assertNull(scene(planner, list, details, NavEntry<NavKey>(SettingsKey) {}))
    }

    @Test
    fun `the physical edge controls the slide and button back follows layout direction`() {
        assertEquals(SlideDirection.Right, backDirection(NavigationEvent.EDGE_LEFT))
        assertEquals(SlideDirection.Left, backDirection(NavigationEvent.EDGE_RIGHT))
        assertEquals(SlideDirection.End, backDirection(NavigationEvent.EDGE_NONE))
    }
}
