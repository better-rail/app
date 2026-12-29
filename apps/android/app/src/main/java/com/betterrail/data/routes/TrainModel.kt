package com.betterrail.data.routes

/** A train model the app has a picture of, drawn on the row of the station the rider boards it at. */
enum class TrainModel {
    /** Siemens Desiro HC, Israel Railways' only electric multiple unit, in sets of four and six cars */
    DesiroHC,

    /** Bombardier and Alstom's double-deck coaches, with a driving cab at one end and a locomotive at the other */
    DoubleDeck,
}

/** Null until the rail API lists the train's cars, usually in the hours before it leaves, and for other models. */
val Train.model: TrainModel?
    get() {
        // Once in a while it lists the cars of two trains together, and there's no telling which one comes
        val positions = composition?.wagons.orEmpty().map { it.position }
        if (positions.size != positions.toSet().size) return null
        return when (carType) {
            "EMU" -> TrainModel.DesiroHC
            "DD" -> TrainModel.DoubleDeck
            else -> null
        }
    }

/** The cars of the models, by how they look, with their lengths in metres. */
enum class CarShape(val length: Float) {
    /** A [TrainModel.DesiroHC]'s single-deck cab car */
    DesiroCab(25.9f),

    /** A [TrainModel.DesiroHC]'s double-deck car */
    DesiroMiddle(25.2f),

    /** A [TrainModel.DoubleDeck]'s car with the driving cab */
    CabCar(26.66f),
    Coach(26.4f),
    AccessibleCoach(26.4f),
    BicycleCoach(26.4f),
    Locomotive(17.74f),
}

/**
 * A car on the train's picture, [start] metres behind the train's front. [turned] is when it faces back: its cab does, or the
 * one its train is driven from at the other end. A locomotive has no [wagon], as the rail API doesn't list it.
 */
data class TrainCar(val wagon: Wagon?, val shape: CarShape, val turned: Boolean, val start: Float) {
    val center: Float get() = start + shape.length / 2
    val cabAhead: Boolean get() = shape == CarShape.Locomotive || hasCab && !turned
    val cabBehind: Boolean get() = shape == CarShape.Locomotive || hasCab && turned
    private val hasCab get() = shape == CarShape.DesiroCab || shape == CarShape.CabCar
}

/** The train's cars from the front, on their places; none for a train without a [model]. */
val Train.cars: List<TrainCar>
    get() {
        val wagons = composition?.wagons.orEmpty().sortedBy { it.position }
        return when (model.takeIf { wagons.isNotEmpty() }) {
            TrainModel.DesiroHC -> desiroCars(wagons)
            TrainModel.DoubleDeck -> doubleDeckCars(wagons)
            null -> emptyList()
        }
    }

/** A long train is two sets of four or six cars, coupled nose to nose with no way through between them. */
private fun desiroCars(wagons: List<Wagon>): List<TrainCar> {
    // Rides stored by earlier versions don't say which cars have a cab
    val cabs = if (wagons.any { it.driving }) wagons.filter { it.driving } else listOf(wagons.first(), wagons.last())
    var inSet = false
    return buildList {
        for (wagon in wagons) {
            val cab = wagon in cabs
            val turned = cab && inSet
            if (cab) inSet = !inSet
            // Bellows join a set's cars, couplers the sets
            add(TrainCar(wagon, if (cab) CarShape.DesiroCab else CarShape.DesiroMiddle, turned, behindLast(if (lastOrNull()?.turned == true) 1.28f else 0.8f)))
        }
    }
}

/** The driving cab leads the train one way, and the locomotive at the other end leads it back. */
private fun doubleDeckCars(wagons: List<Wagon>): List<TrainCar> {
    // Rides stored by earlier versions don't say which car has the cab, but bicycles go at the other end
    val cab = wagons.firstOrNull { it.driving } ?: if (wagons.first().bicycle) wagons.last() else wagons.first()
    val turned = cab != wagons.first()
    return buildList {
        if (turned) add(TrainCar(null, CarShape.Locomotive, turned = false, start = 0f))
        for (wagon in wagons) {
            val shape = when {
                wagon == cab || wagon.driving -> CarShape.CabCar
                wagon.bicycle -> CarShape.BicycleCoach
                wagon.accessible -> CarShape.AccessibleCoach
                else -> CarShape.Coach
            }
            add(TrainCar(wagon, shape, turned, behindLast(if (lastOrNull()?.wagon == null) LocomotiveGap else 0.4f)))
        }
        if (!turned) add(TrainCar(null, CarShape.Locomotive, turned = true, start = behindLast(LocomotiveGap)))
    }
}

private const val LocomotiveGap = 0.78f

private fun List<TrainCar>.behindLast(gap: Float) = lastOrNull()?.let { it.start + it.shape.length + gap } ?: 0f
