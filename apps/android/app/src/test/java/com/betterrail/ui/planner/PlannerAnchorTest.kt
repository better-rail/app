package com.betterrail.ui.planner

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.Duration
import java.time.LocalDateTime

class PlannerAnchorTest {
    private val anchor = LocalDateTime.of(2026, 12, 6, 10, 0)
    private val maxAge = Duration.ofMinutes(5)

    @Test
    fun `a recent anchor is kept so Find reuses the prefetched search`() {
        assertEquals(anchor, PlannerViewModel.refreshedAnchor(anchor, anchor.plusMinutes(3), maxAge))
    }

    @Test
    fun `an old anchor moves to now`() {
        assertEquals(anchor.plusMinutes(5), PlannerViewModel.refreshedAnchor(anchor, anchor.plusMinutes(5), maxAge))
    }

    @Test
    fun `a clock moved back past the anchor moves it to now instead of searching an hour ahead`() {
        val earlier = anchor.minusHours(1)
        assertEquals(earlier, PlannerViewModel.refreshedAnchor(anchor, earlier, maxAge))
    }
}
