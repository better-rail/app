package com.betterrail.data.routes

/** A train model the app has a picture of, drawn on the row of the station the rider boards it at. */
enum class TrainModel {
    /** Siemens Desiro HC, Israel Railways' only electric multiple unit, in sets of four and six cars */
    DesiroHC,
}

/** Null until the rail API lists the train's cars, usually in the hours before it leaves, and for other models. */
val Train.model: TrainModel?
    get() = when (carType) {
        "EMU" -> TrainModel.DesiroHC
        else -> null
    }

/** How a car of a [TrainModel.DesiroHC] stands in its train. */
enum class CarShape {
    /** The single-deck cab car at the head of a set */
    Front,

    /** A double-deck car */
    Middle,

    /** The single-deck cab car at the end of a set, facing back */
    Rear,
}

/** A car on the train's picture, [start] metres behind the train's front. */
data class TrainCar(val wagon: Wagon, val shape: CarShape, val start: Float) {
    val length: Float get() = if (shape == CarShape.Middle) 25.2f else 25.9f
    val center: Float get() = start + length / 2
}

/**
 * The train's cars from the front, on their places. A long train is two sets of four or six cars, coupled nose to nose with
 * no way through between them.
 */
fun desiroCars(wagons: List<Wagon>): List<TrainCar> {
    val sorted = wagons.sortedBy { it.position }
    // Rides stored by earlier versions don't say which cars have a cab
    val cabs = if (sorted.any { it.driving }) sorted.filter { it.driving }.toSet() else setOfNotNull(sorted.firstOrNull(), sorted.lastOrNull())
    val cars = mutableListOf<TrainCar>()
    var inSet = false
    for (wagon in sorted) {
        val shape = when {
            wagon !in cabs -> CarShape.Middle
            inSet -> CarShape.Rear
            else -> CarShape.Front
        }
        if (shape != CarShape.Middle) inSet = !inSet
        val last = cars.lastOrNull()
        // Bellows join a set's cars, couplers the sets
        val gap = if (last?.shape == CarShape.Rear) 1.28f else 0.8f
        cars += TrainCar(wagon, shape, last?.let { it.start + it.length + gap } ?: 0f)
    }
    return cars
}
