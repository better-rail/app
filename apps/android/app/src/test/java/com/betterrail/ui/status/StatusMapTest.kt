package com.betterrail.ui.status

import com.betterrail.data.cache.QueryState
import com.betterrail.data.status.ServiceStatusSnapshot
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StatusMapTest {
    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun onlyTheVisibleMapSubscribesToLiveStatus() = runTest {
        val cached = ServiceStatusSnapshot(schemaVersion = 1, generatedAt = "2026-12-29T18:00:00Z")
        val updates = MutableStateFlow(QueryState(data = cached))
        val warmup = mapSnapshots(false, { cached }, updates)
        assertEquals(listOf(cached), warmup.toList())
        assertEquals(0, updates.subscriptionCount.value)

        val visible = launch { mapSnapshots(true, { cached }, updates).collect() }
        runCurrent()
        assertEquals(1, updates.subscriptionCount.value)
        visible.cancel()
        runCurrent()
        assertEquals(0, updates.subscriptionCount.value)
        assertEquals(listOf(null), mapSnapshots(false, { null }, updates).toList())
    }

    @Test
    fun tappingSameLineOnMapKeepsSheetDown() {
        val sheet = StatusSheetState()
        assertTrue(sheet.openStation("6", null, expanded = true))
        sheet.lineSelectedOnMap()
        assertNull(sheet.closeStation("6", null))
    }

    @Test
    fun backFromAStationRestoresHeightOnlyOnItsOriginalPage() {
        val sheet = StatusSheetState()
        assertTrue(sheet.openStation("6", null, expanded = true))
        assertFalse(sheet.openStation("6", null, expanded = false))
        assertEquals(true, sheet.closeStation("6", null))
        assertNull(sheet.closeStation("6", null))

        assertFalse(sheet.openStation("6", 123, expanded = false))
        assertEquals(false, sheet.closeStation("6", 123))
        sheet.openStation("6", 123, expanded = true)
        assertNull(sheet.closeStation("6", null))
    }
}
