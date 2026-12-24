package com.betterrail.data.status

import com.betterrail.data.status.ServiceStatusLevel.GoodService
import com.betterrail.data.status.ServiceStatusLevel.MinorDelays
import com.betterrail.data.status.ServiceStatusLevel.NoService
import com.betterrail.data.status.ServiceStatusLevel.PartSuspended
import com.betterrail.data.status.ServiceStatusLevel.SevereDelays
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

    // The iOS app's ServiceStatusTextTests.cancelledTrainsGoByNameAndNotAsDelays
    @Test
    fun `delays give way to cancelled trains, and extra trains are no problem`() {
        fun kinds(vararg disruptions: Pair<DisruptionKind, ServiceStatusLevel>) =
            LineStatus("2", disruptions = disruptions.map { (kind, level) -> Disruption(kind.name, kind, level) })
                .headlineDisruptions.map { it.kind }

        val delays = DisruptionKind.Delays to SevereDelays
        val cancellations = DisruptionKind.Cancellations to SevereDelays
        val curtailment = DisruptionKind.Curtailment to PartSuspended
        assertEquals(listOf(DisruptionKind.Cancellations), kinds(cancellations))
        assertEquals(listOf(DisruptionKind.Cancellations), kinds(delays, cancellations))
        assertEquals(listOf(DisruptionKind.Curtailment, DisruptionKind.Cancellations), kinds(curtailment, cancellations))
        assertEquals(listOf(DisruptionKind.Delays), kinds(delays, DisruptionKind.ExtraTrains to GoodService))
    }
}
