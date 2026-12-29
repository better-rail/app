package com.betterrail.ui.routedetails

import org.junit.Assert.assertEquals
import org.junit.Test

class LaterStopsFoldTest {
    @Test
    fun `closing returns only the scroll that no longer fits`() {
        assertEquals(28, laterStopsCollapseTarget(offset = 166, maxOffset = 292, stopsHeight = 264))
        assertEquals(10, laterStopsCollapseTarget(offset = 10, maxOffset = 292, stopsHeight = 264))
    }
}
