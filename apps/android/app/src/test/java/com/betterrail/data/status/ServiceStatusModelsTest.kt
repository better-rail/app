package com.betterrail.data.status

import com.betterrail.data.status.ServiceStatusLevel.GoodService
import com.betterrail.data.status.ServiceStatusLevel.MinorDelays
import com.betterrail.data.status.ServiceStatusLevel.NoService
import com.betterrail.data.status.ServiceStatusLevel.Suspended
import com.betterrail.data.status.ServiceStatusLevel.Unknown
import org.junit.Assert.assertEquals
import org.junit.Test

// The iOS app's ServiceStatusTests.theHeadlineSaysWhenNothingRuns
class ServiceStatusModelsTest {
    private fun overall(vararg levels: ServiceStatusLevel) =
        levels.mapIndexed { index, level -> LineStatus(lineId = "${index + 1}", level = level) }.overallLevel()

    @Test
    fun `lines are good together only when every running one is`() {
        assertEquals(NoService, overall(NoService, NoService))
        assertEquals(GoodService, overall(NoService, GoodService))
        assertEquals(Unknown, overall(NoService, Unknown, GoodService))
        assertEquals(Suspended, overall(NoService, MinorDelays, Unknown, Suspended))
    }
}
