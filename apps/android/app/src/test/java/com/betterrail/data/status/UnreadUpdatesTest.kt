package com.betterrail.data.status

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which announced changes are new to the rider (iOS UnreadUpdatesTests). */
class UnreadUpdatesTest {
    @Test
    fun `a change is new until the list has shown it`() {
        assertTrue(hasUnreadUpdates(listOf("works"), emptyList()))
        val seen = seenUpdates(emptyList(), listOf("works", "entrance"))
        assertFalse(hasUnreadUpdates(listOf("works", "entrance"), seen))
        assertTrue(hasUnreadUpdates(listOf("works", "entrance", "fault"), seen))
        assertFalse(hasUnreadUpdates(emptyList(), emptyList()))
    }

    @Test
    fun `a change gone and back isn't new again`() {
        var seen = seenUpdates(emptyList(), listOf("works", "entrance"))
        seen = seenUpdates(seen, listOf("entrance"))
        assertEquals(listOf("works", "entrance"), seen)
        assertFalse(hasUnreadUpdates(listOf("works"), seen))
    }

    @Test
    fun `only the latest are remembered`() {
        val old = List(SEEN_UPDATES_LIMIT) { "old-$it" }
        val seen = seenUpdates(old, listOf("new"))
        assertEquals(SEEN_UPDATES_LIMIT, seen.size)
        assertEquals("new", seen.last())
        assertEquals("old-1", seen.first())
    }

    @Test
    fun `one on the list is never the one forgotten`() {
        val old = List(SEEN_UPDATES_LIMIT) { "old-$it" }
        val seen = seenUpdates(old, listOf("old-0", "new"))
        assertFalse(hasUnreadUpdates(listOf("old-0", "new"), seen))
        assertEquals(listOf("old-0", "new"), seen.takeLast(2))
        assertEquals("old-2", seen.first())
    }
}
