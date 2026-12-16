package com.betterrail.ui.navigation

import androidx.navigation3.runtime.NavKey
import org.junit.Assert.assertEquals
import org.junit.Test

class OpenActiveRideTest {
    private val rideA = ActiveRideKey(RouteDetailsKey("3700", "680", "2026-12-06T10:05", listOf(101)))
    private val rideB = ActiveRideKey(RouteDetailsKey("3300", "3700", "2026-12-06T17:05", listOf(202)))

    @Test
    fun `a new ride's notification replaces an earlier ride's screen on top`() {
        val stack = mutableListOf<NavKey>(PlannerKey, rideA)
        stack.openActiveRide(rideB)
        assertEquals(listOf(PlannerKey, rideB), stack)
    }

    @Test
    fun `an earlier ride's screen under settings comes back showing the new ride`() {
        val stack = mutableListOf<NavKey>(PlannerKey, rideA, SettingsKey)
        stack.openActiveRide(rideB)
        assertEquals(listOf(PlannerKey, rideB), stack)
    }

    @Test
    fun `the ride already showing, live or as route details, stays as it is`() {
        val live = mutableListOf<NavKey>(PlannerKey, rideB)
        live.openActiveRide(rideB)
        assertEquals(listOf(PlannerKey, rideB), live)
        val details = mutableListOf<NavKey>(PlannerKey, rideB.details)
        details.openActiveRide(rideB)
        assertEquals(listOf(PlannerKey, rideB.details), details)
    }

    @Test
    fun `without a ride screen the ride opens on top`() {
        val stack = mutableListOf<NavKey>(PlannerKey, SettingsKey)
        stack.openActiveRide(rideB)
        assertEquals(listOf(PlannerKey, SettingsKey, rideB), stack)
    }
}
