package com.betterrail.ui.status

import androidx.compose.runtime.saveable.SaverScope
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

    /** The sheet as the rider goes from page to page, each on so many others. */
    private class Sheet(var expanded: Boolean = true, val state: StatusSheetState = StatusSheetState()) {
        fun page(depth: Int) = show(depth)
        fun station(depth: Int) = show(depth, isStation = true)
        fun update(depth: Int) = show(depth, isUpdate = true)

        private fun show(depth: Int, isStation: Boolean = false, isUpdate: Boolean = false): Boolean {
            state.show(depth, isStation, isUpdate, expanded)?.let { expanded = it }
            return expanded
        }
    }

    @Test
    fun aPageOnTheMapLowersTheSheetUntilBack() {
        val sheet = Sheet()
        assertTrue(sheet.page(1))
        assertFalse(sheet.update(2))
        assertFalse(sheet.page(3))
        assertFalse(sheet.update(2))
        assertTrue(sheet.page(1))
        assertFalse(sheet.station(2))
        // Another station in its place
        assertFalse(sheet.station(2))
        assertTrue(sheet.page(1))
    }

    @Test
    fun aSheetHalfUpReturnsToItsHeightAfterAStationOnly() {
        val sheet = Sheet(expanded = false)
        sheet.station(2)
        sheet.expanded = true
        assertFalse(sheet.page(1))
        sheet.update(2)
        sheet.expanded = true
        assertTrue(sheet.page(1))
    }

    @Test
    fun aChangeOpenedFromAStationReturnsToEachHeight() {
        val sheet = Sheet()
        assertFalse(sheet.station(2))
        assertFalse(sheet.update(3))
        assertFalse(sheet.station(2))
        assertTrue(sheet.page(1))
    }

    @Test
    fun eachOfSeveralOpenChangesHasItsOwnHeight() {
        val sheet = Sheet()
        assertFalse(sheet.update(2))
        sheet.page(3)
        sheet.expanded = true
        assertFalse(sheet.station(4))
        sheet.expanded = true
        assertFalse(sheet.update(5))
        assertTrue(sheet.station(4))
        assertTrue(sheet.page(3))
        sheet.expanded = false
        assertFalse(sheet.update(2))
        assertTrue(sheet.page(1))
    }

    @Test
    fun aLineChosenOnTheMapKeepsTheSheetDown() {
        val sheet = Sheet()
        sheet.station(2)
        sheet.update(3)
        sheet.state.lineSelectedOnMap()
        assertFalse(sheet.page(2))
        assertFalse(sheet.page(1))
    }

    @Test
    fun theSheetStateIsSavedAndAnotherVersionsIgnored() {
        val scope = object : SaverScope {
            override fun canBeSaved(value: Any) = true
        }
        val sheet = Sheet()
        sheet.station(2)
        sheet.update(3)
        val saved = with(StatusSheetState.saver) { scope.save(sheet.state) }!!
        val restored = Sheet(expanded = false, state = StatusSheetState.saver.restore(saved)!!)
        assertFalse(restored.update(3))
        assertFalse(restored.station(2))
        assertTrue(restored.page(1))

        val old = StatusSheetState.saver.restore(Triple("6", null, true))!!
        assertFalse(Sheet(expanded = false, state = old).page(1))
    }
}
