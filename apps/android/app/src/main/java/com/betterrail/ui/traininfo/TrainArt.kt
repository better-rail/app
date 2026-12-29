package com.betterrail.ui.traininfo

import androidx.annotation.DrawableRes
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import com.betterrail.R
import com.betterrail.data.routes.CarShape
import com.betterrail.data.routes.TrainCar
import com.betterrail.data.routes.TrainModel
import kotlin.math.roundToInt

/**
 * The renders of the trains' parts, all to one scale, so they line up into a whole train. Each has one for a train that runs left
 * and one for right, as mirroring would flip the lettering. In metres.
 */
internal enum class CarArt(@DrawableRes val left: Int, @DrawableRes val right: Int, /** What sticks out ahead of the car's front end */ val ahead: Float, val width: Float) {
    DesiroFront(R.drawable.train_desiro_hc_front_left, R.drawable.train_desiro_hc_front_right, ahead = 0.739f, width = 27.081f),
    DesiroMiddle(R.drawable.train_desiro_hc_middle_left, R.drawable.train_desiro_hc_middle_right, ahead = 0.378f, width = 26.034f),
    DesiroRear(R.drawable.train_desiro_hc_rear_left, R.drawable.train_desiro_hc_rear_right, ahead = 0.378f, width = 27.055f),

    /** The way through from the car ahead, over the front end of a car that [hasBellows] */
    DesiroBellows(R.drawable.train_desiro_hc_bellows_left, R.drawable.train_desiro_hc_bellows_right, ahead = 1.161f, width = 1.637f),

    // The push-pull trains' sides differ, so a turned car isn't the same one from its other end
    CabCar(R.drawable.train_double_deck_cab_left, R.drawable.train_double_deck_cab_right, ahead = 0.738f, width = 27.899f),
    CabCarTurned(R.drawable.train_double_deck_cab_turned_left, R.drawable.train_double_deck_cab_turned_right, ahead = 0.483f, width = 27.917f),
    Coach(R.drawable.train_double_deck_coach_left, R.drawable.train_double_deck_coach_right, ahead = 0.481f, width = 27.380f),
    CoachTurned(R.drawable.train_double_deck_coach_turned_left, R.drawable.train_double_deck_coach_turned_right, ahead = 0.481f, width = 27.380f),
    AccessibleCoach(R.drawable.train_double_deck_accessible_left, R.drawable.train_double_deck_accessible_right, ahead = 0.481f, width = 27.380f),
    AccessibleCoachTurned(R.drawable.train_double_deck_accessible_turned_left, R.drawable.train_double_deck_accessible_turned_right, ahead = 0.481f, width = 27.380f),
    BicycleCoach(R.drawable.train_double_deck_bicycle_left, R.drawable.train_double_deck_bicycle_right, ahead = 0.481f, width = 27.380f),
    BicycleCoachTurned(R.drawable.train_double_deck_bicycle_turned_left, R.drawable.train_double_deck_bicycle_turned_right, ahead = 0.481f, width = 27.380f),
    SingleDeckCab(R.drawable.train_single_deck_cab_left, R.drawable.train_single_deck_cab_right, ahead = 0.969f, width = 27.055f),
    SingleDeckCabTurned(R.drawable.train_single_deck_cab_turned_left, R.drawable.train_single_deck_cab_turned_right, ahead = 0.450f, width = 27.055f),
    SingleDeckCoach(R.drawable.train_single_deck_coach_left, R.drawable.train_single_deck_coach_right, ahead = 0.455f, width = 27.046f),
    SingleDeckCoachTurned(R.drawable.train_single_deck_coach_turned_left, R.drawable.train_single_deck_coach_turned_right, ahead = 0.446f, width = 27.037f),
    ElectricLocomotive(R.drawable.train_double_deck_locomotive_left, R.drawable.train_double_deck_locomotive_right, ahead = 0.896f, width = 19.567f),
    DieselLocomotive(R.drawable.train_diesel_locomotive_left, R.drawable.train_diesel_locomotive_right, ahead = 0.608f, width = 21.151f),
    ;

    val hasBellows: Boolean get() = this == DesiroMiddle || this == DesiroRear

    /** Of the longest picture of its train, or of the double-decker for all the push-pull ones, which fills the card */
    val frontWidth: Float get() = if (this <= DesiroBellows) DesiroFront.width else CabCar.width

    fun drawable(runsLeft: Boolean) = if (runsLeft) left else right

    companion object {
        /** From the top of every picture to the rails, and to its bottom */
        const val Top = 4.856f
        const val Height = 4.945f

        fun of(car: TrainCar) = when (car.shape) {
            CarShape.DesiroCab -> if (car.turned) DesiroRear else DesiroFront
            CarShape.DesiroMiddle -> DesiroMiddle
            CarShape.CabCar -> if (car.turned) CabCarTurned else CabCar
            CarShape.Coach -> if (car.turned) CoachTurned else Coach
            CarShape.AccessibleCoach -> if (car.turned) AccessibleCoachTurned else AccessibleCoach
            CarShape.BicycleCoach -> if (car.turned) BicycleCoachTurned else BicycleCoach
            CarShape.SingleDeckCab -> if (car.turned) SingleDeckCabTurned else SingleDeckCab
            CarShape.SingleDeckCoach -> if (car.turned) SingleDeckCoachTurned else SingleDeckCoach
            CarShape.ElectricLocomotive -> ElectricLocomotive
            CarShape.DieselLocomotive -> DieselLocomotive
        }

        fun front(model: TrainModel) = when (model) {
            TrainModel.DesiroHC -> DesiroFront
            TrainModel.DoubleDeck -> CabCar
            TrainModel.SingleDeck -> SingleDeckCab
        }
    }
}

/** Where a train stands: [scale] pixels to the metre, its front end at [front] and the rails at [rails]. */
internal data class TrainPlace(val scale: Float, val front: Float, val rails: Float) {
    fun towards(other: TrainPlace, fraction: Float) = TrainPlace(
        scale + (other.scale - scale) * fraction,
        front + (other.front - front) * fraction,
        rails + (other.rails - rails) * fraction,
    )

    companion object {
        /**
         * The place of a train with one of its cars, [start] metres behind its front, on a card: the car's back is at the end
         * of [bounds], which a car with a cab fills.
         */
        fun onCard(bounds: Rect, art: CarArt, start: Float, runsLeft: Boolean): TrainPlace {
            val scale = bounds.width / art.frontWidth
            val back = (start - art.ahead + art.width) * scale
            return TrainPlace(scale, if (runsLeft) bounds.right - back else bounds.left + back, bounds.top + CarArt.Top * scale)
        }
    }
}

/** Draws a car whose front end is [start] metres behind the train's; nothing when it's out of view. */
internal fun DrawScope.drawCar(art: CarArt, picture: ImageBitmap, place: TrainPlace, start: Float, runsLeft: Boolean, alpha: Float = 1f) {
    val width = art.width * place.scale
    val ahead = (start - art.ahead) * place.scale
    val left = if (runsLeft) place.front + ahead else place.front - ahead - width
    if (alpha <= 0f || left > size.width || left + width < 0) return
    drawImage(
        picture,
        dstOffset = IntOffset(left.roundToInt(), (place.rails - CarArt.Top * place.scale).roundToInt()),
        dstSize = IntSize(width.roundToInt(), (CarArt.Height * place.scale).roundToInt()),
        alpha = alpha,
        filterQuality = FilterQuality.Medium,
    )
}
