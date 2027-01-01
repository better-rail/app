package com.betterrail.ui.status

import java.io.File
import kotlin.math.cos
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StationModelsTest {
    private val haShalom = StationModel.of("4600")!!
    private val navon = StationModel.of("680")!!

    @Test
    fun aFewStationsHaveOne() {
        assertNull(StationModel.of("3500"))
        assertNull(StationModel.of(null))
    }

    @Test
    fun hasNoneUntilAllOfItsPicturesAreHere() {
        val here = navon.pictures.associateWith { File(it) }
        val looks = listOf("", "-night", "-closed", "-closed-night")
        assertEquals(listOf("navon-hall", "navon-east").flatMap { hall -> looks.map { hall + it } }.toSet(), here.keys)
        assertEquals(navon, StationModel.of("680", here))
        assertNull(StationModel.of("680", here - "navon-east-closed-night"))
        assertNull(StationModel.of("4600", here))
        assertEquals(8, haShalom.pictures.size)
        // Each its own
        assertEquals(StationModel.all.sumOf { it.pictures.size }, StationModel.pictures.size)
    }

    @Test
    fun standsOnlyWhereItCanBeMadeOut() {
        assertTrue(haShalom.stands(1.0))
        assertTrue(haShalom.stands(1.3))
        assertFalse(haShalom.stands(1.4))
        assertTrue(navon.stands(0.5))
        assertFalse(navon.stands(0.6))
    }

    @Test
    fun coversTheGroundItWasPicturedFrom() {
        for ((model, width, height) in listOf(Triple(haShalom, 34.0, 206.0), Triple(navon, 88.0, 47.0))) {
            val (northWest, northEast, southEast) = model.corners
            assertEquals(height, (northEast.latitude - southEast.latitude) * 111_320, 0.01)
            assertEquals(width, (northEast.longitude - northWest.longitude) * 111_320 * cos(Math.toRadians(model.center.latitude)), 0.01)
        }
    }

    /** Framed on a phone, in some 300 dp */
    @Test
    fun standsWhereTheMapGoesWhenItsStationIsPicked() {
        for (model in StationModel.all) {
            val area = model.surroundings
            assertTrue(model.stands((area.maxOf { it.latitude } - area.minOf { it.latitude }) * 111_320 / 300))
        }
    }
}
