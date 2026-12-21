package com.betterrail.ui.components

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PinnedRouteHeaderTest {
    private val list = HeaderKey(RouteHeaderPinRole.RouteList, "3700", "680")
    private val details = list.copy(role = RouteHeaderPinRole.RouteDetails)

    @Test
    fun `matching headers pair on push and back`() {
        assertTrue(list.pairsWith(details))
        assertTrue(details.pairsWith(list))
    }

    @Test
    fun `a different station or reversed trip slides with its screen`() {
        assertFalse(list.pairsWith(details.copy(origin = "3300")))
        assertFalse(list.pairsWith(details.copy(destination = "4600")))
        assertFalse(list.pairsWith(details.copy(origin = list.destination, destination = list.origin)))
    }

    @Test
    fun `replacing a list or details entry does not pin the header`() {
        assertFalse(list.pairsWith(list))
        assertFalse(details.pairsWith(details))
    }
}
