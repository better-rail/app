package com.betterrail.data.routes

import com.betterrail.data.ride.train
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The iOS app's are `TrainModelTests` */
class TrainModelTest {
    private fun train(carType: String?, wagons: List<Wagon>? = null) =
        train(1, 3, 5, departure = 0, arrival = 0, stops = emptyList()).copy(carType = carType, composition = wagons?.let { TrainComposition(it, cars = it.size, seats = null) })

    /** Its cars from the front, with `<` on those that face back */
    private fun shapes(train: Train) = train.cars.joinToString(" ") { it.shape.name.removePrefix("Desiro") + if (it.turned) "<" else "" }

    @Test
    fun theModelIsTheCarType() {
        assertEquals(TrainModel.DesiroHC, train("EMU").model)
        assertEquals(TrainModel.DoubleDeck, train("DD").model)
        for (type in listOf("SIM", null)) assertNull(train(type).model)
    }

    @Test
    fun twoTrainsListedTogetherHaveNoModel() {
        val both = train("DD", doubleDeck("CPAB") + doubleDeck("CPPB"))
        assertNull(both.model)
        assertTrue(both.cars.isEmpty())
    }

    @Test
    fun aTrainWithoutItsCarsHasNone() {
        for (type in listOf("EMU", "DD", null)) {
            assertTrue(train(type).cars.isEmpty())
            assertTrue(train(type, emptyList()).cars.isEmpty())
        }
    }

    private fun wagons(vararg cabs: Int, count: Int) = (1..count).map { Wagon(id = it.toLong(), position = it, accessible = false, bicycle = false, driving = it in cabs) }

    @Test
    fun aSetHasACabCarAtEachEnd() {
        assertEquals("Cab Middle Middle Middle Middle Cab<", shapes(train("EMU", wagons(1, 6, count = 6))))
    }

    @Test
    fun twoSetsAreCoupledNoseToNose() {
        val train = train("EMU", wagons(1, 4, 5, 10, count = 10).shuffled())
        assertEquals("Cab Middle Middle Cab< Cab Middle Middle Middle Middle Cab<", shapes(train))
        assertEquals((1..10).toList(), train.cars.map { it.wagon?.position })
        // Four cars and their bellows, then the couplers
        assertEquals(2 * 25.9f + 2 * 25.2f + 3 * 0.8f + 1.28f, train.cars[4].start, 0.01f)
    }

    /** Rides stored by earlier versions */
    @Test
    fun withoutCabsTheEndsHaveThem() {
        assertEquals("Cab Middle Middle Middle Middle Cab<", shapes(train("EMU", wagons(count = 6))))
        assertEquals("Cab", shapes(train("EMU", wagons(count = 1))))
    }

    /** A letter for each car: `C` with the cab, `P` plain, `A` accessible and `B` for bicycles */
    private fun doubleDeck(cars: String) = cars.mapIndexed { index, car -> Wagon(id = index.toLong(), position = index + 1, accessible = car == 'A', bicycle = car == 'B', driving = car == 'C') }

    @Test
    fun theLocomotiveIsBehindATrainLedByItsCab() {
        val train = train("DD", doubleDeck("CPAPB").shuffled())
        assertEquals("CabCar Coach AccessibleCoach Coach BicycleCoach Locomotive<", shapes(train))
        assertEquals(0f, train.cars.first().start)
        assertEquals(26.66f + 4 * 26.4f + 4 * 0.4f + 0.78f, train.cars.last().start, 0.01f)
        assertNull(train.cars.last().wagon)
    }

    @Test
    fun theLocomotiveLeadsATrainWithItsCabBehind() {
        val train = train("DD", doubleDeck("BPAPC"))
        assertEquals("Locomotive BicycleCoach< Coach< AccessibleCoach< Coach< CabCar<", shapes(train))
        assertNull(train.cars.first().wagon)
        assertEquals(17.74f + 0.78f, train.cars[1].start, 0.01f)
        assertEquals((1..5).toList(), train.cars.mapNotNull { it.wagon?.position })
    }

    /** Rides stored by earlier versions */
    @Test
    fun withoutItsCabADoubleDeckTrainHasItAcrossFromTheBicycles() {
        fun stored(cars: String) = train("DD", doubleDeck(cars).map { it.copy(driving = false) })
        assertEquals("CabCar Coach BicycleCoach Locomotive<", shapes(stored("CPB")))
        assertEquals("Locomotive BicycleCoach< Coach< CabCar<", shapes(stored("BPC")))
        assertEquals("CabCar Coach Locomotive<", shapes(stored("CP")))
    }
}
