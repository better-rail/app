package com.betterrail.ui.navigation

import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.scene.SceneStrategyScope
import androidx.navigation3.ui.NavDisplay
import androidx.navigationevent.NavigationEvent
import com.betterrail.ui.backDirection
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RouteSceneTest {
    private val planner = NavEntry<NavKey>(PlannerKey, metadata = plannerMetadata) {}
    private val list = NavEntry<NavKey>(RouteListKey("3700", "680", "2026-12-06T10:00", "departure"), metadata = listMetadata) {}
    private val trip = RouteDetailsKey("3700", "680", "2026-12-06T10:05", listOf(101))
    private val details = NavEntry<NavKey>(trip, metadata = detailsMetadata) {}

    private fun scene(vararg stack: NavEntry<NavKey>, fromPlanner: Boolean = false) = with(routeSceneStrategy(fromPlanner)) {
        SceneStrategyScope<NavKey>().calculateScene(stack.toList())
    }

    @Test
    fun `Find Routes leaves the outgoing planner to NavDisplay and customizes only the push`() {
        val push = requireNotNull(scene(planner, list, fromPlanner = true))
        val restored = requireNotNull(scene(planner, list))
        assertEquals(listOf(list), push.entries)
        assertEquals(listOf(planner), push.previousEntries)
        assertEquals(listOf(list), restored.entries)
        assertEquals(restored.key, push.key)
        assertTrue(push.metadata.containsKey(NavDisplay.TransitionKey.toString()))
        assertFalse(restored.metadata.containsKey(NavDisplay.TransitionKey.toString()))
        assertFalse(push.metadata.containsKey(NavDisplay.PopTransitionKey.toString()))
        assertFalse(push.metadata.containsKey(NavDisplay.PredictivePopTransitionKey.toString()))
    }

    @Test
    fun `details and a second search above a list keep the regular slide`() {
        val selected = requireNotNull(scene(planner, list, details, fromPlanner = true))
        val other = NavEntry<NavKey>(RouteListKey("680", "3700", "2026-12-06T11:00", "departure"), metadata = listMetadata) {}
        val second = requireNotNull(scene(planner, list, other, fromPlanner = true))
        assertEquals(listOf(list, details), selected.entries)
        assertEquals(detailsMetadata, selected.metadata)
        assertEquals(listOf(other), second.entries)
        assertEquals(listMetadata, second.metadata)
    }

    @Test
    fun `details preserve the list scene and pop one destination at a time`() {
        val search = requireNotNull(scene(planner, list))
        val selected = requireNotNull(scene(planner, list, details))
        assertEquals(search.key, selected.key)
        assertEquals(listOf(list, details), selected.entries)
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
