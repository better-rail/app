package com.betterrail.ui.navigation

import androidx.navigation3.runtime.NavKey
import org.junit.Assert.assertEquals
import org.junit.Test

class RouteListMoveTest {
    private val listA = RouteListKey("3700", "680", "2026-12-06T10:00", "departure")
    private val listB = RouteListKey("3300", "4600", "2026-12-06T10:00", "departure", deepLink = true, linkId = 1)

    @Test
    fun `a pick from list A moves A only, not the link's list above it`() {
        // A manual list, then a link's list B on top; A's picker answers after B was opened
        val stack = mutableListOf<NavKey>(PlannerKey, listA, listB)
        val (o, d) = listA.withPick(SelectionType.Origin, "2100")
        stack.moveRouteList(listA, o, d)
        assertEquals(listOf(PlannerKey, listA.copy(originId = "2100"), listB), stack)
    }

    @Test
    fun `moving a list closes the details beside it, which belong to the old stations`() {
        val details = RouteDetailsKey("3700", "680", "2026-12-06T10:05", listOf(101))
        val stack = mutableListOf<NavKey>(PlannerKey, listA, details)
        stack.moveRouteList(listA, "680", "3700")
        assertEquals(listOf(PlannerKey, listA.copy(originId = "680", destinationId = "3700")), stack)
    }

    @Test
    fun `the same station on both ends or an unchanged pair leaves the list as it is`() {
        val stack = mutableListOf<NavKey>(PlannerKey, listA)
        stack.moveRouteList(listA, "680", "680")
        stack.moveRouteList(listA, "3700", "680")
        assertEquals(listOf(PlannerKey, listA), stack)
    }
}
