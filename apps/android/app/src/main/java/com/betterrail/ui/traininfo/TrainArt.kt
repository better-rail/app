package com.betterrail.ui.traininfo

import android.graphics.BitmapFactory
import android.util.DisplayMetrics
import android.util.LruCache
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import com.betterrail.data.routes.CarShape
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.TrainCar
import com.betterrail.data.routes.TrainModel
import com.betterrail.data.routes.cars
import com.betterrail.data.routes.model
import com.betterrail.data.trainpictures.TrainPicture
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

/** The trains' parts, by the names of their pictures on the server, all to one scale, so they line up into a whole train. In metres. */
internal enum class CarArt(val picture: String) {
    DesiroFront("desiro-hc-front"),
    DesiroMiddle("desiro-hc-middle"),
    DesiroRear("desiro-hc-rear"),

    /** The way through from the car ahead, over the front end of a car that [hasBellows] */
    DesiroBellows("desiro-hc-bellows"),

    // The push-pull trains' sides differ, so a turned car isn't the same one from its other end
    CabCar("double-deck-cab"),
    CabCarTurned("double-deck-cab-turned"),
    Coach("double-deck-coach"),
    CoachTurned("double-deck-coach-turned"),
    AccessibleCoach("double-deck-accessible"),
    AccessibleCoachTurned("double-deck-accessible-turned"),
    BicycleCoach("double-deck-bicycle"),
    BicycleCoachTurned("double-deck-bicycle-turned"),
    SingleDeckCab("single-deck-cab"),
    SingleDeckCabTurned("single-deck-cab-turned"),
    SingleDeckCoach("single-deck-coach"),
    SingleDeckCoachTurned("single-deck-coach-turned"),
    Traxx("traxx"),
    JT42BW("jt42bw"),
    Euro3200("euro-3200"),
    Euro4000("euro-4000"),
    ;

    val hasBellows: Boolean get() = this == DesiroMiddle || this == DesiroRear

    /** What the card has room for: the longest picture of its train, or of the double-decker for all the push-pull ones */
    val cardWidth: Float get() = if (this <= DesiroBellows) 27.081f else 27.899f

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
            CarShape.Traxx -> Traxx
            CarShape.JT42BW -> JT42BW
            CarShape.Euro3200 -> Euro3200
            CarShape.Euro4000 -> Euro4000
        }

        fun front(model: TrainModel) = when (model) {
            TrainModel.DesiroHC -> DesiroFront
            TrainModel.DoubleDeck -> CabCar
            TrainModel.SingleDeck -> SingleDeckCab
        }
    }
}

/** The parts of the train's picture: its cars, or the front one while the rail API only says the model. */
internal fun Train.art(): Set<CarArt> {
    val arts = cars.map(CarArt::of).ifEmpty { listOfNotNull(model?.let(CarArt::front)) }.toSet()
    return if (arts.any(CarArt::hasBellows)) arts + CarArt.DesiroBellows else arts
}

/** Whether all of the train's picture is among the downloaded [pictures] */
internal fun Train.isIn(pictures: Map<String, TrainPicture>) = art().all { it.picture in pictures }

/**
 * Null when it doesn't read. At its full size unless there's a [density], the screen's, which it's scaled to as resources are: a card
 * on a coarse screen draws it much smaller, which would leave jagged edges.
 */
internal fun TrainPicture.decode(density: Int? = null): ImageBitmap? {
    val options = BitmapFactory.Options()
    if (density != null) {
        options.inDensity = DisplayMetrics.DENSITY_XXXHIGH
        options.inTargetDensity = density
    }
    return BitmapFactory.decodeFile(file.path, options)?.asImageBitmap()
}

/**
 * The pictures' decoded images, kept while there's room for them: reading one takes longer than a frame, a train's cars share a few,
 * and the card under the open train changes its car at every swipe. A picture's file never changes (its name has its hash). The iOS
 * app's is `TrainImages` in `TrainArt.swift`.
 */
internal object TrainImages {
    private data class Key(val path: String, val density: Int?)

    // A whole train at full size and the cards of a trip
    private const val MAX_BYTES = 16 * 1024 * 1024

    private val cache = object : LruCache<Key, ImageBitmap>(MAX_BYTES) {
        override fun sizeOf(key: Key, value: ImageBitmap) = value.asAndroidBitmap().allocationByteCount
    }

    /** Only if it was read already. [density] as for [decode]. */
    fun cached(picture: TrainPicture, density: Int? = null): ImageBitmap? = cache[Key(picture.file.path, density)]

    /** Read now if it wasn't yet */
    fun image(picture: TrainPicture, density: Int? = null): ImageBitmap? =
        cached(picture, density) ?: picture.decode(density)?.also { cache.put(Key(picture.file.path, density), it) }

    /** Read off the main thread if it wasn't yet */
    suspend fun load(picture: TrainPicture, density: Int? = null): ImageBitmap? =
        cached(picture, density) ?: withContext(Dispatchers.Default) { image(picture, density) }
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
        fun onCard(bounds: Rect, art: CarArt, picture: TrainPicture, start: Float, runsLeft: Boolean): TrainPlace {
            val scale = bounds.width / art.cardWidth
            val back = (start - picture.ahead + picture.width) * scale
            return TrainPlace(scale, if (runsLeft) bounds.right - back else bounds.left + back, bounds.top + CarArt.Top * scale)
        }
    }
}

/** Draws a car whose front end is [start] metres behind the train's; nothing when it's out of view. */
internal fun DrawScope.drawCar(picture: TrainPicture, image: ImageBitmap, place: TrainPlace, start: Float, runsLeft: Boolean, alpha: Float = 1f) {
    val width = picture.width * place.scale
    val ahead = (start - picture.ahead) * place.scale
    val left = if (runsLeft) place.front + ahead else place.front - ahead - width
    if (alpha <= 0f || left > size.width || left + width < 0) return
    drawImage(
        image,
        dstOffset = IntOffset(left.roundToInt(), (place.rails - CarArt.Top * place.scale).roundToInt()),
        dstSize = IntSize(width.roundToInt(), (CarArt.Height * place.scale).roundToInt()),
        alpha = alpha,
        filterQuality = FilterQuality.Medium,
    )
}
