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
    private class Sheet(expanded: Boolean = true, val state: StatusSheetState = StatusSheetState()) {
        var stop = if (expanded) SheetStop.Full else SheetStop.Half
        var expanded
            get() = stop == SheetStop.Full
            set(value) { stop = if (value) SheetStop.Full else SheetStop.Half }

        fun page(depth: Int, name: String = "page") = show("$name $depth", depth)
        fun station(depth: Int, name: String = "station") = show("$name $depth", depth, isStation = true)
        fun update(depth: Int, name: String = "update") = show("$name $depth", depth, isUpdate = true)

        private fun show(page: String, depth: Int, isStation: Boolean = false, isUpdate: Boolean = false): Boolean {
            state.show(page, depth, isStation, isUpdate, stop)?.let { stop = it }
            return expanded
        }
    }

    @Test
    fun aStationLowersTheSheetUntilBack() {
        val sheet = Sheet()
        assertTrue(sheet.page(1))
        assertFalse(sheet.station(2))
        // Another station in its place
        assertFalse(sheet.station(2))
        assertTrue(sheet.page(1))
    }

    @Test
    fun aPageLeavesTheSheetAsTheRiderHasIt() {
        val sheet = Sheet()
        assertTrue(sheet.page(1))
        assertTrue(sheet.page(2))
        sheet.expanded = false
        assertFalse(sheet.page(3))
        assertFalse(sheet.page(2))
        assertFalse(sheet.page(1))
    }

    @Test
    fun anUpdateLowersTheSheetUntilBack() {
        val sheet = Sheet()
        assertTrue(sheet.page(1))
        assertFalse(sheet.update(2))
        assertFalse(sheet.page(3))
        assertFalse(sheet.update(2))
        assertTrue(sheet.page(1))
    }

    @Test
    fun anUpdateComeBackToLeavesTheSheetAsTheRiderHasIt() {
        val sheet = Sheet()
        sheet.page(1)
        sheet.update(2)
        sheet.page(3)
        sheet.expanded = true
        assertTrue(sheet.update(2))
    }

    @Test
    fun aSheetHalfUpStaysAsTheRiderHasItAfterAnUpdate() {
        val sheet = Sheet(expanded = false)
        sheet.page(1)
        assertFalse(sheet.update(2))
        sheet.expanded = true
        assertTrue(sheet.page(1))
    }

    @Test
    fun anUpdateOpenedFromARaisedStationLowersTheSheetUntilBack() {
        val sheet = Sheet(expanded = false)
        sheet.page(1)
        sheet.station(2)
        sheet.expanded = true
        assertFalse(sheet.update(3))
        assertTrue(sheet.station(2))
        assertFalse(sheet.page(1))
    }

    @Test
    fun anUpdateIsNotOpenedOnTheStrip() {
        val sheet = Sheet()
        sheet.page(1)
        sheet.stop = SheetStop.Strip
        sheet.update(2)
        assertEquals(SheetStop.Half, sheet.stop)
        sheet.page(1)
        assertEquals(SheetStop.Half, sheet.stop)
    }

    @Test
    fun aSheetHalfUpReturnsToItsHeightAfterAStation() {
        val sheet = Sheet(expanded = false)
        sheet.station(2)
        sheet.expanded = true
        assertFalse(sheet.page(1))
    }

    @Test
    fun aPageOpenedFromAStationKeepsTheSheetDownUntilBack() {
        val sheet = Sheet()
        assertFalse(sheet.station(2))
        assertFalse(sheet.page(3))
        assertFalse(sheet.station(2))
        assertTrue(sheet.page(1))
    }

    @Test
    fun aPageOpenedFromARaisedStationGoesBackToTheSheetHalfUp() {
        val sheet = Sheet(expanded = false)
        assertFalse(sheet.page(1))
        assertFalse(sheet.station(2))
        sheet.expanded = true
        assertTrue(sheet.page(3))
        assertTrue(sheet.station(2))
        assertFalse(sheet.page(1))
    }

    @Test
    fun eachOfSeveralStationsHasItsOwnHeight() {
        val sheet = Sheet()
        assertFalse(sheet.station(2))
        sheet.page(3)
        sheet.expanded = true
        assertFalse(sheet.station(4))
        assertFalse(sheet.page(5))
        assertFalse(sheet.station(4))
        assertTrue(sheet.page(3))
        sheet.expanded = false
        assertFalse(sheet.station(2))
        assertTrue(sheet.page(1))
    }

    @Test
    fun aLineChosenOnTheMapKeepsTheSheetDown() {
        val sheet = Sheet()
        sheet.station(2)
        sheet.page(3)
        sheet.station(4)
        sheet.state.lineSelectedOnMap()
        assertFalse(sheet.page(2))
        assertFalse(sheet.page(1))
    }

    @Test
    fun aStationDrawnDownToTheStripGivesTheSheetItsHeightBack() {
        val sheet = Sheet()
        sheet.page(1)
        sheet.station(2)
        sheet.stop = SheetStop.Strip
        // The phone rotated, or a page over the whole app closed
        sheet.station(2)
        assertEquals(SheetStop.Strip, sheet.stop)
        assertTrue(sheet.page(1))

        val half = Sheet(expanded = false)
        half.page(1)
        half.station(2)
        half.stop = SheetStop.Strip
        half.page(1)
        assertEquals(SheetStop.Half, half.stop)
    }

    @Test
    fun anotherPageIsNotOpenedOnTheStrip() {
        val sheet = Sheet()
        sheet.page(1)
        for (open in listOf<() -> Unit>({ sheet.page(2) }, { sheet.page(2, "another") }, { sheet.station(3) }, { sheet.station(3, "another") }, { sheet.page(4) }, { sheet.page(1) })) {
            sheet.stop = SheetStop.Strip
            open()
            assertEquals(SheetStop.Half, sheet.stop)
        }
    }

    @Test
    fun theStripStaysWhenTheAppIsRestored() {
        val sheet = Sheet()
        sheet.stop = SheetStop.Strip
        sheet.page(1)
        assertEquals(SheetStop.Strip, sheet.stop)
    }

    @Test
    fun theSheetStateIsSavedAndAnotherVersionsIgnored() {
        val scope = object : SaverScope {
            override fun canBeSaved(value: Any) = true
        }
        val sheet = Sheet()
        sheet.station(2)
        sheet.page(3)
        sheet.station(4)
        val saved = with(StatusSheetState.saver) { scope.save(sheet.state) }!!
        val restored = Sheet(expanded = false, state = StatusSheetState.saver.restore(saved)!!)
        assertFalse(restored.station(4))
        assertFalse(restored.page(3))
        assertFalse(restored.station(2))
        assertTrue(restored.page(1))

        // The numbers of an earlier version: a depth, whether the sheet was up and whether a station opened there
        val old = StatusSheetState.saver.restore(arrayListOf(1, 1, 0, 2, 1, 1))!!
        assertFalse(Sheet(expanded = false, state = old).page(1))
        // And the words of a later one, which had no updates to tell stations from
        val older = StatusSheetState.saver.restore(arrayListOf("2:true"))!!
        assertFalse(Sheet(expanded = false, state = older).page(1))
    }
}
