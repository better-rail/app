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
import kotlin.math.roundToInt

/**
 * The renders of a Siemens Desiro HC's parts, all to one scale, so they line up into a whole train. Each has one for a train that
 * runs left and one for right, as mirroring would flip the lettering. In metres.
 */
internal enum class CarArt(@DrawableRes val left: Int, @DrawableRes val right: Int, /** What sticks out ahead of the car's front end */ val ahead: Float, val width: Float) {
    Front(R.drawable.train_desiro_hc_front_left, R.drawable.train_desiro_hc_front_right, ahead = 0.739f, width = 27.081f),
    Middle(R.drawable.train_desiro_hc_middle_left, R.drawable.train_desiro_hc_middle_right, ahead = 0.378f, width = 26.034f),
    Rear(R.drawable.train_desiro_hc_rear_left, R.drawable.train_desiro_hc_rear_right, ahead = 0.378f, width = 27.055f),

    /** The way through from the car ahead, over the front end of a middle or rear car */
    Bellows(R.drawable.train_desiro_hc_bellows_left, R.drawable.train_desiro_hc_bellows_right, ahead = 1.161f, width = 1.637f),
    ;

    fun drawable(runsLeft: Boolean) = if (runsLeft) left else right

    companion object {
        /** From the top of every picture to the rails, and to its bottom */
        const val Top = 4.856f
        const val Height = 4.945f

        fun of(shape: CarShape) = when (shape) {
            CarShape.Front -> Front
            CarShape.Middle -> Middle
            CarShape.Rear -> Rear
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
         * of [bounds], which a front car fills.
         */
        fun onCard(bounds: Rect, art: CarArt, start: Float, runsLeft: Boolean): TrainPlace {
            val scale = bounds.width / CarArt.Front.width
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
