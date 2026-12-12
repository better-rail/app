package com.betterrail.ui.planner

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDateTime

class DateTimeDialogTest {
    // "Now" as the planner hands it over, seconds and all; the picker shows it to the minute
    private val opened = LocalDateTime.of(2026, 12, 13, 10, 7, 42)

    @Test
    fun `dismissing an untouched picker keeps the planned time as it was`() {
        assertNull(dismissedDate(opened, LocalDateTime.of(2026, 12, 13, 10, 7)))
    }

    @Test
    fun `dismissing after moving the day or the time keeps the picked date`() {
        val later = LocalDateTime.of(2026, 12, 13, 18, 30)
        val tomorrow = LocalDateTime.of(2026, 12, 14, 10, 7)
        assertEquals(later, dismissedDate(opened, later))
        assertEquals(tomorrow, dismissedDate(opened, tomorrow))
    }
}
