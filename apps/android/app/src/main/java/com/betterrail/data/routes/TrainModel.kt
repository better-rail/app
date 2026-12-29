package com.betterrail.data.routes

/** A train model the app has a picture of, drawn on the row of the station the rider boards it at. */
enum class TrainModel {
    /** Siemens Desiro HC, Israel Railways' only electric multiple unit, in sets of four and six cars */
    DesiroHC,

    /** Bombardier and Alstom's double-deck coaches, with a driving cab at one end and a locomotive at the other */
    DoubleDeck,

    /** Siemens' single-deck Viaggio Light coaches, run the same way */
    SingleDeck,
}

/** Null until the rail API lists the train's cars, usually in the hours before it leaves, and for other models. */
val Train.model: TrainModel?
    get() {
        // Once in a while it lists the cars of two trains together, and there's no telling which one comes
        val wagons = composition?.wagons.orEmpty()
        val positions = wagons.map { it.position }
        if (positions.size != positions.toSet().size) return null
        return when (carType) {
            "EMU" -> TrainModel.DesiroHC
            "DD" -> TrainModel.DoubleDeck
            // There's no picture of the coaches without a place for wheelchairs, not seen in service lately
            "SIM" -> TrainModel.SingleDeck.takeIf { wagons.all { it.driving || it.accessible } }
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

    /** A [TrainModel.SingleDeck]'s car with the driving cab */
    SingleDeckCab(25.6f),
    SingleDeckCoach(26.1f),

    // The locomotives: Bombardier's electric, and the diesels of Alstom and Vossloh
    Traxx(17.74f),
    JT42BW(19.9f),
    Euro3200(20.18f),
    Euro4000(21.78f),
    ;

    val isSingleDeck: Boolean get() = this == DesiroCab || this == SingleDeckCab || this == SingleDeckCoach
}

/**
 * A car on the train's picture, [start] metres behind the train's front. [turned] is when it faces back: its cab does, or the
 * one its train is driven from at the other end. A locomotive has no [wagon], as the rail API doesn't list it with the cars.
 */
data class TrainCar(val wagon: Wagon?, val shape: CarShape, val turned: Boolean, val start: Float) {
    val center: Float get() = start + shape.length / 2
    val cabAhead: Boolean get() = wagon == null || hasCab && !turned
    val cabBehind: Boolean get() = wagon == null || hasCab && turned
    private val hasCab get() = shape == CarShape.DesiroCab || shape == CarShape.CabCar || shape == CarShape.SingleDeckCab
}

/** The train's cars from the front, on their places; none for a train without a [model]. */
val Train.cars: List<TrainCar>
    get() {
        val wagons = composition?.wagons.orEmpty().sortedBy { it.position }
        return when (model.takeIf { wagons.isNotEmpty() }) {
            TrainModel.DesiroHC -> desiroCars(wagons)
            TrainModel.DoubleDeck -> pushPullCars(wagons, locomotive, gap = 0.4f) {
                when {
                    it.driving -> CarShape.CabCar
                    it.bicycle -> CarShape.BicycleCoach
                    it.accessible -> CarShape.AccessibleCoach
                    else -> CarShape.Coach
                }
            }
            TrainModel.SingleDeck -> pushPullCars(wagons, locomotive, gap = 0.3f) { if (it.driving) CarShape.SingleDeckCab else CarShape.SingleDeckCoach }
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

/** Null when the rail API doesn't say, and for a class there's no picture of */
private val Train.locomotive: CarShape?
    get() = when (composition?.locomotive) {
        "KT09" -> CarShape.JT42BW
        "KT12" -> CarShape.Euro4000
        "KT14" -> CarShape.Euro3200
        "KT20" -> CarShape.Traxx
        else -> null
    }

/** The driving cab leads the train one way, and the locomotive at the other end leads it back. */
private fun pushPullCars(wagons: List<Wagon>, locomotive: CarShape?, gap: Float, shape: (Wagon) -> CarShape): List<TrainCar> {
    // Rides stored by earlier versions don't say which car has the cab, but bicycles go at the other end
    val cab = wagons.firstOrNull { it.driving } ?: if (wagons.first().bicycle) wagons.last() else wagons.first()
    val turned = cab != wagons.first()
    // By how far its buffers stick out
    val locomotiveGap = when (locomotive) {
        CarShape.JT42BW -> 0.45f
        CarShape.Euro3200 -> 0.59f
        CarShape.Euro4000 -> 0.8f
        else -> 0.78f
    }
    return buildList {
        if (turned && locomotive != null) add(TrainCar(null, locomotive, turned = false, start = 0f))
        for (wagon in wagons) {
            add(TrainCar(wagon, shape(if (wagon == cab) wagon.copy(driving = true) else wagon), turned, behindLast(if (lastOrNull()?.wagon == null) locomotiveGap else gap)))
        }
        if (!turned && locomotive != null) add(TrainCar(null, locomotive, turned = true, start = behindLast(locomotiveGap)))
    }
}

private fun List<TrainCar>.behindLast(gap: Float) = lastOrNull()?.let { it.start + it.shape.length + gap } ?: 0f
