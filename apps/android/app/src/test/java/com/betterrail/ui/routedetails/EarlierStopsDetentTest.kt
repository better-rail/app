package com.betterrail.ui.routedetails

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.unit.Velocity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test

/** The pull at the top of a route whose first train has no earlier stops, but a later one does. */
class EarlierStopsDetentTest {
    private var gaveWay = 0
    private val detent = EarlierStopsDetent(CoroutineScope(Dispatchers.Unconfined), pullLength = 100f) { gaveWay++ }

    private fun pull(by: Float, source: NestedScrollSource = NestedScrollSource.UserInput) =
        assertEquals(Offset.Zero, detent.connection.onPostScroll(Offset.Zero, Offset(0f, by), source))

    @Test
    fun `gives way once past the pull's length`() {
        detent.pullsWithoutStops = true
        pull(60f)
        assertEquals(0, gaveWay)
        pull(60f)
        pull(200f)
        assertEquals(1, gaveWay)
    }

    @Test
    fun `starts over after moving back, and ignores flings`() {
        detent.pullsWithoutStops = true
        pull(60f)
        detent.connection.onPreScroll(Offset(0f, -10f), NestedScrollSource.UserInput)
        pull(60f)
        pull(200f, NestedScrollSource.SideEffect)
        assertEquals(0, gaveWay)
    }

    @Test
    fun `starts over once let go`() {
        detent.pullsWithoutStops = true
        pull(60f)
        runBlocking { detent.connection.onPreFling(Velocity.Zero) }
        pull(60f)
        assertEquals(0, gaveWay)
    }

    @Test
    fun `does nothing without connecting stops`() {
        pull(500f)
        assertEquals(0, gaveWay)
    }
}
