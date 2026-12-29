package com.betterrail.data.routes

import com.betterrail.data.ride.train
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The iOS app's are `TrainModelTests` */
class TrainModelTest {
    private fun train(carType: String?) = train(1, 3, 5, departure = 0, arrival = 0, stops = emptyList()).copy(carType = carType)

    @Test
    fun theElectricMultipleUnitIsTheDesiroHC() {
        assertEquals(TrainModel.DesiroHC, train("EMU").model)
    }

    @Test
    fun otherAndUnknownCarsHaveNoModel() {
        for (type in listOf("DD", "SIM", null)) assertNull(train(type).model)
    }

    private fun wagons(vararg cabs: Int, count: Int) = (1..count).map { Wagon(id = it.toLong(), position = it, accessible = false, bicycle = false, driving = it in cabs) }

    private fun shapes(wagons: List<Wagon>) = desiroCars(wagons).joinToString("") { it.shape.name.take(1) }

    @Test
    fun aSetHasACabCarAtEachEnd() {
        assertEquals("FMMMMR", shapes(wagons(1, 6, count = 6)))
    }

    @Test
    fun twoSetsAreCoupledNoseToNose() {
        val cars = desiroCars(wagons(1, 4, 5, 10, count = 10).shuffled())
        assertEquals("FMMRFMMMMR", cars.joinToString("") { it.shape.name.take(1) })
        assertEquals((1..10).toList(), cars.map { it.wagon.position })
        // Four cars and their bellows, then the couplers
        assertEquals(2 * 25.9f + 2 * 25.2f + 3 * 0.8f + 1.28f, cars[4].start, 0.01f)
    }

    /** Rides stored by earlier versions */
    @Test
    fun withoutCabsTheEndsHaveThem() {
        assertEquals("FMMMMR", shapes(wagons(count = 6)))
        assertEquals("F", shapes(wagons(count = 1)))
        assertEquals("", shapes(emptyList()))
    }
}
