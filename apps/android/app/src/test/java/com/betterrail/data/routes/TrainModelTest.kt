package com.betterrail.data.routes

import com.betterrail.data.api.ApiWagonData
import com.betterrail.data.ride.train
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The iOS app's are `TrainModelTests` */
class TrainModelTest {
    private fun train(carType: String?, wagons: List<Wagon>? = null, locomotive: String? = null) = train(1, 3, 5, departure = 0, arrival = 0, stops = emptyList())
        .copy(carType = carType, composition = wagons?.let { TrainComposition(it, cars = it.size, seats = null, locomotive) })

    /** Its cars from the front, with `<` on those that face back */
    private fun shapes(train: Train) = train.cars.joinToString(" ") { it.shape.name.removePrefix("Desiro") + if (it.turned) "<" else "" }

    @Test
    fun theModelIsTheCarType() {
        assertEquals(TrainModel.DesiroHC, train("EMU").model)
        assertEquals(TrainModel.DoubleDeck, train("DD").model)
        assertEquals(TrainModel.SingleDeck, train("SIM").model)
        for (type in listOf("IC3", null)) assertNull(train(type).model)
    }

    @Test
    fun twoTrainsListedTogetherHaveNoModel() {
        val both = train("DD", pushPull("CPAB") + pushPull("CPPB"))
        assertNull(both.model)
        assertTrue(both.cars.isEmpty())
    }

    @Test
    fun aTrainWithoutItsCarsHasNone() {
        for (type in listOf("EMU", "DD", "SIM", null)) {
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
    private fun pushPull(cars: String) = cars.mapIndexed { index, car -> Wagon(id = index.toLong(), position = index + 1, accessible = car == 'A', bicycle = car == 'B', driving = car == 'C') }

    @Test
    fun theLocomotiveIsBehindATrainLedByItsCab() {
        val train = train("DD", pushPull("CPAPB").shuffled(), "KT20")
        assertEquals("CabCar Coach AccessibleCoach Coach BicycleCoach Traxx<", shapes(train))
        assertEquals(0f, train.cars.first().start)
        assertEquals(26.66f + 4 * 26.4f + 4 * 0.4f + 0.78f, train.cars.last().start, 0.01f)
        assertNull(train.cars.last().wagon)
    }

    @Test
    fun theLocomotiveLeadsATrainWithItsCabBehind() {
        val train = train("DD", pushPull("BPAPC"), "KT20")
        assertEquals("Traxx BicycleCoach< Coach< AccessibleCoach< Coach< CabCar<", shapes(train))
        assertNull(train.cars.first().wagon)
        assertEquals(17.74f + 0.78f, train.cars[1].start, 0.01f)
        assertEquals((1..5).toList(), train.cars.mapNotNull { it.wagon?.position })
    }

    /** Rides stored by earlier versions */
    @Test
    fun withoutItsCabADoubleDeckTrainHasItAcrossFromTheBicycles() {
        fun stored(cars: String) = train("DD", pushPull(cars).map { it.copy(driving = false) })
        assertEquals("CabCar Coach BicycleCoach", shapes(stored("CPB")))
        assertEquals("BicycleCoach< Coach< CabCar<", shapes(stored("BPC")))
        assertEquals("CabCar Coach", shapes(stored("CP")))
    }

    @Test
    fun aDieselPullsTrainsOfBothKinds() {
        val doubleDeck = train("DD", pushPull("CPB"), "KT09")
        assertEquals("CabCar Coach BicycleCoach JT42BW<", shapes(doubleDeck))
        assertEquals(26.66f + 2 * 26.4f + 2 * 0.4f + 0.45f, doubleDeck.cars.last().start, 0.01f)
        val singleDeck = train("SIM", pushPull("CA"), "KT09")
        assertEquals("SingleDeckCab SingleDeckCoach JT42BW<", shapes(singleDeck))
        assertEquals(25.6f + 26.1f + 0.3f + 0.45f, singleDeck.cars.last().start, 0.01f)
        assertEquals("JT42BW SingleDeckCoach< SingleDeckCab<", shapes(train("SIM", pushPull("AC"), "KT09")))
    }

    @Test
    fun theLocomotiveIsTheOneTheRailApiNames() {
        for ((code, shape, gap) in listOf(Triple("KT12", CarShape.Euro4000, 0.8f), Triple("KT14", CarShape.Euro3200, 0.59f))) {
            val behind = train("DD", pushPull("CPB"), code).cars.last()
            assertEquals(shape, behind.shape)
            assertEquals(26.66f + 2 * 26.4f + 2 * 0.4f + gap, behind.start, 0.01f)
            val leading = train("DD", pushPull("BPC"), code).cars
            assertEquals(shape, leading.first().shape)
            assertEquals(shape.length + gap, leading[1].start, 0.01f)
        }
    }

    /** Its cars still face the way they're driven from */
    @Test
    fun aLocomotiveWithoutAPictureIsLeftOut() {
        for (locomotive in listOf("KT99", null)) {
            assertEquals("CabCar Coach BicycleCoach", shapes(train("DD", pushPull("CPB"), locomotive)))
            val led = train("DD", pushPull("BPC"), locomotive)
            assertEquals("BicycleCoach< Coach< CabCar<", shapes(led))
            assertEquals(0f, led.cars.first().start)
        }
    }

    @Test
    fun aSingleDeckTrainWithACoachThatHasNoPictureHasNoModel() {
        assertNull(train("SIM", pushPull("CPA"), "KT09").model)
    }

    /** Train 930 of 2026-12-29, as the rail API lists it */
    @Test
    fun theLocomotiveIsAtEitherEndOfTheList() {
        fun locomotive(front: String, back: String) = Json.decodeFromString<ApiWagonData>("""{"totkr":2,"kvsgkR_MOVIL":"$front","kvsgkR_LAST":"$back","seatplaces":102,"wagons":[]}""").composition().locomotive
        assertEquals("KT09", locomotive("NS91", "KT09"))
        assertEquals("KT09", locomotive("KT09", "NS91"))
        assertNull(locomotive("NS33", "NS33"))
    }
}
