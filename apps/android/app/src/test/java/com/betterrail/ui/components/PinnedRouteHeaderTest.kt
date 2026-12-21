package com.betterrail.ui.components

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PinnedRouteHeaderTest {
    @Test
    fun `only list and details headers with the same station pair can pin together`() {
        val list = HeaderKey(RouteHeaderPinRole.RouteList, "3700", "680")
        val details = list.copy(role = RouteHeaderPinRole.RouteDetails)

        assertTrue(list.pairsWith(details))
        assertFalse(list.pairsWith(list))
        assertFalse(list.pairsWith(details.copy(origin = "3300")))
        assertFalse(list.pairsWith(details.copy(destination = "4600")))
    }
}
