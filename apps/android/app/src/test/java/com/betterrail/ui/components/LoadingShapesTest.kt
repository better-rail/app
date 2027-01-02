package com.betterrail.ui.components

import kotlin.math.abs
import kotlin.math.min
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LoadingShapesTest {
    private val shapes = LoadingShapes.all
    private val train = shapes[0]
    private val pin = shapes[1]
    private val clock = shapes[2]
    private val ticket = shapes[3]
    private val signal = shapes[4]

    // Directions are in degrees clockwise from the right, on a screen
    private val right = 0
    private val down = 90
    private val left = 180
    private val up = 270

    /** Every hundredth of a second of a beat. */
    private val moments = (0..100).map { it / 100f * LoadingMorph.BEAT }

    @Test
    fun `every shape has an outline in every direction`() {
        for (shape in shapes) assertTrue(shape.radii.all { it in 0.3f..1.2f })
    }

    @Test
    fun `the outlines are where the shapes were drawn`() {
        assertEquals(0.94f, train.radii[up], 0.01f)
        assertEquals(0.9f, train.radii[down], 0.01f)
        assertEquals(0.76f, train.radii[right], 0.01f)
        assertEquals(0.98f, pin.radii[down], 0.01f)
        assertEquals(0.94f, pin.radii[up], 0.01f)
        assertTrue(clock.radii.all { abs(it - 0.92f) < 0.002f })
        // The bites out of the ticket's ends
        assertEquals(0.74f, ticket.radii[right], 0.01f)
        assertEquals(0.74f, ticket.radii[left], 0.01f)
        assertEquals(0.64f, ticket.radii[up], 0.01f)
        assertEquals(0.52f, signal.radii[left], 0.01f)
        assertEquals(0.96f, signal.radii[down], 0.01f)
    }

    @Test
    fun `each shape is the same on its left as on its right`() {
        for (shape in shapes) for (step in 0 until LoadingShapes.STEPS) {
            assertEquals(shape.radii[step], shape.radii[(left - step).mod(LoadingShapes.STEPS)], 0.02f)
        }
    }

    @Test
    fun `a shape turned a quarter has its top on the right`() {
        assertEquals(pin.radii[down], pin.radius(left, 90f), 1e-4f)
        assertEquals(train.radii[up], train.radius(right, 90f), 1e-4f)
        // Between two directions it knows, half of each
        assertEquals((ticket.radii[10] + ticket.radii[11]) / 2, ticket.radius(11, 0.5f), 1e-4f)
    }

    @Test
    fun `it stays inside its box all the way through every morph`() {
        for (beat in shapes.indices) for (moment in moments) {
            val progress = LoadingMorph.progress(moment)
            val from = shapes[beat]
            val to = shapes[(beat + 1) % shapes.size]
            for (step in 0 until LoadingShapes.STEPS) {
                val radius = LoadingMorph.radius(from, to, step, progress)
                assertTrue("beat $beat at $moment s reaches $radius", radius * LoadingShapes.SCALE < 0.5f)
                assertTrue("beat $beat at $moment s shrinks to $radius", radius > 0.25f)
            }
        }
    }

    @Test
    fun `past the next shape it is that shape alone, a little larger`() {
        assertEquals(0.5f, LoadingMorph.blend(0.5f), 0f)
        assertEquals(1f, LoadingMorph.swell(0.5f), 0f)
        assertEquals(1f, LoadingMorph.blend(1.1f), 0f)
        assertTrue(LoadingMorph.swell(1.1f) in 1.02f..1.08f)
    }

    @Test
    fun `the outline is the old shape at rest and the new one, upright, when the morph is done`() {
        for (step in 0 until LoadingShapes.STEPS step 15) {
            assertEquals(train.radius(step, 0f), LoadingMorph.radius(train, pin, step, 0f), 0f)
            assertEquals(pin.radius(step, 0f), LoadingMorph.radius(train, pin, step, 1f), 0f)
        }
        // Half way each has turned an eighth, towards each other, and the outline is between the two
        val half = LoadingMorph.radius(train, pin, 90, 0.5f)
        assertEquals((train.radius(90, 45f) + pin.radius(90, -45f)) / 2, half, 1e-5f)
        // Past the pin it is the pin alone, turned past upright and larger: its point is where it has turned to
        val past = LoadingMorph.radius(train, pin, 99, 1.1f)
        assertEquals(pin.radius(90, 0f) * LoadingMorph.swell(1.1f), past, 1e-4f)
    }

    @Test
    fun `a beat rests on its shape, then springs to the next one and is there by its end`() {
        assertTrue(moments.filter { it <= LoadingMorph.REST }.all { LoadingMorph.progress(it) == 0f })
        val morph = moments.map(LoadingMorph::progress)
        // Past the next shape for a moment, as a spring goes
        assertTrue(morph.max() in 1.02f..1.15f)
        assertEquals(1f, morph.last(), 0.01f)
    }

    @Test
    fun `one shape's holes are closed before the next one's open`() {
        assertEquals(1f, LoadingMorph.closing(0f), 0f)
        assertEquals(0f, LoadingMorph.opening(0f), 0f)
        assertEquals(0f, LoadingMorph.closing(1f), 0f)
        assertEquals(1f, LoadingMorph.opening(1f), 0f)
        for (progress in (0..120).map { it / 100f }) {
            assertEquals(0f, min(LoadingMorph.closing(progress), LoadingMorph.opening(progress)), 0f)
        }
    }
}
