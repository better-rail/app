package com.betterrail.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetPreviewSizesTest {
    @Test
    fun `every preview size shows the family's own layout`() {
        WidgetFamily.entries.forEach { family ->
            family.previewSizes.forEach { size ->
                assertEquals("$family at $size", family.defaultLayout, WidgetLayouts.forSize(size.width.value, size.height.value))
            }
        }
    }

    @Test
    fun `preview sizes fit in one RemoteViews and include the picker's size`() {
        WidgetFamily.entries.forEach { family ->
            assertTrue(family.previewSizes.distinct().size <= 16)
            assertTrue(family.previewSize in family.previewSizes)
        }
    }
}
