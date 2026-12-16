package com.betterrail.data.telemetry

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import kotlin.concurrent.thread

class ConsentGateTest {
    @Test
    fun aStartupDecisionReadBeforeASwitchChangeIsDiscarded() {
        val gate = ConsentGate()
        val applied = mutableListOf<String>()
        // Startup takes its snapshot, then suspends reading the stored choice ("enabled")
        val startup = gate.snapshot()
        // Meanwhile the rider opts out on a restored Privacy screen
        gate.change { applied += "switch: off" }
        // Startup resumes with its stale "enabled"
        val ran = gate.applyIfCurrent(startup) { applied += "startup: on" }
        assertFalse(ran)
        assertEquals(listOf("switch: off"), applied)
    }

    @Test
    fun aStartupDecisionWithNoChangeInBetweenIsApplied() {
        val gate = ConsentGate()
        val applied = mutableListOf<String>()
        val startup = gate.snapshot()
        assertTrue(gate.applyIfCurrent(startup) { applied += "startup: on" })
        // A later switch change still applies after it
        gate.change { applied += "switch: off" }
        assertEquals(listOf("startup: on", "switch: off"), applied)
    }

    @Test
    fun aSwitchChangeWaitsForAStartupDecisionBeingApplied() {
        val gate = ConsentGate()
        val order = java.util.Collections.synchronizedList(mutableListOf<String>())
        val applying = CountDownLatch(1)
        val release = CountDownLatch(1)
        val startup = thread {
            gate.applyIfCurrent(gate.snapshot()) {
                order += "startup begins"
                applying.countDown()
                release.await()
                order += "startup ends"
            }
        }
        applying.await()
        val switch = thread { gate.change { order += "switch" } }
        Thread.sleep(50)
        release.countDown()
        startup.join()
        switch.join()
        // The switch never interleaves with a decision half-applied, and lands last
        assertEquals(listOf("startup begins", "startup ends", "switch"), order)
    }
}
